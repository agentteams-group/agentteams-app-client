import Foundation
import ATCore

enum ArchiveScope: String, CaseIterable {
    case all = "全部可访问", admin = "我是管理员", member = "我是成员"

    func matches(_ entry:Object,user:String) -> Bool {
        guard self != .all else { return true }
        guard !user.isEmpty,let meta = entry["room_meta"]?.object else { return false }
        if self == .admin { return meta["teamAdmin"]?.object?.text("userId") == user }
        return meta.rows("humanMembers").contains { $0.text("userId") == user }
    }
}

enum RoomOperation: String {
    case archive, unarchive, delete
    var title:String {
        switch self {
        case .archive: return "归档协作房间"
        case .unarchive: return "恢复协作房间"
        case .delete: return "永久删除"
        }
    }

    static func affected(_ room:String,records:[WorkItemRecord]) -> [WorkItemRecord] {
        let direct = records.filter { $0.room == room }
        let roots = Set(direct.map { $0.team + "/" + $0.key })
        return records.filter { $0.room == room || roots.contains($0.team + "/" + $0.root) }
    }

    func allowed(_ state:Object,room:String,records:[WorkItemRecord]) -> Bool {
        guard room.hasPrefix("!"),state["is_task_room"] == .bool(true),
              state["archived"] == .bool(self != .archive) else { return false }
        if self != .delete { return state["can_archive"] == .bool(true) }
        return state["can_delete"] == .bool(true) &&
            Self.affected(room,records:records).allSatisfy { $0.projectSummary || $0.terminal }
    }
}

enum CancellationProjection: String {
    case pending, applied
    var description: String {
        self == .pending ? "主任务已取消，子任务同步中。已完成的结果保留。" :
            "任务取消已同步，保留已有结果。运行中的工具可能仍在收尾。"
    }
}

extension WorkItemRecord {
    // Controller taskStatusIsTerminal also includes revision and blocked.
    var terminal: Bool { ["completed","revision","blocked","cancelled"].contains(status) }
    var cancellable: Bool {
        ["planned","pending","prepared","assigned","in_progress","submitted","paused"].contains(status)
    }

    func canCancel(_ detail:Object,level:Int?,teams:[Object]) -> Bool {
        return cancellable && canManage(detail,level:level,teams:teams)
    }

    func canManage(_ detail:Object,level:Int?,teams:[Object]) -> Bool {
        guard !key.isEmpty,level == 1 || (level == 2 && !team.isEmpty &&
            teams.contains { $0.text("name") == team || $0.text("teamName") == team }) else { return false }
        if workflowNode {
            return !project.isEmpty && detail.text("task_id") == key && detail.text("project_id") == project
                && detail.text("status") == status
        }
        return main && detail.text("id") == key && detail.text("team") == team
            && detail.text("kind") == "main" && TaskPersist.taskStatus(detail.text("status"),watch:TaskPersist.decode(detail["persist"])) == status
    }

    func cancellationBody(_ reason:String,meta:Object) -> Object {
        var body:Object = ["reason":.string(reason)]
        if workflowNode && !meta.text("submission_id").isEmpty { body["submissionId"] = meta["submission_id"] }
        return body
    }
}

extension APIClient {
    func cancelTask(_ s:AccountSession,task:WorkItemRecord,reason:String) async throws -> CancellationProjection {
        let reason = reason.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !reason.isEmpty,task.cancellable,task.main || task.workflowNode else { throw APIError.invalidResponse }
        var meta:Object = [:]
        if task.workflowNode {
            meta = try await controllerJSON(s,["tasks",task.key,"meta"],query:task.query)
            guard meta.text("task_id") == task.key,meta.text("project_id") == task.project,
                  meta.text("team_id").isEmpty || meta.text("team_id") == task.team else { throw APIError.invalidResponse }
        }
        try Task.checkCancellation()
        let receipt = try await controllerJSON(s,task.path + ["cancel"],query:task.query,method:"POST",
                                               body:task.cancellationBody(reason,meta:meta))
        if task.workflowNode {
            guard receipt.text("project_id") == task.project,
                  receipt.text("team_id").isEmpty || receipt.text("team_id") == task.team,
                  receipt.rows("nodes").contains(where:{ $0.text("id") == task.key && $0.text("status") == "cancelled" })
            else { throw APIError.invalidResponse }
            return .applied
        }
        guard let result = receipt["task"]?.object,result.text("id") == task.key,
              result.text("team") == task.team,result.text("status") == "cancelled",
              let decision = receipt["cancellation"]?.object,!decision.text("id").isEmpty,decision.text("reason") == reason,
              let projection = CancellationProjection(rawValue:receipt.text("projection")) else { throw APIError.invalidResponse }
        return projection
    }
}
