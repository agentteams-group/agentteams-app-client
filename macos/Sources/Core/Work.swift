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
    var status: String { TaskPersist.taskStatus(raw.text("status"),watch:TaskPersist.decode(raw["persist"])) }
    var dependencies: [String] { raw["depends_on"]?.strings ?? [] }
    var stage: String {
        switch status {
        case "prepared","waiting": return "待开始"
        case "active","running": return "进行中"
        case "revision","rejected": return "需修订"
        case "failed","error": return "失败"
        case "success","succeeded","done": return "已完成"
        case "review": return "待验收"
        default: return TaskStage(status:status).rawValue
        }
    }
    var finished: Bool { ["已完成","已取消","失败"].contains(stage) }
    func endTime(detail:Object,meta:Object) -> String {
        if stage == "已取消" {
            let cancellation = detail["cancellation"]?.object ?? raw["cancellation"]?.object
            for time in [cancellation?.text("cancelledAt"),cancellation?.text("cancelled_at"),meta.text("cancelled_at")] {
                if let time,!time.isEmpty { return time }
            }
        }
        return meta.text("completed_at")
    }
    var path: [String] { ["tasks",key] }
    var tracePath: [String] { ["tasks",root,"traces"] }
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
    let awaitingReview:Bool

    init(task:WorkItemRecord,records:[WorkItemRecord],complete:Bool) {
        let children = records.filter { $0.group == task.group && $0.parent == task.key }
        done = children.filter { $0.stage == "已完成" }.count
        total = !children.isEmpty && (complete || task.projectSummary) ? children.count : nil
        awaitingReview = ["in_progress","running","active"].contains(task.status) && total == done
        guard !task.finished else { current = nil; return }
        let completed = Set(children.filter { $0.stage == "已完成" }.map(\.key))
        current = children.first { ["待验收","需修订","受阻"].contains($0.stage) }
            ?? children.first { $0.stage == "进行中" }
            ?? children.first { $0.stage == "待开始" && $0.dependencies.allSatisfy(completed.contains) }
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
    var videoMessage = false
    var sensitive:Bool {
        if case .task(_,let data) = source { return data["sensitive"] == .bool(true) }
        return false
    }
    var name: String { String(path.split(separator:"/").last ?? "") }
    var parentDirectory:String { String(path.dropLast(name.count)) }
    var displayName:String {
        guard ["聊天附件/","任务文件/"].contains(parentDirectory),
              name.count > 37,name.dropFirst(36).first == "-",UUID(uuidString:String(name.prefix(36))) != nil else { return name }
        return String(name.dropFirst(37))
    }
    var copyDirectory:String {
        switch source {
        case .task: return "任务文件/"
        case .media: return "聊天附件/"
        default: return ["聊天附件/","任务文件/"].contains(parentDirectory) ? parentDirectory : ""
        }
    }
    var id: String {
        switch source {
        case .task(let t,let o): return t.id + "/" + o.text("artifactId") + "/" + o.text("version") + "/" + path
        case .personal(let owner): return "personal/" + owner + "/" + path
        case .team(let team): return "team/" + team + "/" + path
        case .media(let url): return url
        }
    }
    var movie: Bool { videoMessage || ["mp4","mov","m4v"].contains(type) }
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
    var previewByteLimit: Int { TaskWorkspaceKind.audioTypes.contains(type) ? 64 * 1024 * 1024 : Self.previewLimit }
    var tooLargeToPreview: Bool { size > previewByteLimit }

    func copyTarget(owner:String,team:String,prefix:String) throws -> WorkFile {
        let safe = displayName.replacingOccurrences(of:"[<>:\"/\\\\|?*\\x00-\\x1f\\x7f]",with:"_",options:.regularExpression)
        guard Self.safePath(safe)?.count == 1,!owner.isEmpty else { throw APIError.invalidResponse }
        // Collaboration-file copies receive their unique name from Controller.
        let filename = team.isEmpty || copyDirectory.isEmpty ? prefix + "-" + safe : safe
        return WorkFile(source:team.isEmpty ? .personal(owner) : .team(team),path:copyDirectory + filename,size:size)
    }

    func confirmCopy(_ result:Object,count:Int) throws -> WorkFile {
        switch source {
        case .personal:
            guard result.text("path") == "files/" + path,result["size"] == .number(Double(count)) else { throw APIError.invalidResponse }
            return WorkFile(source:source,path:path,size:count)
        case .team:
            let key = result.text("key")
            let saved = WorkFile(source:source,path:key,size:count)
            guard Self.safePath(key) != nil,saved.parentDirectory == parentDirectory,
                  parentDirectory.isEmpty ? saved.name == name : saved.name != name && saved.displayName == name
            else { throw APIError.invalidResponse }
            return saved
        default: throw APIError.invalidResponse
        }
    }

    func request(_ login: LoginSession) throws -> URLRequest {
        let s = login.account
        let url: URL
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
            url = s.controller.url(CoreTransport.sharedFiles,query:["team":team,"key":path])
        case .media(let raw):
            guard let parts = Portrait.media(raw) else { throw APIError.invalidResponse }
            url = s.matrix.url(["_matrix","client","v1","media","download"] + parts)
        }
        var request = URLRequest(url:url)
        request.httpShouldHandleCookies = false
        request.setValue("Bearer " + s.accessToken,forHTTPHeaderField:"Authorization")
        return request
    }

    func originalMedia(_ login: LoginSession,limit: Int? = nil) async throws -> FileDownload {
        guard case .media(let raw) = source else { throw APIError.invalidAddress }
        let req = try request(login)
        return try await ChatMediaCache.shared.original(login.account,mxc:raw,name:"original",limit:limit) {
            if let limit {
                return try await FileDownload(previewing:CoreTransport.preview(req,limit:limit),name:"original")
            }
            let temp = try await CoreTransport.download(req)
            defer { try? FileManager.default.removeItem(at:temp) }
            return try FileDownload(temporary:temp,name:"original")
        }
    }

    func read(_ login: LoginSession,limit: Int? = nil) async throws -> Data {
        if case .media = source {
            let file = try await originalMedia(login,limit:limit)
            return try withExtendedLifetime(file) { try Data(contentsOf:file.url,options:.mappedIfSafe) }
        }
        if let limit { return try await CoreTransport.preview(request(login),limit:limit) }
        let location = try await CoreTransport.download(request(login))
        defer { try? FileManager.default.removeItem(at:location) }
        try Task.checkCancellation()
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

extension CoreTransport {
    static let sharedFiles = ["api","v1","collaboration-files"]

    static func folder(_ login:LoginSession,team:String,prefix:String,title:String = "") async throws -> [WorkFile] {
        let root = title.isEmpty ? team : title
        guard WorkFile.safePath(team)?.count == 1,WorkFile.safePath(root)?.count == 1,
              prefix.isEmpty || (prefix.hasSuffix("/") && WorkFile.safePath(String(prefix.dropLast())) != nil)
        else { throw APIError.invalidResponse }
        let s = login.account
        let url = s.controller.url(sharedFiles,query:["team":team,"prefix":prefix])
        let data = try await fetch(url,token:s.accessToken).0
        let doc = try JSONDecoder().decode(Object.self,from:data)
        guard doc.text("root") == "teams/\(root)/shared/",case .array = doc["objects"] else { throw APIError.invalidResponse }
        return doc.rows("objects").compactMap { entry in
            let path = entry.text("key")
            let directory = entry["isPrefix"] == .bool(true)
            let size = entry["size"]?.bytes ?? 0
            guard path.hasPrefix(prefix),directory == path.hasSuffix("/"),
                  WorkFile.safePath(String(path.dropFirst(prefix.count).dropLast(directory ? 1 : 0)))?.count == 1,
                  !(size == 0 && [".keep",".agentteams-keep"].contains(String(path.dropFirst(prefix.count)))) else { return nil }
            return WorkFile(source:.team(team),path:path,size:size,date:entry.text("lastModified"),directory:directory)
        }
    }
}

extension WorkFile {
    // Root copies are administrator-only and use the existing create-only API.
    func rootCopyRequest(_ login: LoginSession) throws -> URLRequest {
        guard case .team(let team) = source, Self.safePath(team)?.count == 1,
              Self.safePath(path)?.count == 1 else { throw APIError.invalidAddress }
        let s = login.account
        var request = URLRequest(url:s.controller.url(["api","v1","teams",team,"shared-files",path]))
        request.httpMethod = "PUT"
        request.httpShouldHandleCookies = false
        request.setValue("Bearer " + s.accessToken,forHTTPHeaderField:"Authorization")
        request.setValue("*",forHTTPHeaderField:"If-None-Match")
        request.setValue("application/octet-stream",forHTTPHeaderField:"Content-Type")
        return request
    }

    func uploadCopy(_ bytes:Data,login:LoginSession,progress:Progress) async throws -> WorkFile {
        let s = login.account
        let response:Data
        switch source {
        case .personal:
            guard let url = try request(login).url else { throw APIError.invalidResponse }
            response = try await CoreTransport.fetch(url,token:s.accessToken,method:"PUT",body:bytes,
                                                 type:"application/octet-stream",progress:progress).0
        case .team(let team):
            guard Self.safePath(team)?.count == 1,Self.safePath(path) != nil else { throw APIError.invalidResponse }
            if parentDirectory.isEmpty {
                try await CoreTransport.createFile(rootCopyRequest(login),bytes:bytes,progress:progress)
                return WorkFile(source:source,path:path,size:bytes.count)
            }
            let url = s.controller.url(CoreTransport.sharedFiles,query:["team":team,"prefix":parentDirectory])
            let boundary = UUID().uuidString
            var body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(name)\"\r\nContent-Type: application/octet-stream\r\n\r\n".utf8)
            body.append(bytes)
            body.append(Data("\r\n--\(boundary)--\r\n".utf8))
            progress.totalUnitCount = Int64(body.count)
            response = try await CoreTransport.fetch(url,token:s.accessToken,
                method:"POST",body:body,type:"multipart/form-data; boundary=" + boundary,progress:progress).0
        default: throw APIError.invalidResponse
        }
        return try confirmCopy(JSONDecoder().decode(Object.self,from:response),count:bytes.count)
    }
}
