import ATCore

struct TaskProgress {
    private(set) var completed = 0
    private(set) var total = 0
    private var current: (title:String, status:String, priority:Int)?

    init(nodes: [TaskNode]) {
        for node in nodes { add(node.title ?? node.id, status:node.status ?? "") }
    }

    static func index(_ records: [TaskRecord], complete: Bool) -> [String:Self] {
        guard complete else { return [:] }
        var result = [String:Self]()
        for record in records where record.task_kind == "execution" {
            guard let parent = record.main_task_id ?? record.parent_task_id, !parent.isEmpty else { continue }
            let id = "\(record.team_id ?? "")/\(record.project_id ?? "")/\(parent)"
            result[id,default:Self(nodes:[])].add(record.title ?? record.task_id,status:record.status ?? "")
        }
        return result
    }

    private mutating func add(_ title: String, status: String) {
        total += 1
        let priority: Int
        switch TaskStage(status:status) {
        case .completed: completed += 1; return
        case .blocked: priority = 0
        case .review: priority = 2
        case .active: priority = status == "revision" ? 1 : status == "assigned" ? 4 : 3
        case .pending: priority = 5
        case .cancelled, .unknown: return
        }
        if let current, current.priority <= priority { return }
        current = (title,status,priority)
    }

    func step(parent: String) -> String? {
        let stage = TaskStage(status:parent)
        guard stage == .active || stage == .review || stage == .blocked else { return nil }
        if let current { return TaskStage.label(current.status) + " · " + current.title }
        if total > 0, completed == total, ["in_progress","active","running","submitted"].contains(parent) {
            return "等待负责人验收"
        }
        return nil
    }
}
