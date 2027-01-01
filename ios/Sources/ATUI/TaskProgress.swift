import ATCore

// The topology and the list share the same execution IDs and dependency layers.
struct TaskStepOrder {
    struct Row: Identifiable {
        let node: TaskNode
        let number: Int
        var id: String { node.id }
    }

    let rows: [Row]
    let hasParallel: Bool

    init(layers: [[TaskNode]]) {
        var placed = Set<String>()
        var valid = layers.count > 1
        for layer in layers {
            // The graph keeps nodes with cyclic or missing dependencies visible.
            // Such a fallback layer is not evidence that its tasks can run together.
            if layer.contains(where: { !placed.isSuperset(of: $0.dependsOn ?? []) }) { valid = false }
            placed.formUnion(layer.map(\.taskId))
        }
        let parallel = valid && layers.contains { $0.count > 1 }
        var result = [Row]()
        for (index, layer) in layers.enumerated() {
            for node in layer {
                result.append(Row(node:node,number:parallel ? index + 1 : result.count + 1))
            }
        }
        rows = result
        hasParallel = parallel
    }
}

struct TaskProgress {
    private(set) var completed = 0
    private(set) var total = 0
    private(set) var currentNodeID: String?
    private var current: (title:String, status:String, priority:Int)?

    init(nodes: [TaskNode]) {
        for node in nodes { add(node.title ?? node.id, status:node.status ?? "", nodeID:node.id) }
    }

    init(groups: [TaskProgressGroup]) {
        for group in groups { add(group.title, status:group.status) }
    }

    static func index(_ records: [TaskRecord], complete: Bool) -> [String:Self] {
        guard complete else { return [:] }
        var result = [String:Self]()
        for record in records where record.task_kind == "execution" {
            guard let parent = record.main_task_id ?? record.parent_task_id, !parent.isEmpty else { continue }
            let id = "\(record.team_id ?? "")/\(record.project_id ?? "")/\(parent)"
            result[id,default:Self(nodes:[])].add(record.title ?? record.task_id,status:record.status ?? "")
        }
        for record in records where record.task_kind == "main" {
            guard let groups = record.progressGroups, !groups.isEmpty else { continue }
            let id = "\(record.team_id ?? "")/\(record.project_id ?? "")/\(record.task_id)"
            result[id] = Self(groups:groups)
        }
        return result
    }

    private mutating func add(_ title: String, status: String, nodeID:String? = nil) {
        total += 1
        let priority: Int
        switch TaskStage(status:status) {
        case .completed: completed += 1; return
        case .blocked,.paused: priority = 0
        case .review: priority = 2
        case .active: priority = status == "revision" ? 1 : status == "assigned" ? 4 : 3
        case .pending: priority = 5
        case .cancelled, .unknown: return
        }
        if let current, current.priority <= priority { return }
        currentNodeID = nodeID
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
