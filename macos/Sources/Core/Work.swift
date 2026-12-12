import Foundation
import ATCore

extension JSONValue {
    var formatted: String {
        if let string { return string }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]
        return String(decoding:(try? encoder.encode(self)) ?? Data(),as:UTF8.self)
    }
    var bytes: Int {
        if case .number(let value) = self { return Int(exactly:value) ?? 0 }
        return 0
    }
}

struct WorkItemRecord: Identifiable {
    let raw: Object
    init(_ data: Object) { raw = data }
    var key: String { raw.text("task_id") }
    var team: String { raw.text("team_id") }
    var project: String { raw.text("project_id") }
    var group: String { team + "/" + project }
    var id: String { group + "/" + key }
    var title: String { raw.text("title").isEmpty ? key : raw.text("title") }
    var main: Bool { raw.text("task_kind") == "main" || (!key.isEmpty && raw.text("main_task_id") == key) }
    var parent: String {
        let parent = raw.text("parent_task_id")
        return parent.isEmpty && !main ? raw.text("main_task_id") : parent
    }
    var root: String { raw.text("main_task_id").isEmpty ? (parent.isEmpty ? key : parent) : raw.text("main_task_id") }
    var room: String { Self.roomID(raw.text("room_id")) }
    var owner: String { raw.text("assigned_to") }
    var status: String { raw.text("status") }
    var dependencies: [String] { raw["depends_on"]?.strings ?? [] }
    var stage: String {
        let exceptions = ["revision":"需修订","rejected":"需修订","failed":"失败","succeeded":"已完成","review":"待验收"]
        return exceptions[status] ?? TaskStage(status:status).rawValue
    }
    var finished: Bool { ["已完成","已取消","失败"].contains(stage) }
    var path: [String] { workflowNode ? ["projects",project,"tasks",key] : ["tasks",key] }
    var tracePath: [String] { (project.isEmpty ? ["tasks",root] : ["projects",project,"tasks",key]) + ["traces"] }
    var query: [String:String] { team.isEmpty ? [:] : ["team":team] }

    func related(_ other: Self) -> Bool { group == other.group && (root == other.root || !project.isEmpty) }
    func matches(_ query: String) -> Bool {
        query.isEmpty || [title,key,owner,team,project,projectName,raw.text("run_id")].contains { $0.localizedCaseInsensitiveContains(query) }
    }
}

struct WorkFile: Identifiable {
    enum Source {
        case task(WorkItemRecord,Object)
        case personal(String)
        case team(String)
        case media(String)
    }
    let source: Source
    let path: String
    let size: Int
    var date = ""
    var directory = false
    var name: String { String(path.split(separator:"/").last ?? "") }
    var id: String {
        switch source {
        case .task(let t,let o): return t.id + "/" + o.text("artifactId") + "/" + path
        case .personal(let owner): return "personal/" + owner + "/" + path
        case .team(let team): return "team/" + team + "/" + path
        case .media(let url): return url
        }
    }
    var type: String { (name as NSString).pathExtension.lowercased() }
    var detail: String { "\(type.uppercased()) · \(ByteCountFormatter.string(fromByteCount:Int64(size),countStyle:.file))" }
    static func safePath(_ path: String) -> [String]? {
        let parts = path.split(separator:"/",omittingEmptySubsequences:false).map(String.init)
        guard !parts.contains(where:{ ["",".",".."].contains($0) || $0.contains("\\") || $0.contains("\0") }) else { return nil }
        return parts
    }

    func read(_ login: LoginSession) async throws -> Data {
        let s = login.account
        let url: URL
        switch source {
        case .task(let task,let entry):
            var query = task.query
            if task.workflowNode {
                query["path"] = path
                url = s.controller.url(["api","v1"] + task.path + ["artifact"],query:query)
            } else {
                for key in ["name","artifactId","version"] where !entry.text(key).isEmpty { query[key] = entry.text(key) }
                url = s.controller.url(["api","v1"] + task.path + ["files"],query:query)
            }
        case .personal(let owner):
            guard let parts = Self.safePath(path) else { throw APIError.invalidResponse }
            url = s.controller.url(["api","v1","humans",owner,"files"] + parts)
        case .team(let team):
            let data = try await Dashboard.teamFiles(login,team:team,action:"download",query:["key":"teams/\(team)/" + path])
            return data
        case .media(let raw):
            guard let parts = Portrait.media(raw) else { throw APIError.invalidResponse }
            url = s.matrix.url(["_matrix","client","v1","media","download"] + parts)
        }
        return try await Dashboard.fetch(url,token:s.accessToken).0
    }
}

extension APIClient {
    func outputs(_ session: AccountSession,task: WorkItemRecord) async throws -> [WorkFile] {
        if task.workflowNode || task.projectSummary { return task.projectFiles }
        let doc = try await controllerJSON(session,task.path + ["files"],query:task.query)
        guard doc.text("taskId") == task.key else { throw APIError.invalidResponse }
        return doc.rows("files").map {
            WorkFile(source:.task(task,$0),path:$0.text("name"),size:$0["size"]?.bytes ?? 0,date:$0.text("updatedAt"))
        }
    }

    func personalFiles(_ s: AccountSession,owner: String) async throws -> [WorkFile] {
        var query = ["recursive":"1"]
        var files: [WorkFile] = []
        repeat {
            let page = try await controllerJSON(s,["humans",owner,"files"],query:query)
            for entry in page.rows("entries") where entry.text("path").hasPrefix("files/") {
                let path = String(entry.text("path").dropFirst(6))
                guard WorkFile.safePath(path) != nil else { continue }
                files.append(WorkFile(source:.personal(owner),path:path,size:entry["size"]?.bytes ?? 0,date:entry.text("updatedAt")))
            }
            guard let cursor = page["nextKey"]?.string,!cursor.isEmpty,cursor != query["cursor"] else { break }
            query["cursor"] = cursor
        } while !Task.isCancelled
        return files
    }
}

extension Dashboard {
    static func teamFiles(_ login: LoginSession,team: String,action: String = "",query: [String:String],
                          data: Data? = nil,type: String = "application/json") async throws -> Data {
        let path = ["dashboard","api","agentteams","teams",team,"files"] + (action.isEmpty ? [] : [action]) + [""]
        let url = login.account.controller.url(path,query:query)
        return try await fetch(url,token:login.cookie == nil ? login.account.accessToken : nil,cookie:login.cookie,
                               method:data == nil ? "GET" : "POST",body:data,type:type).0
    }

    static func folder(_ login: LoginSession,team: String,prefix: String) async throws -> [WorkFile] {
        let data = try await teamFiles(login,team:team,query:["prefix":prefix])
        let doc = try JSONDecoder().decode(Object.self,from:data)
        let root = "teams/\(team)/"
        guard doc.text("root") == root else { throw APIError.invalidResponse }
        return doc.rows("objects").compactMap { entry in
            guard entry.text("key").hasPrefix(root + prefix) else { return nil }
            let path = String(entry.text("key").dropFirst(root.count))
            return WorkFile(source:.team(team),path:path,size:entry["size"]?.bytes ?? 0,date:entry.text("lastModified"),
                            directory:entry["isPrefix"] == .bool(true))
        }
    }
}
