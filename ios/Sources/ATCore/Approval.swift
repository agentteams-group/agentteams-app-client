import Foundation

public enum DecisionStatus: String, Sendable {
    case pending, submitted, approved, rejected, answered, expired, cancelled
}

extension ChatMessage {
    func submittedAnswer(user: String, request: String, event: String, agent: String) -> [String: JSONValue]? {
        // Dashboard references the decision card without quoting it in chat.
        let relation = content["m.relates_to"]?.object
        let reference = relation?["rel_type"] == .string("m.reference") ? relation?["event_id"]?.string : nil
        guard sender == user, (replyID ?? reference) == event, let answer = content["com.agentteams.answer"]?.object,
              answer["confirmation_id"] == .string(request),
              answer["actor"] == nil || answer["actor"] == .string(user),
              answer["agent_id"] == nil || answer["agent_id"] == .string(agent) else { return nil }
        return answer
    }
}

public struct Approval: Identifiable, Sendable, Equatable {
    package let sourceVersion: String
    public let id: String
    public let eventID: String
    public let roomID: String
    public let sender: String
    public let tool: String
    public let parameters: String
    public let severity, riskDetails: String?
    public let runtime: String
    public let requestID: String
    public let contextID: String
    public let expiresAt: Double?
    public let structuredReply: Bool
    public let taskID: String?

    public init?(message: ChatMessage, roomID: String) {
        guard let data = message.content["org.agentteams.approval"]?.object,
              data["version"] == .number(1), data["status"]?.string == "pending",
              let runtime = data["runtime"]?.string, !runtime.isEmpty,
              (runtime == "task" || data["reply_format"]?.string == "com.agentteams.answer" || ["openclaw", "qwenpaw", "hermes", "deepseek-harness", "openhuman", "codex"].contains(runtime)),
              let requestID = data["request_id"]?.string, Self.valid(requestID, colon: true),
              let tool = data["tool_name"]?.string, !tool.isEmpty else { return nil }
        let context = data["context_id"]?.string ?? ""
        if data["reply_format"]?.string == "com.agentteams.answer", !Self.valid(context, colon: true) { return nil }
        if data["reply_format"]?.string != "com.agentteams.answer", ["hermes", "deepseek-harness", "openhuman", "codex"].contains(runtime),
           !Self.valid(context, colon: runtime == "codex") { return nil }
        if runtime == "task" {
            guard data["reply_format"] == .string("task_review"), requestID.hasPrefix("task-review-v1:"),
                  let task = data["task_id"]?.string, Self.valid(task, colon: false), task != ".", task != "..",
                  Self.valid(context, colon: false) else { return nil }
            taskID = task
        } else {
            guard !requestID.hasPrefix("task-review-v1:") else { return nil }
            taskID = nil
        }
        self.id = "\(roomID)/\(message.sender)/\(runtime)/\(context)/\(requestID)"
        sourceVersion = message.latestID
        self.eventID = message.id; self.roomID = roomID; sender = message.sender
        self.tool = tool; parameters = data["parameters"]?.string ?? ""
        severity = data["severity"]?.string
        riskDetails = data["risk_details"]?.string
        self.runtime = runtime; self.requestID = requestID; contextID = context
        structuredReply = data["reply_format"]?.string == "com.agentteams.answer"
        if case .number(let expires) = data["expires_at"] { expiresAt = expires } else { expiresAt = nil }
    }

    func matches(_ message: ChatMessage) -> Bool {
        guard message.sender == sender, let data = message.content["org.agentteams.approval"]?.object else { return false }
        return data["version"] == .number(1) && data["request_id"] == .string(requestID) &&
            data["runtime"] == .string(runtime) && (data["context_id"]?.string ?? "") == contextID
    }

    public func status(in messages: [ChatMessage], user: String, submitted: Bool = false) -> DecisionStatus {
        for message in messages.reversed() where matches(message) {
            guard let data = message.content["org.agentteams.approval"]?.object,
                  let status = DecisionStatus(rawValue: data["status"]?.string ?? ""),
                  [.approved, .rejected, .expired, .cancelled].contains(status) else { continue }
            return status
        }
        if expired { return .expired }
        if taskID != nil { return submitted ? .submitted : .pending }
        let sent = submitted || messages.contains { message in
            guard let answer = message.submittedAnswer(user: user, request: requestID, event: eventID, agent: sender),
                  ["approved","rejected"].contains(answer["answer"]?.string ?? "") else { return false }
            return !structuredReply || (answer["kind"] == .string("tool_approval") &&
                answer["context_id"] == .string(contextID) && answer["agent_id"] == .string(sender))
        }
        return sent ? .submitted : .pending
    }

    private static func valid(_ value: String, colon: Bool) -> Bool {
        !value.isEmpty && value.range(of: colon ? "^[A-Za-z0-9_.:-]+$" : "^[A-Za-z0-9_.-]+$", options: .regularExpression) != nil
    }
    public var expired: Bool { expiresAt.map { $0 <= Date().timeIntervalSince1970 * 1000 } ?? false }
    public func command(approve: Bool) -> String {
        if structuredReply { return "\(approve ? "批准" : "拒绝")请求 \(requestID)" }
        switch runtime {
        case "openclaw": return "/approve \(requestID) \(approve ? "allow-once" : "deny")"
        case "qwenpaw": return "/approval \(approve ? "approve" : "deny") \(requestID)"
        case "codex": return "/\(approve ? "approve" : "reject") \(requestID) \(contextID)"
        default: return "/agentteams-approval \(approve ? "approve" : "deny") \(requestID) \(contextID)"
        }
    }
    public func answerContent(approve: Bool, actor: String) -> [String: JSONValue] {
        var answer: [String: JSONValue] = ["confirmation_id": .string(requestID), "answer": .string(approve ? "approved" : "rejected"), "actor": .string(actor), "tool_name": .string(tool)]
        if structuredReply {
            answer["kind"] = .string("tool_approval"); answer["context_id"] = .string(contextID); answer["agent_id"] = .string(sender)
        }
        return ["m.relates_to": .object(["m.in_reply_to": .object(["event_id": .string(eventID)])]),
                "com.agentteams.answer": .object(answer)]
    }
}


extension APIClient {
    public func decideTask(_ session: AccountSession, approval: Approval, allow: Bool) async throws {
        guard let task = approval.taskID else { throw APIError.invalidResponse }
        let result = try await request([String: JSONValue].self, server: session.controller,
            path: ["api", "v1", "tasks", task, "review-decision"], token: session.accessToken, method: "POST",
            body: ["submissionId": .string(approval.contextID), "requestId": .string(approval.requestID),
                   "eventId": .string(approval.eventID), "decision": .string(allow ? "approved" : "rejected")])
        guard result["status"] == .string("submitted") else { throw APIError.invalidResponse }
    }
}
