import Foundation

public struct TaskPersist: Decodable, Sendable, Equatable {
    public let mode, state, generation: String
    public let goal, checkedAt, startedAt: String?
    public struct Details: Decodable, Sendable, Equatable {
        public let done, total: Int?
    }
    public let details: Details?
    public var progress: String {
        if state == "pending" { return "等待巡检" }
        if state == "unavailable" { return "暂时不可用" }
        if let done = details?.done, let total = details?.total, total > 0, done >= 0, done <= total {
            return done == total ? "核对目标" : "步骤 \(done)/\(total)"
        }
        return state == "checking" ? "核对目标" : "跟进中"
    }
}

public enum TaskWorkbench: String, CaseIterable, Sendable {
    case development, ppt, video, music

    public static func selected(_ tags: [String]) -> [Self] {
        allCases.filter { tags.contains($0.rawValue) }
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
        case .development: return ["patch","diff","zip","tar","gz","go","py","rs","swift","kt","java","js","jsx","ts","tsx","html","css","json","yaml","yml","sh","sql"].contains(ext)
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
            if let project { return ["projects",project,"tasks",task,"artifact"] }
            return ["tasks", task, "files"]
        case .personal(let owner, let folder): return ["humans", owner, "files"] + folder + [name]
        case .matrix: return []
        }
    }
    public var query: [String: String] {
        guard case .artifact(_, let team, let id, let version) = source else { return [:] }
        var query: [String: String] = [:]
        if let team, !team.isEmpty { query["team"] = team }
        if project != nil {
            if !isResult { query["path"] = declaredPath }
            return query
        }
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

    package func setPersist(_ s: AccountSession, task: BoardTask, mode: String, goal: String) async throws -> TaskSnapshot.Detail {
        let team = task.teamID ?? ""
        let result = try await request(TaskSnapshot.self, server: s.controller,
            path: ["api","v1","tasks",task.taskID,"persist"], token: s.accessToken, method: "POST",
            query: team.isEmpty ? [:] : ["team":team], body: ["mode":.string(mode),"goal":.string(goal)])
        guard result.task.matches(task), (result.task.persist?.mode ?? "off") == mode,
              (goal.isEmpty || result.task.persist?.goal == goal) else { throw APIError.invalidResponse }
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
