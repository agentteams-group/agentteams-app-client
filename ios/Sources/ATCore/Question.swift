import Foundation

public struct HumanQuestion: Identifiable, Sendable, Equatable {
    public struct Option: Identifiable, Sendable, Equatable {
        public let id: String
        public let label: String
        package let detail: String?
        package let recommended: Bool
    }
    public let id: String
    public let text: String
    public let options: [Option]
    public let multiSelect: Bool
}

public struct QuestionRequest: Identifiable, Sendable, Equatable {
    package let sourceVersion: String
    package let blockIndex: Int
    package let responseDeadline: Double
    package let initialChoices: [String:Set<String>]
    public let requestID: String
    public let roomID: String
    public let eventID: String
    public let sender: String
    public let questions: [HumanQuestion]
    public let requestedOf: String?
    public let expiresAt: Double?
    public var id: String { "\(roomID)/\(sender)/\(requestID)" }
    public var expired: Bool { expiresAt.map { $0 <= Date().timeIntervalSince1970 * 1000 } ?? false }

    public static func parse(_ message: ChatMessage, roomID: String) -> [QuestionRequest] {
        message.blocks.enumerated().compactMap { offset, block in
            guard block["type"]?.string == "confirmation",
                  block["status"] == nil || block["status"] == .string("pending"),
                  let request = block["confirmation_id"]?.string, !request.isEmpty else { return nil }
            let source: [JSONValue]
            if case .array(let items) = block["questions"] { source = items } else { source = [.object(block)] }
            let questions: [HumanQuestion] = source.enumerated().compactMap { index, item in
                guard let q = item.object, let text = q["question"]?.string, !text.isEmpty else { return nil }
                var options: [HumanQuestion.Option] = []
                if case .array(let entries) = q["options"] {
                    options = entries.compactMap { entry in
                        guard let value = entry.object, let id = value["id"]?.string, !id.isEmpty,
                              let label = value["label"]?.string, !label.isEmpty else { return nil }
                        return HumanQuestion.Option(id:id, label:label, detail:value["description"]?.string,
                                                    recommended:value["recommended"] == .bool(true))
                    }
                }
                guard Set(options.map(\.id)).count == options.count else { return nil }
                return HumanQuestion(id: q["id"]?.string ?? String(index), text: text, options: options, multiSelect: q["multi_select"] == .bool(true))
            }
            guard questions.count == source.count, !questions.isEmpty,
                  Set(questions.map(\.id)).count == questions.count else { return nil }
            var expires: Double?
            if case .number(let value) = block["expires_at"], value > 0 { expires = value }
            var initial = [String:Set<String>]()
            if block["tool_name"] != .string("select_team_admin") {
                for question in questions {
                    if let option = question.options.first(where:\.recommended) { initial[question.id] = [option.id] }
                }
            }
            // Dashboard uses a 30-minute response window when the runtime supplies no valid deadline.
            let deadline = expires ?? message.timestamp + 1_800_000
            return QuestionRequest(sourceVersion:message.latestID, blockIndex:offset,
                                   responseDeadline:deadline, initialChoices:initial, requestID: request, roomID: roomID, eventID: message.id, sender: message.sender, questions: questions,
                                   requestedOf: block["requested_of"]?.string, expiresAt: expires)
        }
    }

    public func canAnswer(user: String, admin: Bool) -> Bool {
        guard !user.isEmpty, user != sender else { return false }
        return requestedOf?.isEmpty != false || requestedOf == user || admin
    }

    private func receipt(in messages: [ChatMessage]) -> DecisionStatus? {
        for message in messages.reversed() where message.sender == sender {
            for block in message.blocks where block["type"] == .string("confirmation") &&
                block["confirmation_id"] == .string(requestID) {
                if let state = DecisionStatus(rawValue: block["status"]?.string ?? ""),
                   [.answered, .cancelled, .expired].contains(state) { return state }
            }
        }
        return nil
    }

    public func resolved(in messages: [ChatMessage]) -> Bool { receipt(in: messages) != nil }

    public func status(in messages: [ChatMessage], user: String, submitted: Bool = false) -> DecisionStatus {
        if let result = receipt(in: messages) { return result }
        if expired { return .expired }
        let sent = submitted || messages.contains { message in
            guard let answer = message.submittedAnswer(user: user, request: requestID, event: eventID, agent: sender) else { return false }
            return answer["kind"] == .string("ask_user") || (answer["kind"] == nil && answer["answer"]?.string != nil)
        }
        return sent ? .submitted : .pending
    }

    public func response(selected: [String: Set<String>], custom: [String: String], actor: String) -> (String, [String: JSONValue])? {
        guard !expired else { return nil }
        var responses: [JSONValue] = []
        var lines: [String] = []
        for q in questions {
            let choices = selected[q.id] ?? []
            let text = (custom[q.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard (q.multiSelect || choices.count <= 1), choices.isSubset(of: Set(q.options.map(\.id))),
                  !choices.isEmpty || !text.isEmpty else { return nil }
            let ordered = q.options.filter { choices.contains($0.id) }
            responses.append(.object(["id": .string(q.id), "selected": .array(ordered.map { .string($0.id) }), "custom": .string(text)]))
            lines.append((ordered.map(\.label) + (text.isEmpty ? [] : [text])).joined(separator: "；"))
        }
        let body = "【干预答复】\n" + lines.joined(separator: "\n")
        return (body, ["com.agentteams.answer": .object(["kind": .string("ask_user"), "confirmation_id": .string(requestID),
            "agent_id": .string(sender), "actor": .string(actor), "answer": .string(body), "responses": .array(responses)]),
            "m.relates_to": .object(["m.in_reply_to": .object(["event_id": .string(eventID)])])])
    }
}
