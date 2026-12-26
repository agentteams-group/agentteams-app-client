import Foundation
import ImageIO
import UniformTypeIdentifiers
import ATCore

typealias Object = [String: JSONValue]

struct MacSync: Decodable {
    let sync: SyncResponse
    var receipts: [String:ReadPositions] = [:]
    var markers: [String:String] = [:]
    private struct Envelope: Decodable {
        struct Rooms: Decodable {
            struct Joined: Decodable {
                let ephemeral: EventBatch?
                let account_data: EventBatch?
            }
            let join: [String:Joined]?
        }
        let rooms: Rooms?
    }
    init(from decoder: Decoder) throws {
        sync = try SyncResponse(from:decoder)
        let extra = try Envelope(from:decoder)
        for (id,room) in extra.rooms?.join ?? [:] {
            for event in room.account_data?.events ?? [] where event.type == "m.fully_read" {
                if let marker = event.content["event_id"]?.string { markers[id] = marker }
            }
            for event in room.ephemeral?.events ?? [] where event.type == "m.receipt" {
                for (key,value) in event.content {
                    guard let readers = value.object?["m.read"]?.object else { continue }
                    for (reader,meta) in readers {
                        let scope = ReaderKey(user:reader,thread:meta.object?["thread_id"]?.string)
                        let ts: Double
                        if case .number(let value) = meta.object?["ts"] { ts = value } else { ts = 0 }
                        let position = ReadPosition(event:key,ts:ts)
                        receipts[id,default:[:]].merge([scope:position],uniquingKeysWith:ReadPosition.latest)
                    }
                }
            }
        }
    }
}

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

struct CollaborationLink {
    let key: String
    let room: String

    init?(_ link: String) {
        guard link.hasPrefix("#workbench/tasks/"),let parts = URLComponents(string:String(link.dropFirst())),
              let room = parts.queryItems?.first(where:{ $0.name == "room" })?.value,room.hasPrefix("!") else { return nil }
        let path = parts.path.components(separatedBy:"/")
        guard path.count == 4,!path[2].isEmpty,path[3] == "collaboration" else { return nil }
        self.key = path[2]
        self.room = room
    }
}

extension ChatMessage {
    var collaboration: CollaborationLink? {
        guard let match = body.firstMatch(of:#/\]\((#workbench/tasks/[^)\s]+)\)/#) else { return nil }
        return CollaborationLink(String(match.1))
    }
    var taskArtifact:Object? { content["org.agentteams.task_artifact"]?.object }
    var media: WorkFile? {
        guard taskArtifact?["sensitive"] != .bool(true) else { return nil }
        let uri = content.text("url")
        guard Portrait.media(uri) != nil else { return nil }
        let name = content["filename"]?.string ?? body
        let kind = content.text("msgtype")
        let info = content["info"]?.object
        let video = kind == "m.video" || (kind == "m.file" && info?.text("mimetype").lowercased().hasPrefix("video/") == true)
        return WorkFile(source:.media(uri),path:name.isEmpty ? "附件" : name,size:info?["size"]?.bytes ?? 0,
                        imageMessage:kind == "m.image",videoMessage:video)
    }
    var streaming: Bool {
        let live = content["org.matrix.msc4357.live"]
        let status = content["org.agentteams.status"]?.string ?? content.text("status")
        return (live != nil && live != .null) || ["in_progress","streaming"].contains(status)
            || ["org.agentteams.streaming","m.streaming","streaming"].contains { content[$0] == .bool(true) }
    }
    var blocks: [Object] {
        var items: [Object] = []
        var calls: [String:Int] = [:]
        for raw in content["org.agentteams.run"]?.object?.rows("blocks") ?? [] {
            let payload = raw["payload"]?.object ?? [:]
            var block = raw.merging(payload) { old,_ in old }
            if raw.text("type") == "card",payload.text("type") == "tool_call" || !payload.text("tool_name").isEmpty {
                block["type"] = .string("tool_call")
            }
            let key = block.text("tool_call_id")
            if block.text("type") == "tool_call", !key.isEmpty {
                if let index = calls[key] { items[index].merge(block) { _,new in new }; continue }
                calls[key] = items.count
            }
            items.append(block)
        }
        return items
    }
    var assignment: Object? {
        guard let meta = content["org.agentteams.coordination"]?.object?["channel_meta"]?.object,
              meta.text("sender_id") == sender,let control = meta["teamharness_coordination"]?.object,
              control.text("kind") == "task_assigned",!control.text("task_id").isEmpty else { return nil }
        return control
    }
    var mentionedTask: String? {
        if let file = content["org.agentteams.task_artifact"]?.object { return file["taskId"]?.string }
        if let assignment { return assignment.text("task_id") }
        if let collaboration { return collaboration.key }
        let text = body.trimmingCharacters(in:.whitespacesAndNewlines)
            .replacingOccurrences(of:#"^(?:@\S+\s+)+"#,with:"",options:.regularExpression)
        if let match = text.firstMatch(of: #/^TASK_(?:COMPLETED|ASSIGNED|REVISION_NEEDED|BLOCKED|INTERRUPTED):\s*(\S+)/#) {
            return String(match.1)
        }
        return text.firstMatch(of:#/^You are assigned task \*\*([^*]+)\*\*:/#).map { String($0.1) }
    }
    var reply: String? {
        guard let relation = content["m.relates_to"]?.object else { return nil }
        if relation.text("rel_type") == "m.thread" && relation["is_falling_back"] == .bool(true) { return nil }
        return relation["m.in_reply_to"]?.object?["event_id"]?.string
    }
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
    var media: Bool { capabilities.contains(group ? "group_steer_media" : "steer_media") }

    var messageRunID = ""
    func matches(_ other:Execution) -> Bool {
        id == other.id && agent == other.agent && group == other.group && messageRunID == other.messageRunID
    }

    // A run can share an ID with a different Agent or message. Apply the same
    // scope checks to stop acknowledgements, queue release and visible controls.
    private static func updates(_ room:ChatRoom,user:String,agents:Set<String>) -> [(run:Execution,status:String)] {
        guard room.members[user] != nil else { return [] }
        let hidden = Set(room.events.values.filter { $0.type == "m.room.redaction" }
            .compactMap { $0.redacts ?? $0.content["redacts"]?.string })
        return room.events.values.filter { $0.content["com.agentteams.execution"] != nil }
            .sorted(by:MatrixEvent.earlier).compactMap { event in
                guard event.type == "m.room.message",event.replacementID == nil,!hidden.contains(event.event_id ?? ""),
                      let agent = event.sender,agent != user,room.members[agent] != nil,agents.contains(agent),
                      let payload = event.content["com.agentteams.execution"]?.object,
                      let id = payload["run_id"]?.string,!id.isEmpty else { return nil }
                // Two-member task rooms can still advertise the group protocol.
                let capabilities = payload["capabilities"]?.strings ?? []
                let group = room.members.count != 2 || !capabilities.contains("stop") || !capabilities.contains("steer")
                let run = Execution(id:id,agent:agent,group:group,capabilities:capabilities,
                                    messageRunID:group ? payload.text("message_run_id") : "")
                if let wake = room.events[id],wake.sender == agent,wake.content.isDigest(agent) { return nil }
                if group {
                    guard payload["controllers"]?.strings.contains(user) == true,
                          !run.messageRunID.isEmpty,run.stop || run.steer else { return nil }
                }
                return (run,payload.text("status"))
            }
    }

    func confirmation(in room:ChatRoom,user:String) -> String? {
        Self.updates(room,user:user,agents:[agent]).first {
            matches($0.run) && ["stopped","completed","failed","unavailable"].contains($0.status)
        }?.status
    }

    // A second queued DM needs a new run, not another copy of the same receipt.
    func nextDirectRun(in room:ChatRoom,user:String) -> Execution? {
        guard !group, room.members.count == 2 else { return nil }
        let events = Self.updates(room,user:user,agents:[agent])
        guard let end = events.firstIndex(where:{
            matches($0.run) && ["completed","stopped","failed"].contains($0.status)
        }) else { return nil }
        var seen = Set(events[...end].map { $0.run.id })
        var next:Execution?
        for (run,status) in events.dropFirst(end + 1) where !run.group && status == "running" {
            if seen.insert(run.id).inserted { next = run }
        }
        return next
    }

    static func active(_ room: ChatRoom, user: String, agents: Set<String>) -> [Execution] {
        var direct:Execution?
        var active: [String:Execution] = [:]
        var ended: [Execution] = []
        var stopping: [Execution] = []
        for (run,status) in updates(room,user:user,agents:agents) {
            switch status {
            case "running":
                if run.group { active[run.agent] = run }
                else { direct = run }
            case "stopping": stopping.append(run)
            case "stopped", "completed", "failed", "unavailable": ended.append(run)
            default: break
            }
        }
        if let direct,!ended.contains(where:direct.matches) {
            return stopping.contains(where:direct.matches) ? [] : [direct]
        }
        return active.values.filter { run in
            !ended.contains(where:run.matches) && !stopping.contains(where:run.matches)
        }.sorted { $0.agent < $1.agent }
    }

    func route(_ transaction: String) -> [String] {
        group ? ["com.agentteams.group_control","agentteams_group_" + transaction.lowercased().replacingOccurrences(of:"-",with:"")]
            : ["m.room.message",transaction]
    }
    func control(_ action: String) -> Object {
        var target: Object = ["agent_id": .string(agent), "run_id": .string(id)]
        if group {
            return ["action":.string(action),"version":.number(1),"targets":.array([.object(target)])]
        }
        target["action"] = .string(action)
        return ["com.agentteams.control":.object(target)]
    }
}

extension Dictionary where Key == String, Value == JSONValue {
    func isDigest(_ sender: String) -> Bool {
        guard text("msgtype") == "m.notice",
              let meta = self["org.agentteams.coordination"]?.object?["channel_meta"]?.object else { return false }
        return meta.text("sender_id") == sender && meta.text("agent_matrix_user_id") == sender
            && meta["teamharness_coordination"]?.object?.text("kind") == "assistant_digest"
    }
}

struct Attachment {
    let name: String
    let bytes: Data
    var uri: String?
    var type: String { UTType(filenameExtension:(name as NSString).pathExtension)?.preferredMIMEType ?? "application/octet-stream" }
    var detail: String {
        let ext = (name as NSString).pathExtension
        return (ext.isEmpty ? type : ext.uppercased()) + " · " + ByteCountFormatter.string(fromByteCount:Int64(bytes.count),countStyle:.file)
    }
    static func image(_ bytes:Data) throws -> Attachment {
        guard let source = CGImageSourceCreateWithData(bytes as CFData,nil),CGImageSourceGetCount(source) > 0,
              let identifier = CGImageSourceGetType(source),let type = UTType(identifier as String),
              type.conforms(to:.image),let ext = type.preferredFilenameExtension else { throw APIError.invalidResponse }
        return Attachment(name:"图片." + ext,bytes:bytes)
    }
    static func pasted(_ provider:NSItemProvider) async throws -> Attachment {
        guard let type = provider.registeredTypeIdentifiers.first(where:{ UTType($0)?.conforms(to:.image) == true })
        else { throw APIError.invalidResponse }
        let data:Data = try await withCheckedThrowingContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier:type) { bytes,error in
                if let bytes { continuation.resume(returning:bytes) }
                else { continuation.resume(throwing:error ?? APIError.invalidResponse) }
            }
        }
        return try image(data)
    }
    func content(uri: String,caption: String) -> Object {
        ["msgtype":.string(type.hasPrefix("image/") ? "m.image" : "m.file"),
         "filename":.string(name),"body":.string(caption.isEmpty ? name : caption),"url":.string(uri),
         "info":.object(["mimetype":.string(type),"size":.number(Double(bytes.count))])]
    }
    func upload(_ s: AccountSession,transport:URLSession,progress:Progress) async throws -> String {
        let url = s.matrix.url(["_matrix","media","v3","upload"],query:["filename":name])
        let response = try await Dashboard.fetch(url,token:s.accessToken,method:"POST",body:bytes,type:type,
                                                 progress:progress,transport:transport).0
        let uri = try JSONDecoder().decode(Object.self,from:response).text("content_uri")
        guard Portrait.media(uri) != nil else { throw APIError.invalidResponse }
        return uri
    }
}

extension APIClient {
    // Forward pagination preserves intermediate edits that the server may compact in history.
    func backfill(_ s:AccountSession,room:String,from:String,to:String) async throws -> MessagePage {
        try await request(MessagePage.self,server:s.matrix,path:["_matrix","client","v3","rooms",room,"messages"],
                          token:s.accessToken,query:["dir":"f","from":from,"to":to,"limit":"50"])
    }

    func search(_ s: AccountSession,room: String,term: String) async throws -> [MatrixEvent] {
        let query: Object = ["search_term":.string(term),"order_by":.string("recent"),
                             "keys":.array([.string("content.body")]),
                             "filter":.object(["rooms":.array([.string(room)]),"limit":.number(50)])]
        let result = try await matrixJSON(s,["search"],method:"POST",body:[
            "search_categories":.object(["room_events":.object(query)])
        ])
        guard let matches = result["search_categories"]?.object?["room_events"]?.object else { throw APIError.invalidResponse }
        return try matches.rows("results").compactMap { match in
            guard let event = match["result"]?.object,event.text("room_id") == room,
                  event.text("type") == "m.room.message",!event.text("event_id").isEmpty else { return nil }
            return try JSONDecoder().decode(MatrixEvent.self,from:JSONEncoder().encode(event))
        }
    }

    func context(_ s: AccountSession,room: String,event: String) async throws -> [MatrixEvent] {
        struct Page: Decodable {
            let event: MatrixEvent
            let events_before: [MatrixEvent]?
            let events_after: [MatrixEvent]?
        }
        let page = try await request(Page.self,server:s.matrix,path:["_matrix","client","v3","rooms",room,"context",event],
                                     token:s.accessToken,query:["limit":"20"])
        guard page.event.event_id == event else { throw APIError.invalidResponse }
        return ([page.event] + (page.events_before ?? []) + (page.events_after ?? []))
            .filter { $0.isTimelineEvent }
    }
    func macSync(_ s: AccountSession,since: String?) async throws -> MacSync {
        var query = ["timeout":since == nil ? "0" : "30000",
                     "filter":#"{"room":{"timeline":{"limit":50},"state":{"lazy_load_members":true},"ephemeral":{"types":["m.receipt","m.typing"]}},"presence":{"types":[]}}"#]
        query["since"] = since
        return try await request(MacSync.self,server:s.matrix,path:["_matrix","client","v3","sync"],token:s.accessToken,query:query)
    }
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
