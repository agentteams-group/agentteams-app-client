import ATCore
import Foundation

enum TaskWorkspaceKind: String, CaseIterable {
    case development, ppt, video, music
    static let audioTypes = ["mp3","wav","flac","m4a","ogg","aac"]
    var title: String {
        switch self {
        case .development: "研发工作台"
        case .ppt: "PPT 审稿"
        case .video: "视频审片"
        case .music: "音乐制作"
        }
    }
    var symbol: String {
        switch self {
        case .development: "chevron.left.forwardslash.chevron.right"
        case .ppt: "rectangle.on.rectangle"
        case .video: "film"
        case .music: "music.note"
        }
    }
    func includesSource(_ file: WorkFile) -> Bool {
        if accepts(file) { return true }
        guard self != .development, self != .music, !file.sensitive, !file.directory else { return false }
        return file.path == "preview/current.json" || (self == .video && file.type == "md" &&
            file.path.range(of:"storyboard|分镜",options:[.regularExpression,.caseInsensitive]) != nil)
    }
    func accepts(_ file: WorkFile) -> Bool {
        guard !file.sensitive, !file.directory else { return false }
        switch self {
        case .development: return false
        case .ppt: return ["ppt","pptx"].contains(file.type)
        case .video: return file.movie || file.type == "webm"
        case .music: return Self.audioTypes.contains(file.type)
        }
    }
}

struct TaskWorkspaceContext {
    let kind: TaskWorkspaceKind
    let files: [WorkFile]
    let item: WorkItemRecord
    let room: String
    let detail: Object

    init?(_ item: WorkItemRecord, detail: Object, kind: TaskWorkspaceKind = .development, files: [WorkFile] = []) {
        guard !item.projectSummary, !detail.isEmpty else { return nil }
        let room = item.room.isEmpty ? WorkItemRecord.roomID(detail.text("roomId")) : item.room
        guard !room.isEmpty else { return nil }
        if let tags = detail["workbenches"] ?? item.raw["workbenches"] {
            guard tags.strings.contains(kind.rawValue) else { return nil }
        } else if kind == .music {
            let names = detail.rows("artifacts").map { $0.text("name") } + (detail["deliverables"]?.strings ?? [])
            let titles = [item.title] + detail.rows("nodes").map { $0.text("title") }
            guard files.contains(where:kind.accepts) ||
                    names.contains(where:{ TaskWorkspaceKind.audioTypes.contains(($0 as NSString).pathExtension.lowercased()) }) ||
                    titles.contains(where:{ $0.range(of:#"音乐制作|写歌|改歌|创作歌曲|制作配乐|\bmusic production\b"#,options:[.regularExpression,.caseInsensitive]) != nil })
            else { return nil }
        } else if kind != .development {
            let names = detail.rows("artifacts").map { $0.text("name").lowercased() }
            let suffixes = kind == .ppt ? [".ppt",".pptx"] : [".mp4",".mov",".m4v",".webm"]
            guard files.contains(where:kind.accepts) || names.contains(where:{ name in suffixes.contains(where:name.hasSuffix) }) else { return nil }
        } else {
            let hints = [item.title,detail.text("spec"),detail.text("description")] +
                detail.rows("nodes").map { $0.text("title") } + (detail["deliverables"]?.strings ?? [])
            let pattern = #"研发|开发|编程|代码|重构|单元测试|前端|后端|修复.{0,10}(问题|缺陷|故障)|\b(bugfix|bug|coding|refactor|implement|github|git|repository|pull request)\b|\.(tsx?|jsx?|go|py|rs|java|vue)\b"#
            guard hints.contains(where:{ $0.range(of:pattern,options:[.regularExpression,.caseInsensitive]) != nil }) else { return nil }
        }
        self.kind = kind
        self.files = files.filter(kind.includesSource)
        self.item = item
        self.room = room
        self.detail = detail
    }
}

struct DevelopmentEdit: Identifiable, Sendable {
    struct Checkout: Hashable {
        let workspace, branch, author: String
        var label: String {
            let scope = workspace.isEmpty ? String(author.dropFirst().prefix { $0 != ":" }) : workspace
            return scope + " / " + (branch.isEmpty ? "未上报分支" : branch)
        }
    }
    struct File: Hashable {
        let workspace, branch, path, authorScope: String
        var checkout: Checkout { Checkout(workspace:workspace,branch:branch,author:authorScope) }
    }
    let id: [String]
    let file: File
    let base: String
    let time: Int
    var submission: String? = nil
    var status: String
    let snippet, source: String
    let widths: [Int]
    var agent: String { id[0] }
    var name: String { String(agent.dropFirst().prefix { $0 != ":" }) }
    var label: String {
        if submission != nil { return "已交付" }
        switch status {
        case "running": return "编辑中"
        case "failed": return "失败"
        case "succeeded": return "已保存"
        default: return "状态未知"
        }
    }

    private static func safe(_ text: String) -> String {
        guard text.utf8.count <= 512, text.rangeOfCharacter(from:.controlCharacters) == nil else { return "" }
        return text.trimmingCharacters(in:.whitespaces)
    }

    // Only an adapter's file_activity can attribute a shell operation to a file.
    static func collect(_ room: ChatRoom, agents: Set<String>, now: Date = Date()) -> [Self] {
        guard !room.encrypted else { return [] }
        let hidden = Set(room.events.values.filter { $0.type == "m.room.redaction" }
            .compactMap { $0.redacts ?? $0.content["redacts"]?.string })
        var ended = Set<[String]>()
        var calls = [[String]:[Self]]()
        var submissions = [[String]:[Self]]()
        let events = room.events.values.filter { $0.type == "m.room.message" && agents.contains($0.sender ?? "") }
        for event in events.sorted(by:MatrixEvent.earlier) {
            guard let sender = event.sender, let eid = event.event_id, !hidden.contains(eid) else { continue }
            var body = event.content
            if let target = event.replacementID {
                guard !hidden.contains(target), room.events[target]?.sender == sender,
                      room.events[target]?.type == "m.room.message", room.events[target]?.content.isEmpty == false,
                      let content = body["m.new_content"]?.object else { continue }
                body.merge(content) { _,new in new }
            }
            if let execution = body["com.agentteams.execution"]?.object,
               ["completed","failed","stopped","stopping","unavailable"].contains(execution.text("status")) {
                ended.insert([sender,execution.text("message_run_id")])
            }
            guard let run = body["org.agentteams.run"]?.object,run.text("version") == "1",
                  !run.text("run_id").isEmpty else { continue }
            let key = [sender,run.text("run_id")]
            for block in run.rows("blocks") {
                if block.text("type") == "end" { ended.insert(key) }
                let status = block.text("status"), call = block.text("tool_call_id")
                let start = block["started_at"]?.bytes ?? 0, finish = block["finished_at"]?.bytes ?? 0
                guard block.text("type") == "tool_call", !block.text("tool_name").isEmpty, !call.isEmpty, start > 0,
                      block["timing_estimated"] != .bool(true), ["running","succeeded","failed"].contains(status) else { continue }
                let id = key + [call]
                let old = calls[id] ?? []
                if status == "running", let prior = old.first, prior.status != "running" { continue }
                if status != "running", finish < start { calls[id] = nil; continue }
                let args = block["arguments"]?.object ?? [:]
                // A receipt is delivery evidence only. Never infer edit time, branch or content from it.
                if status == "succeeded", args.text("action") == "submit", !args.text("taskId").isEmpty {
                    let paths = (args["files"]?.strings ?? []).prefix(32)
                    submissions[id] = paths.compactMap { path -> Self? in
                        guard safe(path) == path, WorkFile.safePath(path) != nil else { return nil }
                        let file = File(workspace:"",branch:"",path:path,authorScope:sender)
                        return Self(id:id + [path],file:file,base:"",time:finish,submission:args.text("taskId"),
                                    status:status,snippet:"",source:"",widths:[])
                    }
                }
                let native = ["write_file","edit_file","file_write","write","edit","multiedit"].contains(block.text("tool_name").lowercased())
                let fallback = native ? ["file_path","path","filePath"].compactMap { args[$0]?.string }.first : nil
                let extra = block["file_activity"]?.object == nil ? [] : block.rows("additional_files")
                let targets = [block["file_activity"]?.object ?? [:]] + extra.prefix(31)
                var edits = [Self]()
                for i in 0..<max(targets.count,old.count) {
                    let prior = i < old.count ? old[i] : nil
                    let info: Object = i < targets.count ? targets[i] : [:]
                    let raw = safe(info["path"]?.string ?? prior?.file.path ?? (i == 0 ? fallback : nil) ?? "")
                        .replacingOccurrences(of:"\\",with:"/")
                    guard !raw.isEmpty,!raw.split(separator:"/").contains(".."),!raw.hasSuffix("/") else { continue }
                    let absolute = raw.hasPrefix("/") || raw.hasPrefix("~") || raw.dropFirst().hasPrefix(":")
                    let path = absolute ? String(raw.split(separator:"/").last ?? "") : raw
                    guard !path.isEmpty, path != "." else { continue }
                    let workspace = safe(info["workspace"]?.string ?? prior?.file.workspace ?? "")
                    let branch = safe(info["branch"]?.string ?? prior?.file.branch ?? "")
                    let file = File(workspace:workspace,branch:branch,path:path,
                                    authorScope:workspace.isEmpty || branch.isEmpty ? sender : "")
                    let same = prior?.file.path == path ? prior : nil
                    var snippet = same?.snippet ?? "", source = same?.source ?? ""
                    var widths = same?.widths ?? []
                    if case .array(let values) = info["line_widths"] {
                        widths = values.prefix(32).map { min(160,max(0,$0.bytes)) }
                    }
                    if snippet.isEmpty, args["truncated"] != .bool(true) {
                        let patch = args.rows("changes").first { $0.text("path") == path || $0.text("path").hasSuffix("/"+path) }
                        let text = i == 0 ? ["content","new_text","new_string","new_str","newString","text"].compactMap { args[$0]?.string }.first : nil
                        let diff = patch?["kind"]?.object?.text("type") == "delete" ? nil : patch?["diff"]?.string
                        if let code = text ?? diff, !code.contains("\0"), !code.isEmpty {
                            snippet = String(code.prefix(2400)); source = "变更片段"
                        } else if widths.isEmpty,status == "succeeded",!args.text("command").isEmpty,!args.text("command").contains("\0") {
                            snippet = String(args.text("command").prefix(2400)); source = "写入命令"
                        }
                    }
                    edits.append(Self(id:id + [String(i)],file:file,base:safe(info["base_branch"]?.string ?? prior?.base ?? ""),
                                      time:status == "running" ? start : finish,status:status,snippet:snippet,source:source,widths:widths))
                }
                calls[id] = edits
            }
        }
        var result = calls.values.flatMap { $0 }.compactMap { edit -> Self? in
            var result = edit
            if edit.status == "running" {
                guard !ended.contains(Array(edit.id.prefix(2))) else { return nil }
                let age = now.timeIntervalSince1970 - Double(edit.time)/1000
                if age >= 120 || age < -15 { result.status = "unknown" }
            }
            return result
        }
        var saved = Set<[String]>()
        for edit in result where edit.status == "succeeded" {
            let key = Array(edit.id.prefix(2))
            saved.insert(key + [edit.file.path])
            saved.insert(key + [edit.file.workspace + "/" + edit.file.path])
        }
        for receipt in submissions.values.flatMap({ $0 }) {
            if saved.insert(Array(receipt.id.prefix(2)) + [receipt.file.path]).inserted { result.append(receipt) }
        }
        return result.sorted { $0.time == $1.time ? $0.id.lexicographicallyPrecedes($1.id) : $0.time > $1.time }
    }
}

struct DevelopmentOutput: Hashable {
    let task, team, name, version, artifact: String

    // Bind a preview to an accepted, versioned output from the same author and path.
    init?(_ edit: DevelopmentEdit, detail: Object, team: String, finalOnly: Bool = false) {
        guard edit.status == "succeeded" else { return nil }
        let nodes = detail.rows("nodes").filter { $0.text("assignedTo") == edit.name && $0.text("status") == "completed" }
        var catalog = detail.rows("artifacts")
        if !finalOnly {
            for result in detail.rows("acceptedResults") where result.text("assignedTo") == edit.name && result.text("status") == "completed" {
                let key = result.text("id")
                for var entry in result["candidate"]?.object?.rows("artifacts") ?? [] {
                    let listed = catalog.contains { $0.text("taskId") == key && $0.text("name") == entry.text("name") }
                    if listed { continue }
                    entry["taskId"] = .string(key)
                    catalog.append(entry)
                }
            }
        }
        let matches = catalog.filter { file in
            let path = file.text("name")
            return (edit.submission == nil || edit.submission == file.text("taskId")) && nodes.contains { $0.text("taskId") == file.text("taskId") } &&
                file.text("kind") == "output" && file["sensitive"] != .bool(true) &&
                (path == edit.file.path || path == edit.file.workspace + "/" + edit.file.path)
        }
        guard matches.count == 1, let file = matches.first,
              !file.text("taskId").isEmpty, !file.text("version").isEmpty, !file.text("artifactId").isEmpty,
              WorkFile.safePath(file.text("name")) != nil else { return nil }
        self.team = team
        task = file.text("taskId")
        name = file.text("name")
        version = file.text("version")
        artifact = file.text("artifactId")
    }

    func read(_ api: APIClient, session: AccountSession) async throws -> String {
        let query = ["team":team,"name":name,"artifactId":artifact,"version":version,"view":"text","limit":"4096"]
        let value = try await api.controllerJSON(session,["tasks",task,"files"],query:query)
        guard value.text("taskId") == task, value.text("version") == version, value.text("name") == name,
              value["sensitive"] != .bool(true) else { throw APIError.invalidResponse }
        return String(value.text("text").prefix(4096))
    }
}
