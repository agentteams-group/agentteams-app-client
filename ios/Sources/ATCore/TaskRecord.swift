import Foundation

public struct TaskIndex: Decodable, Sendable {
    public let complete: Bool?
    public let tasks: [TaskRecord]?
}

public struct TaskRecord: Decodable, Sendable {
    public let task_id: String
    public let parent_task_id, main_task_id, task_kind: String?
    public let title, status, assigned_to: String?
    public let team_id, project_id, room_id, source_room_id: String?
    public let depends_on: [String]?

    public static func merge(_ index: [Self], workflow: [BoardTask]) -> [BoardTask] {
        var result = workflow
        for task in index where task.task_kind != "execution" && (task.parent_task_id ?? "").isEmpty {
            let project = task.project_id ?? ""
            let key = "\(task.team_id ?? "")/\(project)/\(task.task_id)"
            guard !result.contains(where: { $0.id == key }) else { continue }
            let room = [task.room_id, task.source_room_id].compactMap { $0 }.first { !$0.isEmpty }
            result.append(BoardTask(id: key, taskID: task.task_id, projectID: project, teamID: task.team_id,
                                    title: task.title ?? task.task_id, projectTitle: project.isEmpty ? task.team_id ?? "" : project,
                                    status: task.status ?? "", assignee: task.assigned_to ?? "未分配",
                                    roomID: room.map { $0.hasPrefix("room:") ? String($0.dropFirst(5)) : $0 }, summary: nil))
        }
        return result
    }
}
