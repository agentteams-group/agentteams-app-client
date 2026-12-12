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

struct AssignmentProgress {
    let done:Int
    let total:Int?
    let current:WorkItemRecord?

    init(task:WorkItemRecord,records:[WorkItemRecord],complete:Bool) {
        let children = records.filter { $0.group == task.group && $0.parent == task.key }
        done = children.filter { $0.stage == "已完成" }.count
        total = !children.isEmpty && (complete || task.projectSummary) ? children.count : nil
        current = children.first { $0.stage == "进行中" } ?? children.first { !$0.finished }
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
    var imageMessage = false
    var name: String { String(path.split(separator:"/").last ?? "") }
    var id: String {
        switch source {
        case .task(let t,let o): return t.id + "/" + o.text("artifactId") + "/" + o.text("version") + "/" + path
        case .personal(let owner): return "personal/" + owner + "/" + path
        case .team(let team): return "team/" + team + "/" + path
        case .media(let url): return url
        }
    }
    var type: String { (name as NSString).pathExtension.lowercased() }
    var detail: String {
        let label = type.isEmpty ? "文件" : type.uppercased()
        return size > 0 ? label + " · " + ByteCountFormatter.string(fromByteCount:Int64(size),countStyle:.file) : label
    }
    static func safePath(_ path: String) -> [String]? {
        let parts = path.split(separator:"/",omittingEmptySubsequences:false).map(String.init)
        guard !parts.contains(where:{ ["",".",".."].contains($0) || $0.contains("\\") || $0.contains("\0") }) else { return nil }
        return parts
    }

    var origin: String {
        switch source {
        case .task(let item,_): return [item.team,item.title,path].filter { !$0.isEmpty }.joined(separator:" / ")
        case .personal: return "个人文件 / " + path
        case .team(let team): return team + " / " + path
        case .media: return "会话附件"
        }
    }
    static let previewLimit = 32 * 1024 * 1024
    var tooLargeToPreview: Bool { size > Self.previewLimit }

    func copyTarget(owner:String,team:String,prefix:String) throws -> WorkFile {
        let safe = name.replacingOccurrences(of:"[<>:\"/\\\\|?*\\r\\n]",with:"_",options:.regularExpression)
        guard !safe.isEmpty,!owner.isEmpty else { throw APIError.invalidResponse }
        return WorkFile(source:team.isEmpty ? .personal(owner) : .team(team),path:prefix + "-" + safe,size:size)
    }

    func request(_ login: LoginSession) throws -> URLRequest {
        let s = login.account
        let url: URL
        var cookie: String?
        guard !directory else { throw APIError.invalidResponse }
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
            guard Self.safePath(path) != nil,Self.safePath(team)?.count == 1 else { throw APIError.invalidResponse }
            url = s.controller.url(["dashboard","api","agentteams","teams",team,"files","download",""],
                                   query:["key":"teams/\(team)/" + path])
            cookie = login.cookie
        case .media(let raw):
            guard let parts = Portrait.media(raw) else { throw APIError.invalidResponse }
            url = s.matrix.url(["_matrix","client","v1","media","download"] + parts)
        }
        var request = URLRequest(url:url)
        if let cookie { request.setValue(cookie,forHTTPHeaderField:"Cookie") }
        else { request.setValue("Bearer " + s.accessToken,forHTTPHeaderField:"Authorization") }
        return request
    }

    func read(_ login: LoginSession,limit: Int? = nil) async throws -> Data {
        let location = try await Dashboard.download(request(login))
        defer { try? FileManager.default.removeItem(at:location) }
        try Task.checkCancellation()
        if let limit,let size = try location.resourceValues(forKeys:[.fileSizeKey]).fileSize,size > limit {
            throw CocoaError(.fileReadTooLarge)
        }
        return try Data(contentsOf:location,options:.mappedIfSafe)
    }
}

extension APIClient {
    func outputs(_ session: AccountSession,task: WorkItemRecord) async throws -> [WorkFile] {
        if task.workflowNode || task.projectSummary { return task.projectFiles }
        let doc = try await controllerJSON(session,task.path + ["files"],query:task.query)
        guard doc.text("taskId") == task.key else { throw APIError.invalidResponse }
        return doc.rows("files").map {
            WorkFile(source:.task(task,$0),path:$0.text("name"),size:$0["size"]?.bytes ?? 0,
                     date:$0["updatedAt"]?.string ?? task.raw.text("created_at"))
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
        guard prefix.isEmpty || (prefix.hasSuffix("/") && WorkFile.safePath(String(prefix.dropLast())) != nil) else {
            throw APIError.invalidResponse
        }
        let data = try await teamFiles(login,team:team,query:["prefix":prefix])
        let doc = try JSONDecoder().decode(Object.self,from:data)
        let root = "teams/\(team)/"
        guard doc.text("root") == root else { throw APIError.invalidResponse }
        return doc.rows("objects").compactMap { entry in
            guard entry.text("key").hasPrefix(root + prefix) else { return nil }
            let path = String(entry.text("key").dropFirst(root.count))
            let directory = entry["isPrefix"] == .bool(true)
            guard path != prefix,directory == path.hasSuffix("/"),
                  WorkFile.safePath(directory ? String(path.dropLast()) : path) != nil else { return nil }
            return WorkFile(source:.team(team),path:path,size:entry["size"]?.bytes ?? 0,date:entry.text("lastModified"),directory:directory)
        }
    }
}
