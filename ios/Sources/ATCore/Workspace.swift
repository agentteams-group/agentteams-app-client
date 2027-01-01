import Foundation

public struct TaskProgressGroup: Decodable, Sendable, Equatable {
    public let title, status: String
    public let steps: [String]
}

public struct TaskPersist: Decodable, Sendable, Equatable {
    public let mode, state, generation: String
    public let goal, checkedAt, startedAt: String?
    public let deadline: String?
    public let maxTokens, tokensUsed: Int64?
    public var deadlineDate: Date? {
        guard let deadline else { return nil }
        return (try? Date(deadline,strategy:.iso8601)) ??
            (try? Date(deadline,strategy:.iso8601.time(includingFractionalSeconds:true)))
    }
    public var needsDeadline: Bool { state == "expired" || (deadlineDate.map { $0 <= Date() } ?? false) }
    public var needsBudget: Bool {
        if state == "budget_reached" { return true }
        guard let maxTokens, let tokensUsed else { return false }
        return tokensUsed >= maxTokens
    }
    public var paused: Bool { state == "budget_reached" || needsDeadline }
    public static func taskStatus(_ status: String, watch: TaskPersist?) -> String {
        guard !["completed","cancelled","revision","blocked","failed","error"].contains(status) else { return status }
        return watch?.paused == true ? "paused" : status
    }

    package static func decode(_ value: JSONValue?) -> TaskPersist? {
        guard let value else { return nil }
        return try? JSONDecoder().decode(Self.self,from:JSONEncoder().encode(value))
    }
    public var limitsSummary: String {
        var parts: [String] = []
        if let deadlineDate { parts.append("截止 \(deadlineDate.formatted(date:.abbreviated,time:.shortened))") }
        if let maxTokens { parts.append("Token 用量 \(tokensUsed.map(String.init) ?? "待上报") / \(maxTokens)") }
        return parts.joined(separator:" · ")
    }
    public struct Details: Decodable, Sendable, Equatable {
        public let done, total, groupDone, groupTotal: Int?
    }
    public let details: Details?
    public var progress: String {
        if state == "budget_reached" { return "已暂停 · Token 预算已用完" }
        if paused { return "已暂停 · 已到截止时间" }
        if state == "usage_unavailable" { return "用量暂不可用，等待重新核对" }
        if state == "pending" { return "等待巡检" }
        if state == "unavailable" { return "暂时不可用" }
        if let done = details?.groupDone, let total = details?.groupTotal, total > 0, done >= 0, done <= total {
            return done == total ? "核对目标" : "阶段 \(done)/\(total)"
        }
        if let done = details?.done, let total = details?.total, total > 0, done >= 0, done <= total {
            return done == total ? "核对目标" : "步骤 \(done)/\(total)"
        }
        return state == "checking" ? "核对目标" : "跟进中"
    }
}

package struct PersistDraft {
    package var limitTime = false
    package var deadline = Date().addingTimeInterval(3600)
    package var budget = ""
    package init() {}
    package func selectedDeadline(_ current: TaskPersist?) -> Date? {
        limitTime || current?.needsDeadline == true ? deadline : nil
    }
    package func tokens() throws -> Int64? {
        let raw = budget.trimmingCharacters(in:.whitespacesAndNewlines)
        if raw.isEmpty { return nil }
        guard let value = Int64(raw), value > 0 else { throw PersistError.budget }
        return value
    }
}

private enum PersistError: LocalizedError {
    case deadline, budget, used, generation
    var errorDescription: String? {
        switch self {
        case .deadline: "请选择未来的截止时间。"
        case .budget: "Token 总预算应为 1 至 9007199254740991 之间的整数。"
        case .used: "新的 Token 总预算必须大于已上报用量。"
        case .generation: "持续模式已变化，请刷新后重试。"
        }
    }
}

extension TaskPersist {
    package static func requestBody(mode: String, goal: String, current: TaskPersist?,
                                    deadline: Date?, maxTokens: Int64?) throws -> [String:JSONValue] {
        var body: [String:JSONValue] = ["mode":.string(mode),"goal":.string("")]
        if let current {
            guard !current.generation.isEmpty else { throw PersistError.generation }
            body["generation"] = .string(current.generation)
        }
        if mode == "off" { return body }
        guard mode == "follow_up" else { throw APIError.invalidResponse }
        body["goal"] = .string(current?.goal ?? goal)
        if let deadline {
            guard deadline.timeIntervalSinceNow >= 1 else { throw PersistError.deadline }
            body["deadline"] = .string(deadline.ISO8601Format())
        } else if current?.needsDeadline == true {
            throw PersistError.deadline
        }
        if let maxTokens {
            guard maxTokens > 0, maxTokens <= 9_007_199_254_740_991 else { throw PersistError.budget }
            body["maxTokens"] = .number(Double(maxTokens))
        }
        if let current, current.needsBudget {
            guard let maxTokens, maxTokens > (current.tokensUsed ?? current.maxTokens ?? 0) else {
                throw PersistError.used
            }
        }
        if let budget = maxTokens ?? current?.maxTokens, let used = current?.tokensUsed, budget <= used {
            throw PersistError.used
        }
        return body
    }
}

public enum TaskWorkbench: String, CaseIterable, Sendable {
    case development, ppt, video, music

    public static func selected(_ tags: [String]) -> [Self] {
        allCases.filter { tags.contains($0.rawValue) }
    }

    public static func discover(hints: [String], filenames: [String] = []) -> [Self] {
        let extensions = Set(filenames.map { ($0 as NSString).pathExtension.lowercased() })
        func matches(_ pattern: String) -> Bool {
            hints.contains { $0.range(of:pattern,options:[.regularExpression,.caseInsensitive]) != nil }
        }
        return allCases.filter {
            switch $0 {
            case .development:
                return !extensions.isDisjoint(with:["diff","patch","swift","kt","go","rs","js","jsx","tsx","ts","java","py","vue","html","css","sh","sql"]) ||
                    matches(#"研发|开发|编程|代码|重构|单元测试|前端|后端|修复.{0,10}(问题|缺陷|故障|报错|崩溃)|\b(bugfix|bug|coding|refactor|implement|github|git|repository|pull request|fix (?:a |the )?(?:crash|regression))\b|\.(tsx?|jsx?|go|py|rs|java|vue|kt|swift|diff|patch)\b"#)
            case .ppt:
                return !extensions.isDisjoint(with:["ppt","pptx"]) || matches(#"ppt|演示文稿|演示稿|幻灯片|powerpoint|\bslides?\b"#)
            case .video:
                return !extensions.isDisjoint(with:["mp4","mov","m4v","webm"]) || matches(#"短剧|分镜|审片|视频(?:生成|剪辑|制作|创作|审阅|合成|任务|返工|工作台|$)|(?:制作|创作|生成|剪辑|合成|交付).{0,14}视频|\b(storyboard|video (editing|production|generation))\b"#)
            case .music:
                return !extensions.isDisjoint(with:["mp3","wav","flac","m4a","ogg","aac"]) || matches(#"音乐制作|(?:创作|生成|制作|改编)[^。！？\n]*纯音乐|写歌|改歌|配乐|编曲|作曲|(?:创作|生成|制作|改编|写).{0,10}(歌曲|音乐|首歌)|\b(music production|(write|compose|produce|make) (a |an )?(song|soundtrack|score|music))\b"#)
            }
        }
    }

    public var title: String {
        switch self {
        case .development: "研发"
        case .ppt: "PPT 审稿"
        case .video: "视频审片"
        case .music: "音乐制作"
        }
    }

    public func accepts(_ file: WorkspaceFile) -> Bool {
        guard !file.sensitive else { return false }
        let ext = (file.name as NSString).pathExtension.lowercased()
        switch self {
        case .development: return ["patch","diff","zip","tar","gz","go","py","rs","swift","kt","java","js","jsx","ts","tsx","vue","html","css","json","yaml","yml","sh","sql"].contains(ext)
        case .ppt: return ["ppt","pptx","pdf"].contains(ext)
        case .video: return ["mp4","mov","m4v","webm"].contains(ext)
        case .music: return ["mp3","wav","flac","m4a","ogg","aac"].contains(ext)
        }
    }
}

public struct TaskSnapshot: Decodable, Sendable {
    public let task: Detail
    public struct Detail: Decodable, Sendable {
        public let id: String
        public let title, team, roomId, status, spec, summary, assignedTo, originEventId, resultStatus: String?
        public let persist: TaskPersist?
        public let workbenches: [String]?
        private struct Notifications: Decodable {
            struct Handoff: Decodable { let status: String? }
            let handoff: Handoff?
        }
        private let notifications: Notifications?
        package var handoffFailed: Bool { notifications?.handoff?.status == "failed" }
        public let nodes: [TaskNode]?
        public let progressGroups: [TaskProgressGroup]?
        public let artifacts: [Artifact]?
        private let projectId: String?

        package func matches(_ task: BoardTask) -> Bool {
            id == task.taskID && (team == nil || team == (task.teamID ?? "")) &&
                (projectId == nil || projectId == task.projectID)
        }
    }
}

public struct TaskNode: Decodable, Sendable, Identifiable {
    public let id, taskId: String
    public let title, assignedTo, status, spec: String?
    public let dependsOn: [String]?

    public static func layers(_ nodes: [TaskNode]) -> [[TaskNode]] {
        var remaining = nodes
        var layers: [[TaskNode]] = []
        while !remaining.isEmpty {
            let ids = Set(remaining.map(\.taskId))
            let next = remaining.filter { ids.isDisjoint(with: $0.dependsOn ?? []) }
            if next.isEmpty { layers.append(remaining); break }
            layers.append(next)
            let placed = Set(next.map(\.taskId))
            remaining.removeAll { placed.contains($0.taskId) }
        }
        return layers
    }
}

public struct Artifact: Decodable, Sendable {
    public let sensitive: Bool?
    public let taskId, artifactId, version, kind: String?
    public let name: String
    public let size: Int64?
    public func file(task: String, team: String?) -> WorkspaceFile {
        var file = WorkspaceFile(name: name, source: .artifact(task: taskId ?? task, team: team, id: artifactId, version: version), size: size)
        file.sensitive = sensitive == true
        return file
    }
}

public struct ArtifactList: Decodable, Sendable {
    package let taskId: String?
    public let files: [Artifact]?
}
public struct FilePage: Decodable, Sendable {
    public struct Item: Decodable, Sendable {
        public let path: String
        public let size: Int64?
        public func file(owner: String) -> WorkspaceFile? {
            let parts = path.components(separatedBy: "/")
            guard parts.count > 1, parts.first == "files", parts.allSatisfy(WorkspaceFile.safeName),
                  let name = parts.last else { return nil }
            return WorkspaceFile(name: name, source: .personal(owner: owner, folder: Array(parts.dropFirst().dropLast())), size: size)
        }
    }
    public let entries: [Item]
    public let nextKey: String?
}

public struct Directory: Decodable, Sendable {
    public struct Entry: Decodable, Sendable, Identifiable {
        public let name, type: String
        public let size: Int64?
        public let updatedAt: String?
        public var id: String { name }
    }
    public let entries: [Entry]?
}

public struct WorkspaceFile: Identifiable, Hashable, Sendable {
    public enum Source: Hashable, Sendable {
        case artifact(task: String, team: String?, id: String?, version: String?)
        case personal(owner: String, folder: [String])
        case matrix(String)
    }
    public let name: String
    public let source: Source
    fileprivate var project: String?
    fileprivate var declaredPath: String?
    package fileprivate(set) var isResult = false
    package fileprivate(set) var sensitive = false
    public let size: Int64?
    public let isVideo: Bool
    public var id: Self { self }
    public init(name: String, source: Source, size: Int64? = nil, isVideo: Bool = false) {
        self.name = name; self.source = source; self.size = size; self.isVideo = isVideo
    }
    public static func safeName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\\") && !name.contains("\0")
    }
    public var localName: String? {
        guard case .artifact = source else { return Self.safeName(name) ? name : nil }
        let parts = name.components(separatedBy:"/")
        return parts.allSatisfy(Self.safeName) ? parts.last : nil
    }
    public var path: [String] {
        switch source {
        case .artifact(let task, _, _, _):
            return ["tasks", task, "files"]
        case .personal(let owner, let folder): return ["humans", owner, "files"] + folder + [name]
        case .matrix: return []
        }
    }
    public var query: [String: String] {
        guard case .artifact(_, let team, let id, let version) = source else { return [:] }
        var query: [String: String] = [:]
        if let team, !team.isEmpty { query["team"] = team }
        if let id, !id.isEmpty { query["artifactId"] = id } else { query["name"] = name }
        if let version, !version.isEmpty { query["version"] = version }
        return query
    }
}

extension Workflow.Detail {
    func outputs(project: String, team: String?) -> [WorkspaceFile] {
        var seen = Set<String>()
        let paths = [result_path].compactMap { $0 } + (deliverables ?? []).compactMap(\.string)
        return paths.compactMap { path in
            let parts = path.components(separatedBy:"/")
            guard parts.count >= 4, parts.allSatisfy(WorkspaceFile.safeName), !path.contains(".."),
                  parts[0] == "shared", seen.insert(path).inserted else { return nil }
            let taskLocal = parts[1] == "tasks" && parts[2] == task_id
            guard taskLocal || (parts[1] == "projects" && parts[2] == project) else { return nil }
            let result = path == result_path
            // Current task submissions expose immutable blob keys in the legacy projection.
            let blob = taskLocal && parts.count == 5 && parts[3] == "artifacts" &&
                parts[4].count == 64 && parts[4].allSatisfy(\.isHexDigit)
            if blob && !result { return nil }
            let offset = taskLocal && parts[3] == "workspace" && parts.count > 4 ? 4 : 3
            let name = blob ? "result.md" : parts.dropFirst(offset).joined(separator:"/")
            var file = WorkspaceFile(name:name,source:.artifact(task:task_id,team:team,id:nil,version:nil))
            file.project = project
            file.declaredPath = path
            file.isResult = result
            return file
        }
    }
}

extension BoardTask {
    package func outputFiles(_ artifacts: [Artifact], resultPath: String? = nil) -> [WorkspaceFile] {
        var seen = Set<WorkspaceFile>()
        let result = resultPath ?? projectFiles.first(where:\.isResult)?.declaredPath
        let files = artifacts.filter { $0.kind != "input" }.map { artifact -> WorkspaceFile in
            var file = artifact.file(task:taskID,team:teamID)
            if (artifact.taskId ?? taskID) == taskID, let result {
                let root = "shared/tasks/\(taskID)/"
                file.isResult = result == root + artifact.name || result == root + "workspace/" + artifact.name ||
                    artifact.version.map { result == root + "artifacts/" + $0 } == true
            }
            return file
        }.filter { seen.insert($0).inserted }
        let names = Set(files.filter { $0.path == ["tasks",taskID,"files"] }.map(\.name))
        return files + projectFiles.filter { file in
            !names.contains(file.name) || file.declaredPath?.hasPrefix("shared/projects/") == true
        }
    }
}

extension APIClient {
    public func data(_ session: AccountSession, file: WorkspaceFile) async throws -> Data {
        if case .matrix(let mxc) = file.source { return try await download(session, mxc: mxc) }
        return try await bytes(session, path: file.path, query: file.query)
    }

    package func nodeOutputs(_ session: AccountSession, task: BoardTask, id: String, pending: Bool) async throws -> [WorkspaceFile] {
        let list: ArtifactList
        do { list = try await detail(ArtifactList.self,session,task:task,part:"files",node:id) }
        catch APIError.http(404,_) where pending { return [] }
        let items = list.files ?? []
        guard (list.taskId ?? id) == id, items.allSatisfy({ ($0.taskId ?? id) == id }) else {
            throw APIError.invalidResponse
        }
        return items.filter { $0.kind != "input" }.map { $0.file(task:id,team:task.teamID) }
    }

    package func setPersist(_ s: AccountSession, task: BoardTask, mode: String, goal: String,
                            current: TaskPersist? = nil, deadline: Date? = nil, maxTokens: Int64? = nil) async throws -> TaskSnapshot.Detail {
        let team = task.teamID ?? ""
        let body = try TaskPersist.requestBody(mode:mode,goal:goal,current:current,deadline:deadline,maxTokens:maxTokens)
        let result = try await request(TaskSnapshot.self, server: s.controller,
            path: ["api","v1","tasks",task.taskID,"persist"], token: s.accessToken, method: "POST",
            query: team.isEmpty ? [:] : ["team":team], body:body)
        guard result.task.matches(task), (result.task.persist?.mode ?? "off") == mode,
              result.task.status != "paused", result.task.persist?.paused != true,
              body["goal"] == .string("") || result.task.persist?.goal == body["goal"]?.string,
              mode == "off" || maxTokens == nil || result.task.persist?.maxTokens == maxTokens,
              mode == "off" || deadline == nil || result.task.persist?.deadlineDate?.ISO8601Format() == deadline?.ISO8601Format()
        else { throw APIError.invalidResponse }
        return result.task
    }

    public func detail<T: Decodable>(_ type: T.Type, _ session: AccountSession, task: BoardTask,
                                      part: String? = nil, node: String? = nil) async throws -> T {
        let path = ["api","v1","tasks",node ?? task.taskID] + (part.map { [$0] } ?? [])
        let team = task.teamID ?? ""
        return try await request(type, server: session.controller, path: path, token: session.accessToken,
                                 query: team.isEmpty ? [:] : ["team":team])
    }
}

extension ChatMessage {
    public var captionOrText: String {
        guard let file = attachment else { return body }
        return file.name == body || delivery?.path == body ? "" : body
    }

    public var imageURI: String? {
        guard content["msgtype"] == .string("m.image"), case let .matrix(uri) = attachment?.source else { return nil }
        return uri
    }

    // Only a complete, explicitly grouped event may replace the standard Matrix cover.
    public var imageAlbum: [(file: WorkspaceFile, caption: String)] {
        guard content["msgtype"] == .string("m.image"), let cover = attachment,
              let album = content["com.agentteams.image_album"]?.object, album["version"] == .number(1),
              case .array(let images) = album["images"], (2...20).contains(images.count) else { return [] }
        var result = [(WorkspaceFile, String)]()
        for image in images {
            guard let fields = image.object, let uri = fields["url"]?.string,
                  uri.range(of:"^mxc://[A-Za-z0-9.:-]+/[A-Za-z0-9_-]+$",options:.regularExpression) != nil,
                  let name = fields["filename"]?.string, WorkspaceFile.safeName(name),
                  !result.isEmpty || fields["url"] == content["url"] else { return [] }
            var size: Int64?
            if case .number(let n) = fields["info"]?.object?["size"] { size = Int64(exactly:n) }
            let file = result.isEmpty ? cover : WorkspaceFile(name:name, source:.matrix(uri), size:size)
            result.append((file, fields["caption"]?.string ?? ""))
        }
        return result
    }

    public var attachment: WorkspaceFile? {
        let file = content["org.agentteams.task_artifact"]?.object
        if let file, file["referenceOnly"] == .bool(true) {
            guard content["msgtype"] == .string("m.notice"), file["kind"] == .string("output"),
                  file["sensitive"] != .bool(true),
                  let task = file["taskId"]?.string, task.range(of:"^[a-zA-Z0-9][a-zA-Z0-9._-]*$",options:.regularExpression) != nil,
                  let team = file["team"]?.string, !team.isEmpty,
                  let id = file["artifactId"]?.string, let version = file["version"]?.string,
                  [id,version].allSatisfy({ $0.utf8.count == 64 && $0.allSatisfy { $0.isASCII && $0.isHexDigit } }),
                  file["sha256"] == .string(version), let name = file["name"]?.string,
                  case .number(let bytes) = file["size"], let size = Int64(exactly:bytes), size >= 0 else { return nil }
            let result = WorkspaceFile(name:name, source:.artifact(task:task,team:team,id:id,version:version), size:size)
            return result.localName == nil ? nil : result
        }
        guard let url = content["url"]?.string, url.hasPrefix("mxc://") else { return nil }
        let candidate = content["filename"]?.string ?? file?["name"]?.string ?? body
        let size: Int64?
        let info = content["info"]?.object
        if case .number(let value) = info?["size"] { size = Int64(exactly: value) } else { size = nil }
        let kind = content["msgtype"]?.string
        let video = kind == "m.video" || (kind == "m.file" && info?["mimetype"]?.string?.lowercased().hasPrefix("video/") == true)
        return WorkspaceFile(name: WorkspaceFile.safeName(candidate) ? candidate : "附件",
                             source: .matrix(url), size: size, isVideo: video)
    }
}
