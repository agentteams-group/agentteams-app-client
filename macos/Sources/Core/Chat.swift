import Foundation
import ATCore

typealias Object = [String: JSONValue]

extension Dictionary where Key == String, Value == JSONValue {
    func text(_ key: String) -> String { self[key]?.string ?? "" }
    func rows(_ key: String) -> [Object] {
        guard case .array(let values) = self[key] else { return [] }
        return values.compactMap(\.object)
    }
    var thread: String? {
        guard let r = self["m.relates_to"]?.object, r.text("rel_type") == "m.thread" else { return nil }
        return r["event_id"]?.string
    }
}

extension ChatMessage {
    var streaming: Bool {
        let live = content["org.matrix.msc4357.live"]
        let status = content["org.agentteams.status"]?.string ?? content.text("status")
        return (live != nil && live != .null) || ["in_progress","streaming"].contains(status)
            || ["org.agentteams.streaming","m.streaming","streaming"].contains { content[$0] == .bool(true) }
    }
    var blocks: [Object] { content["org.agentteams.run"]?.object?.rows("blocks") ?? [] }
    var reply: String? { content["m.relates_to"]?.object?["m.in_reply_to"]?.object?["event_id"]?.string }
}

extension ChatRoom {
    func receipt(for message: ChatMessage) -> String {
        let hidden = Set(events.values.filter { $0.type == "m.room.redaction" }
            .compactMap { $0.redacts ?? $0.content["redacts"]?.string })
        return events.values.filter {
            $0.type == "m.room.message" && $0.replacementID == message.id && $0.sender == message.sender
                && $0.content["m.new_content"]?.object != nil && !hidden.contains($0.event_id ?? "")
        }.max { $0.timestamp < $1.timestamp }?.event_id ?? message.id
    }
}

struct Execution: Equatable {
    let id: String
    let agent: String
    let group: Bool
    let capabilities: [String]
    var steer: Bool { capabilities.contains(group ? "group_steer" : "steer") }
    var stop: Bool { capabilities.contains(group ? "group_stop" : "stop") }

    static func active(_ room: ChatRoom, user: String, agents: Set<String>) -> [Execution] {
        guard room.members[user] != nil else { return [] }
        let group = room.members.count != 2
        var active: [String:Execution] = [:]
        var ended: [String:Set<String>] = [:]
        for event in room.events.values.sorted(by: { $0.timestamp < $1.timestamp }) {
            guard event.type == "m.room.message", let agent = event.sender, agent != user,
                  room.members[agent] != nil, agents.contains(agent),
                  let payload = event.content["com.agentteams.execution"]?.object,
                  let id = payload["run_id"]?.string, !id.isEmpty else { continue }
            let run = Execution(id: id, agent: agent, group: group, capabilities: payload["capabilities"]?.strings ?? [])
            if group {
                guard payload["controllers"]?.strings.contains(user) == true,
                      !payload.text("message_run_id").isEmpty, run.stop || run.steer else { continue }
            } else if !run.stop || !run.steer { continue }
            switch payload.text("status") {
            case "running": active[agent] = run
            case "stopping", "stopped", "completed", "failed", "unavailable": ended[agent,default:[]].insert(id)
            default: break
            }
        }
        return active.values.filter { ended[$0.agent]?.contains($0.id) != true }.sorted { $0.agent < $1.agent }
    }

    func control(_ action: String, transaction: String) -> Object {
        var target: Object = ["agent_id": .string(agent), "run_id": .string(id)]
        if group {
            return ["com.agentteams.group_control": .object(["action":.string(action),"version":.number(1),
                "targets":.array([.object(target)]),"transaction_id":.string(transaction)])]
        }
        target["action"] = .string(action)
        return ["com.agentteams.control":.object(target)]
    }
}

extension APIClient {
    func macLogin(matrix: ServerAddress, controller: ServerAddress, user: String, password: String) async throws -> AccountSession {
        let auth = try await request(LoginResponse.self, server: matrix, path: ["_matrix","client","v3","login"], method:"POST", body:[
            "identifier":.object(["type":.string("m.id.user"),"user":.string(user)]),
            "type":.string("m.login.password"), "password":.string(password),
            "initial_device_display_name":.string("AgentTeams Mac")
        ])
        let s = AccountSession(matrix:matrix,controller:controller,accessToken:auth.access_token,userID:auth.user_id)
        do { _ = try await me(s) }
        catch { try? await logout(s); throw error }
        return s
    }

    func controllerJSON(_ s: AccountSession, _ path: [String], query: [String:String] = [:],
                        method: String = "GET", body: Object? = nil) async throws -> Object {
        try await request(Object.self, server:s.controller, path:["api","v1"] + path,
                          token:s.accessToken,method:method,query:query,body:body)
    }

    func list(_ s: AccountSession, _ key: String) async throws -> [Object] {
        let result = try await controllerJSON(s,[key])
        guard case .array = result[key] else { throw APIError.invalidResponse }
        return result.rows(key)
    }

    func matrixJSON(_ s: AccountSession, _ path: [String], method: String = "GET", body: Object? = nil) async throws -> Object {
        try await request(Object.self, server:s.matrix, path:["_matrix","client","v3"] + path,
                          token:s.accessToken,method:method,body:body)
    }
}
