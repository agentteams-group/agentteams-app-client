import Foundation

struct TaskGraph {
    struct Edge {
        let source: String
        let target: String
    }
    let nodes: [WorkItemRecord]
    var edges: [Edge] = []
    var columns: [[WorkItemRecord]] = []
    var unresolved: Set<String> = []
    var cyclic: Set<String> = []

    init(_ item: WorkItemRecord,records: [WorkItemRecord]) {
        let scope = records.filter { item.related($0) }
        let children = scope.filter { !$0.main && !$0.projectSummary }
        nodes = children.isEmpty ? [item] : children
        let keys = Set(nodes.map(\.key))
        var waiting: [String:Set<String>] = [:]
        for node in nodes {
            let deps = Set(node.dependencies)
            unresolved.formUnion(deps.subtracting(keys))
            waiting[node.key] = deps.intersection(keys)
            for source in deps.intersection(keys).sorted() {
                edges.append(Edge(source:source,target:node.key))
            }
        }
        // Only explicit dependencies form edges. A parent is a container, not
        // an implicit prerequisite. Keep blocked cycles available for inspection.
        while !waiting.isEmpty {
            let ready = nodes.filter { waiting[$0.key]?.isEmpty == true }
            if ready.isEmpty {
                cyclic = Set(waiting.keys)
                columns.append(nodes.filter { cyclic.contains($0.key) })
                break
            }
            columns.append(ready)
            let completed = Set(ready.map(\.key))
            for key in completed { waiting[key] = nil }
            for key in waiting.keys { waiting[key]?.subtract(completed) }
        }
    }

    func upstream(of node: WorkItemRecord) -> [WorkItemRecord] {
        nodes.filter { node.dependencies.contains($0.key) }
    }

    func downstream(of node: WorkItemRecord) -> [WorkItemRecord] {
        nodes.filter { $0.dependencies.contains(node.key) }
    }
}

extension WorkItemRecord {
    static func duration(start:String,end:String) -> String? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        let whole = ISO8601DateFormatter()
        guard let from = iso.date(from:start) ?? whole.date(from:start),
              let to = iso.date(from:end) ?? whole.date(from:end),to >= from else { return nil }
        let seconds = Int(to.timeIntervalSince(from))
        return [seconds >= 3600 ? "\(seconds/3600) 小时" : nil,
                seconds >= 60 ? "\(seconds/60%60) 分" : nil,"\(seconds%60) 秒"].compactMap { $0 }.joined(separator:" ")
    }
}
