import Foundation

public struct TaskIndex: Decodable, Sendable {
    public let complete: Bool?
    public let tasks: [TaskRecord]?
    public var next_from: Int? = nil
    public var has_more: Bool? = nil
}

public struct TaskRecord: Decodable, Sendable, Equatable {
    public let task_id: String
    public var progressGroups: [TaskProgressGroup]? = nil
    public var persist: TaskPersist? = nil
    public var legacy_status: String? = nil
    public var legacy_project_id: String? = nil
    public var workbenches: [String]? = nil
    public let parent_task_id, main_task_id, task_kind: String?
    public let title: String?
    public package(set) var status: String?
    public let assigned_to: String?
    public let team_id, project_id, room_id, source_room_id: String?
    public let depends_on: [String]?
    package let created_at: JSONValue?
    package var completed_at, cancelled_at: JSONValue?

    package static func roomAccessHint(joined: Bool, invited: Bool) -> String {
        if joined { return "已加入协作房间，正在同步，请稍后重试" }
        if invited { return "已收到协作房间邀请，请先接受邀请" }
        return "你可以查看任务，但尚未加入协作房间。请联系团队负责人邀请你加入。"
    }

    // The source is the conversation that requested work, never a fallback collaboration room.
    package static func collaborationRoom(_ value: String?, source: String?) -> String? {
        func normalize(_ raw: String?) -> String? {
            guard let raw else { return nil }
            let id = raw.hasPrefix("room:") ? String(raw.dropFirst(5)) : raw
            return id.isEmpty ? nil : id
        }
        guard let room = normalize(value), room != normalize(source) else { return nil }
        return room
    }

    public static func merge(_ index: [Self], workflow: [BoardTask]) -> [BoardTask] {
        var result = workflow
        for task in index where task.task_kind != "history" && task.task_kind != "execution" && (task.parent_task_id ?? "").isEmpty {
            let project = task.project_id ?? ""
            let key = "\(task.team_id ?? "")/\(project)/\(task.task_id)"
            guard !result.contains(where: { $0.id == key }) else { continue }
            let room = collaborationRoom(task.room_id, source:task.source_room_id)
            result.append(BoardTask(id: key, taskID: task.task_id, projectID: project, teamID: task.team_id,
                                    title: task.title ?? task.task_id, projectTitle: project.isEmpty ? task.team_id ?? "" : project,
                                    status: TaskPersist.taskStatus(task.status ?? "",watch:task.persist), assignee: task.assigned_to ?? "未分配",
                                    roomID: room, summary: nil))
        }
        return result
    }
}

public struct TaskLink: Sendable {
    public let text: String
    private let taskID, roomID: String

    // TeamHarness task_native.terminal_display emits a URL-encoded relative fragment.
    public init?(_ message: String) {
        guard let marker = message.range(of: "[查看任务](#workbench/tasks/"),
              let end = message[marker.upperBound...].firstIndex(of: ")") else { return nil }
        let parts = message[marker.upperBound..<end].components(separatedBy: "/collaboration?room=")
        guard parts.count == 2, let task = parts[0].removingPercentEncoding, !task.isEmpty,
              let room = parts[1].removingPercentEncoding, room.hasPrefix("!") else { return nil }
        taskID = task
        roomID = room
        text = message.replacingCharacters(in: marker.lowerBound...end, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func resolve(in tasks: [BoardTask]) -> BoardTask? {
        let matches = tasks.filter { $0.taskID == taskID && $0.roomID == roomID }
        return matches.count == 1 ? matches.first : nil
    }
}

package struct TaskAccounts {
    package static func account(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        let name = raw.components(separatedBy: ":")[0]
        return name.hasPrefix("@") ? name : "@" + name
    }
    package let summary: String
    package init(admin: String?, requester: String?) {
        let person = Self.account(admin)
        let source = Self.account(requester)
        if let person, person == source {
            summary = "负责人兼发起人 " + person
        } else {
            summary = "负责人 " + (person ?? "未指定") + (source.map { "  ·  发起人 " + $0 } ?? "")
        }
    }
}
