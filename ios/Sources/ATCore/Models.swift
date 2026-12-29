import Foundation
import Network

public enum JSONValue: Codable, Sendable, Equatable {
    case string(String), number(Double), bool(Bool), object([String: JSONValue]), array([JSONValue]), null

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode([String: JSONValue].self) { self = .object(v) }
        else { self = .array(try c.decode([JSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }

    public var string: String? { if case .string(let s) = self { return s }; return nil }
    public var object: [String: JSONValue]? { if case .object(let o) = self { return o }; return nil }
    public var strings: [String] { if case .array(let a) = self { return a.compactMap(\.string) }; return [] }
}

public struct ServerAddress: Codable, Hashable, Sendable {
    public let base: URL
    package var usesUnencryptedHTTP: Bool { base.scheme?.lowercased() == "http" }

    package static func scannedEntry(_ raw: String) -> (address:String, fingerprint:String?)? {
        let parts = raw.split(separator:"#",maxSplits:1,omittingEmptySubsequences:false)
        let entry = String(parts[0])
        guard entry.hasPrefix("https://"), let address = try? ServerAddress(entry),
              let host = address.base.host(percentEncoded: false),
              IPv4Address(host) != nil || IPv6Address(host) != nil else { return nil }
        let literal = host.contains(":") ? "[\(host)]" : host
        let port = address.base.port.map { ":\($0)" } ?? ""
        guard entry == "https://\(literal)\(port)" else { return nil }
        guard parts.count == 2 else { return (entry,nil) }
        let prefix = "at-ca-sha256="
        let fingerprint = parts[1].dropFirst(prefix.count)
        guard parts[1].hasPrefix(prefix), fingerprint.count == 64,
              fingerprint.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        return (entry,fingerprint.uppercased())
    }

    public init(_ raw: String) throws {
        guard let c = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(c.scheme?.lowercased()),
              let host = c.host, !host.isEmpty,
              c.user == nil, c.password == nil, c.query == nil, c.fragment == nil,
              let url = c.url else { throw APIError.invalidAddress }
        if let hostEnd = c.rangeOfHost?.upperBound, c.string?[hostEnd...].first == ":" {
            guard let port = c.port, (1...65535).contains(port) else { throw APIError.invalidAddress }
        }
        base = url
    }

    public func url(_ parts: [String], query: [String: String] = [:]) -> URL {
        var c = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        let prefix = c.percentEncodedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        c.percentEncodedPath = "/" + ([prefix].filter { !$0.isEmpty } + parts.map {
            $0.addingPercentEncoding(withAllowedCharacters: allowed)!
        }).joined(separator: "/")
        if !query.isEmpty {
            c.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            // Form-style query parsers interpret a literal plus as a space.
            c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B")
        }
        return c.url!
    }
}

public struct AccountSession: Codable, Identifiable, Sendable {
    public let id: UUID
    public let matrix: ServerAddress
    public let controller: ServerAddress
    public let accessToken: String
    public let userID: String
    public var unifiedGateway: Bool { matrix == controller }

    public init(matrix: ServerAddress, controller: ServerAddress, accessToken: String, userID: String) {
        id = UUID(); self.matrix = matrix; self.controller = controller
        self.accessToken = accessToken; self.userID = userID
    }
}

public struct LoginResponse: Decodable, Sendable {
    public let access_token: String
    public let user_id: String
}

public struct Profile: Decodable, Sendable, Equatable {
    public let name: String
    public let permissionLevel: Int
    public let accessibleTeams: [String]?
}

public struct ModelHealthReminder: Decodable, Equatable, Sendable {
    public let id, reason, at, recipient: String

    var detail: String {
        switch reason {
        case "network": return "网络连接失败，请检查网关连接。"
        case "timeout": return "请求超时，请检查模型服务和网关连接。"
        case "authentication": return "身份验证失败，请检查模型凭据。"
        case "billing_or_quota": return "请检查模型服务余额和配额。"
        case "rate_limit_or_quota": return "请检查模型服务限流和配额。"
        case "model_or_endpoint": return "请检查模型名称和服务地址。"
        case "upstream_unavailable": return "模型服务暂时不可用。"
        default: return "请检查模型配置和网关连接。"
        }
    }
}

public struct ModelHealthNotice: Identifiable, Sendable {
    public let id, title, detail: String
    public let date: Date

    public static func collect(_ managers: [Assistant], user: String) -> [Self] {
        guard !user.isEmpty else { return [] }
        var seen = Set<String>()
        var result: [Self] = []
        for manager in managers {
            for item in manager.modelHealthReminders ?? [] where item.recipient == user && !item.id.isEmpty {
                guard let date = (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(item.at))
                    ?? (try? Date.ISO8601FormatStyle().parse(item.at)), seen.insert(item.id).inserted else { continue }
                result.append(Self(id: item.id, title: manager.name + " · 模型健康检查失败", detail: item.detail, date: date))
            }
        }
        return result.sorted { $0.date > $1.date }
    }
}

public struct Assistant: Decodable, Identifiable, Sendable, Equatable {
    public var modelHealthReminders: [ModelHealthReminder]? = nil
    public var agentStatus: String? = nil
    public var runningTaskCount: Int? = nil
    public let state: String?
    public var isSleeping: Bool { state == "Sleeping" || phase == "Sleeping" }
    public var isOnline: Bool { phase == "Running" && state != "Stopped" && !isSleeping }
    public let name: String
    public let phase: String?
    public let runtime: String?
    public let matrixUserID: String?
    public let roomID: String?
    public let role: String?
    public let team: String?
    public let leaderDMRoomID: String?
    public let skills: [String]?
    public var id: String { matrixUserID ?? name }
}

public struct ManagerList: Decodable, Sendable { public let managers: [Assistant]? }
public struct WorkerList: Decodable, Sendable { public let workers: [Assistant]? }
public struct ProjectList: Decodable, Sendable { public let projects: [Project]? }
public struct Project: Decodable, Identifiable, Sendable, Equatable {
    public let project_id: String
    public let title: String
    public let status: String
    public let team_id: String?
    package let updated_at: JSONValue?
    public var id: String { "\(team_id ?? "")/\(project_id)" }
}

public enum TaskStage: String, CaseIterable, Sendable {
    case paused = "已暂停"
    case pending = "待开始", active = "进行中", review = "待验收", completed = "已完成", blocked = "受阻", cancelled = "已取消", unknown = "未知状态"
    public static func label(_ status: String) -> String {
        switch status {
        case "revision": return "需修订"
        case "failed", "error": return "失败"
        case "blocked": return "阻塞"
        case "assigned": return "已派发"
        default: return TaskStage(status:status).rawValue
        }
    }
    public init(status: String) {
        switch status {
        case "pending", "planned", "planning", "waiting": self = .pending
        case "assigned", "delegated", "acknowledged", "in_progress", "in-progress", "revision", "running", "active": self = .active
        case "submitted": self = .review
        case "paused": self = .paused
        case "completed", "success", "done": self = .completed
        case "blocked", "failed", "error": self = .blocked
        case "cancelled", "canceled": self = .cancelled
        default: self = .unknown
        }
    }
}

public struct BoardTask: Identifiable, Sendable, Equatable {
    public let id: String
    public let taskID: String
    public let projectID: String
    public let teamID: String?
    public let title: String
    public let projectTitle: String
    public let status: String
    public let assignee: String
    public let roomID: String?
    public let summary: String?
    package var projectFiles: [WorkspaceFile] = []
    public var stage: TaskStage { TaskStage(status: status) }
}

public struct Workflow: Decodable, Sendable {
    public let project_id: String
    public let title: String
    public let status: String
    public let team_id: String?
    public let source_room_id: String?
    public let reply_route: [String: JSONValue]?
    public let nodes: [Node]?
    public let tasks_detail: [Detail]?

    public struct Node: Decodable, Sendable {
        public let id: String
        public let name: String
        public let status: String
        public let assignee: String?
    }
    public struct Detail: Decodable, Sendable {
        public let task_id: String
        package let project_id, result_path: String?
        package let deliverables: [JSONValue]?
        public let status: String?
        public let assigned_to: String?
        public let room_id: String?
        public let source_room_id: String?
        public let summary: String?
    }

    public var boardTasks: [BoardTask] {
        (nodes ?? []).map { node in
            let detail = tasks_detail?.first { $0.task_id == node.id && ($0.project_id?.isEmpty != false || $0.project_id == project_id) }
            let room = TaskRecord.collaborationRoom(detail?.room_id, source:detail?.source_room_id ?? source_room_id)
            return BoardTask(id: "\(team_id ?? "")/\(project_id)/\(node.id)", taskID: node.id,
                             projectID: project_id, teamID: team_id, title: node.name, projectTitle: title,
                             status: detail?.status ?? node.status, assignee: detail?.assigned_to ?? node.assignee ?? "未分配",
                             roomID: room, summary: detail?.summary,
                             projectFiles: detail?.outputs(project:project_id,team:team_id) ?? [])
        }
    }
}

public struct AttentionResponse: Decodable, Sendable { public let items: [AttentionItem]? }
public struct AttentionItem: Decodable, Sendable {
    public let task_id: String
    public let task_title: String
    public let room_id: String?
    public let kind: String
    public let question: String
    public let event_id: String?
    public let resolved: Bool
    package let expires_at: JSONValue?
}

public struct WorkItem: Identifiable, Sendable {
    public let id: String
    public let item: AttentionItem
    public let projectTitle: String
    public init(team: Team, item: AttentionItem) {
        id = "\(team.name)/\(item.task_id)/\(item.event_id ?? item.kind)"
        self.item = item
        projectTitle = team.title
    }
    public init(project: Project, item: AttentionItem) {
        id = "\(project.id)/\(item.task_id)/\(item.event_id ?? item.kind)"
        self.item = item; projectTitle = project.title
    }
}

public struct AssistantTopic: Decodable, Identifiable, Sendable {
    public let id, roomId, title: String
    public let createdAt: Double
    public let archivedAt: Double?
    public let deleting: Bool?
    public var archived: Bool { (archivedAt ?? 0) > 0 }
}
public struct AssistantDirectory: Decodable, Sendable {
    public let mainRoomId: String
    public let topics: [AssistantTopic]
}
