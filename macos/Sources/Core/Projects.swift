import ATCore
import Foundation

extension Profile {
    // Controller /me reports CR levels. Dashboard session levels are inverted.
    var isControllerAdmin: Bool { permissionLevel == 1 }
}

extension WorkItemRecord {
    var workflowNode: Bool { raw.text("task_kind") == "workflow" }
    var projectSummary: Bool { raw.text("task_kind") == "project-summary" }
    var projectName: String {
        let title = raw.text("project_title")
        return !title.isEmpty ? title : (project.isEmpty ? "独立任务" : project)
    }
    var sourceRoom: String { Self.roomID(raw.text("source_room_id")) }
    var taskRooms:Set<String> {
        let route = raw["reply_route"]?.object
        let target = route?.text("channel") == "matrix" ? Self.roomID(route?.text("target_session") ?? "") : ""
        return Set([room,sourceRoom,target,Self.roomID(raw.text("workflow_source_room"))].filter { $0.hasPrefix("!") })
    }
    static func roomID(_ id: String) -> String { id.hasPrefix("room:") ? String(id.dropFirst(5)) : id }

    var projectFiles: [WorkFile] {
        guard workflowNode else { return [] }
        let result = raw.text("result_path")
        var seen = Set<String>()
        return ([result] + (raw["deliverables"]?.strings ?? [])).compactMap { path in
            guard !path.isEmpty,seen.insert(path).inserted else { return nil }
            let entry: Object = ["name":.string(path),"kind":.string(path == result ? "result" : "artifact")]
            return WorkFile(source:.task(self,entry),path:path,size:0,date:raw.text("updated_at"))
        }
    }
}

struct RoomTaskUpdates {
    private var previous:[String:[String:String]]?
    var pending:[String:Set<String>] = [:]

    mutating func refresh(_ records:[WorkItemRecord]) {
        var current:[String:[String:String]] = [:]
        var links:[String:Set<String>] = [:]
        for item in records {
            let root = item.group + "/" + item.root
            current[root,default:[:]][item.id] = item.status
            for room in item.taskRooms { links[room,default:[]].insert(root) }
        }
        defer { previous = current }
        guard let previous else { return }
        for room in Set(links.keys).union(pending.keys) {
            let changed = (links[room] ?? []).filter { id in
                pending[room]?.contains(id) == true || current[id] != previous[id]
            }
            pending[room] = changed.isEmpty ? nil : changed
        }
    }
}

enum ProjectTasks {
    static func parse(_ project: Object,workflow: Object) throws -> [Object] {
        let id = project.text("project_id"),team = project.text("team_id")
        guard !id.isEmpty,workflow.text("project_id") == id,
              workflow.text("team_id").isEmpty || workflow.text("team_id") == team else { throw APIError.invalidResponse }
        let details = Dictionary(workflow.rows("tasks_detail").map { ($0.text("task_id"),$0) },uniquingKeysWith:{ _,last in last })
        let edges = Dictionary(grouping:workflow.rows("edges")) { $0.text("target") }
        var common: Object = ["team_id":.string(team),"project_id":.string(id),"project_title":.string(project.text("title"))]
        common["reply_route"] = workflow["reply_route"]
        common["workflow_source_room"] = workflow["source_room_id"]
        var tasks: [Object] = []
        for node in workflow.rows("nodes") {
            let key = node.text("id")
            guard !key.isEmpty else { continue }
            var row = details[key] ?? [:]
            guard row.text("project_id").isEmpty || row.text("project_id") == id else { throw APIError.invalidResponse }
            row.merge(common) { _,value in value }
            row["task_id"] = .string(key)
            row["task_kind"] = .string("workflow")
            row["title"] = node["name"]
            row["parent_task_id"] = node["parent_task_id"] ?? row["parent_task_id"]
            row["assigned_to"] = node["assignee"] ?? row["assigned_to"]
            row["source_room_id"] = row["source_room_id"] ?? workflow["source_room_id"]
            row["depends_on"] = .array((edges[key] ?? []).compactMap { $0["source"] })
            if node.text("status") == "completed" || row.text("status").isEmpty { row["status"] = node["status"] }
            tasks.append(row)
        }
        if !tasks.isEmpty && !tasks.contains(where:{ !$0.text("parent_task_id").isEmpty || $0.text("task_id") == id }) {
            var root = common
            root["task_id"] = .string(id)
            root["task_kind"] = .string("project-summary")
            root["title"] = project["title"]
            root["assigned_to"] = workflow["requester"]
            root["source_room_id"] = workflow["source_room_id"]
            let rooms = Set(tasks.map { $0.text("room_id") }.filter { !$0.isEmpty })
            if rooms.count == 1 { root["room_id"] = rooms.first.map(JSONValue.string) }
            let status = project.text("status")
            root["status"] = .string(["active":"in_progress","paused":"blocked"][status] ?? status)
            for index in tasks.indices { tasks[index]["parent_task_id"] = .string(id) }
            tasks.append(root)
        }
        return tasks
    }

    static func merge(index: [Object],workflows: [Object]) -> [Object] {
        let roots = Set(index.map(WorkItemRecord.init).filter(\.main).map(\.group))
        var seen = Set<String>()
        return (index + workflows).filter { row in
            let item = WorkItemRecord(row)
            return !item.key.isEmpty && !(item.projectSummary && roots.contains(item.group)) && seen.insert(item.id).inserted
        }
    }
}

extension APIClient {
    func projectTasks(_ session: AccountSession) async throws -> (rows:[Object],unavailable:Int) {
        let projects = try await list(session,"projects")
        var rows: [Object] = []
        var failures = 0
        for project in projects {
            try Task.checkCancellation()
            var query = ["includeTasks":"true"]
            if !project.text("team_id").isEmpty { query["team"] = project.text("team_id") }
            do {
                let data = try await controllerJSON(session,["projects",project.text("project_id"),"workflow"],query:query)
                rows += try ProjectTasks.parse(project,workflow:data)
            } catch {
                if (error as? APIError)?.isUnauthorized == true { throw error }
                failures += 1
            }
        }
        return (rows,failures)
    }
}
