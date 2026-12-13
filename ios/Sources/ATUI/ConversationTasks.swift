import Foundation
import ATCore

struct ConversationTasks {
    private struct Progress: Equatable {
        let status: String
        var nodes: [String:String] = [:]
    }

    private var byRoom = [String:Set<String>]()
    private var workflowRooms = [String:Set<String>]()
    private var dates = [String:Date]()
    private var previous: [String:[String:Progress]]?
    private var pending = [String:Set<String>]()
    var unread: Set<String> {
        Set(pending.compactMap { room,ids in
            byRoom[room]?.isDisjoint(with:ids) == false ? room : nil
        })
    }

    mutating func read(_ room: String) { pending[room] = nil }

    func list(_ room: String, in tasks: [BoardTask]) -> [BoardTask] {
        guard let ids = byRoom[room] else { return [] }
        return tasks.filter { ids.contains($0.id) }.sorted { a,b in
            let finished = a.stage == .completed || a.stage == .cancelled
            if finished != (b.stage == .completed || b.stage == .cancelled) { return !finished }
            return TaskBoardFilter.Order.newest.before((a.title,dates[a.id],a.id),(b.title,dates[b.id],b.id))
        }
    }

    mutating func update(tasks: [BoardTask], records: [TaskRecord], workflows: [Workflow],
                         archived: Set<String>, complete: Bool, cachedWorkflowIDs: Set<String> = []) {
        func roomID(_ value: String) -> String {
            value.hasPrefix("room:") ? String(value.dropFirst(5)) : value
        }
        var progress = [String:Progress]()
        for task in tasks where !archived.contains(roomID(task.roomID ?? "")) {
            progress[task.id] = Progress(status:task.status)
        }
        var sources = [String:Set<String>]()
        func link(_ id: String, _ source: String?) {
            guard progress[id] != nil, let source, !source.isEmpty else { return }
            sources[roomID(source),default:[]].insert(id)
        }

        // Retain only the workflow links the board reused on a transient failure.
        if !cachedWorkflowIDs.isEmpty {
            for (room,ids) in workflowRooms {
                for id in ids.intersection(cachedWorkflowIDs) { link(id,room) }
            }
        }
        for workflow in workflows {
            let prefix = "\(workflow.team_id ?? "")/\(workflow.project_id)/"
            let route = workflow.reply_route
            for node in workflow.nodes ?? [] {
                link(prefix + node.id,workflow.source_room_id)
                if route?["channel"]?.string == "matrix" { link(prefix + node.id,route?["target_session"]?.string) }
            }
            for detail in workflow.tasks_detail ?? [] where detail.project_id?.isEmpty != false || detail.project_id == workflow.project_id {
                link(prefix + detail.task_id,detail.source_room_id)
            }
        }
        workflowRooms = sources
        // The execution room can differ from the assistant that created the task.
        dates = [:]
        for record in records {
            let prefix = "\(record.team_id ?? "")/\(record.project_id ?? "")/"
            if record.task_kind == "execution", let parent = record.main_task_id ?? record.parent_task_id {
                progress[prefix + parent]?.nodes[record.task_id] = record.status ?? ""
            } else if record.main_task_id == record.task_id {
                let id = prefix + record.task_id
                link(id,record.source_room_id)
                dates[id] = TaskEvent.date(record.created_at)
            }
        }
        byRoom = sources
        guard complete else { return }
        for (room,ids) in pending {
            let remaining = ids.intersection(sources[room] ?? [])
            pending[room] = remaining.isEmpty ? nil : remaining
        }
        var next = [String:[String:Progress]]()
        for (room,ids) in sources {
            for id in ids {
                next[room,default:[:]][id] = progress[id]
                if let previous, previous[room]?[id] != progress[id] { pending[room,default:[]].insert(id) }
            }
        }
        previous = next
    }
}
