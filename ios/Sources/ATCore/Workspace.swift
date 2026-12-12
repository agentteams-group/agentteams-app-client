import Foundation

public struct TaskSnapshot: Decodable, Sendable {
    public let task: Detail
    public struct Detail: Decodable, Sendable {
        public let id: String
        public let title, team, roomId, status, spec, summary, assignedTo, originEventId, resultStatus: String?
        public let nodes: [TaskNode]?
        public let artifacts: [Artifact]?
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
    public let taskId, artifactId, version, kind: String?
    public let name: String
    public let size: Int64?
    public func file(task: String, team: String?) -> WorkspaceFile {
        WorkspaceFile(name: name, source: .artifact(task: taskId ?? task, team: team, id: artifactId, version: version), size: size)
    }
}

public struct ArtifactList: Decodable, Sendable { public let files: [Artifact]? }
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
    public let size: Int64?
    public var id: Self { self }
    public init(name: String, source: Source, size: Int64? = nil) {
        self.name = name; self.source = source; self.size = size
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
        case .artifact(let task, _, _, _): return ["tasks", task, "files"]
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

extension APIClient {
    public func data(_ session: AccountSession, file: WorkspaceFile) async throws -> Data {
        if case .matrix(let mxc) = file.source { return try await download(session, mxc: mxc) }
        return try await bytes(session, path: file.path, query: file.query)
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

    public var attachment: WorkspaceFile? {
        guard let url = content["url"]?.string, url.hasPrefix("mxc://") else { return nil }
        let file = content["org.agentteams.task_artifact"]?.object
        let candidate = content["filename"]?.string ?? file?["name"]?.string ?? body
        let size: Int64?
        if case .number(let value) = content["info"]?.object?["size"] { size = Int64(exactly: value) } else { size = nil }
        return WorkspaceFile(name: WorkspaceFile.safeName(candidate) ? candidate : "附件", source: .matrix(url), size: size)
    }
}
