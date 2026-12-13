import SwiftUI
import ATCore

struct MessageMentions: EnvironmentKey {
    static let defaultValue = MessageMentions(members:[:],explicit:[])
    let members: [String:String]
    let explicit: [String]

    static let blue = Color.paired(0x175CCD,0x79B5FF)
    private static let pattern = try! NSRegularExpression(pattern:
        #"(?<![\p{L}\p{N}._/])@[\w.=+/\-]*[\w=+/\-](?::(?:\[[0-9A-Fa-f:]+\]|[a-zA-Z0-9.-]*[a-zA-Z0-9])(?::[0-9]+)?)?(?![\w:=+/\-]|\.\w)"#)

    private func resolve(_ token:String) -> ChatMention? {
        let id: String
        if token.contains(":") {
            guard members[token] != nil || explicit.contains(token) else { return nil }
            id = token
        } else {
            let name = String(token.dropFirst())
            func matchesToken(_ key:String) -> Bool { key.hasPrefix(token + ":") || members[key] == name }
            let selected = Set(explicit.filter(matchesToken))
            let matches = selected.isEmpty ? Set(members.keys.filter(matchesToken)) : selected
            guard matches.count == 1, let match = matches.first else { return nil }
            id = match
        }
        let name = members[id] ?? ""
        let local = String(id.dropFirst().prefix { $0 != ":" })
        return ChatMention(id:id,name:name.isEmpty || name == id ? local : name,token:token)
    }

    func member(_ url:URL) -> ChatMention? {
        guard url.scheme == "agentteams-mention",
              let id = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.first?.value else { return nil }
        return resolve(id)
    }

    func missing(in body:String) -> [String] {
        guard !explicit.isEmpty else { return [] }
        var seen = Set(Self.pattern.matches(in:body,range:NSRange(body.startIndex...,in:body)).compactMap { match in
            Range(match.range,in:body).flatMap { resolve(String(body[$0]))?.id }
        })
        return explicit.filter { seen.insert($0).inserted }
    }

    func render(_ text:AttributedString) -> AttributedString {
        guard !members.isEmpty || !explicit.isEmpty, text.characters.contains("@") else { return text }
        let raw = String(text.characters)
        var result = text
        for match in Self.pattern.matches(in:raw,range:NSRange(raw.startIndex...,in:raw)).reversed() {
            guard let range = Range(match.range,in:result),
                  result[range].runs.allSatisfy({ $0.link == nil && $0.inlinePresentationIntent?.contains(.code) != true }),
                  let attributes = result[range].runs.first?.attributes,
                  let person = resolve(String(result[range].characters)) else { continue }
            var label = AttributedString("@" + person.name.drop(while:{ $0 == "@" }),attributes:attributes)
            label.foregroundColor = Self.blue
            label.backgroundColor = Color.blue.opacity(0.09)
            label.link = URL(string:"agentteams-mention://member")?.appending(queryItems:[.init(name:"id",value:person.id)])
            result.replaceSubrange(range,with:label)
        }
        return result
    }
}

extension EnvironmentValues {
    var messageMentions: MessageMentions {
        get { self[MessageMentions.self] }
        set { self[MessageMentions.self] = newValue }
    }
}

struct ChatMention: Identifiable, Equatable {
    let id, name, token: String

    static func contains(_ token: String, in text: String) -> Bool {
        let pattern = #"(?<!\S)"# + NSRegularExpression.escapedPattern(for:token) + #"(?![\w.:=+/\-])"#
        return text.range(of:pattern,options:.regularExpression) != nil
    }
}

extension ChatRoom {
    func mentionToken(_ id: String) -> String {
        let local = String(id.prefix { $0 != ":" })
        return members.keys.contains { $0 != id && $0.hasPrefix(local + ":") } ? id : local
    }

    func mentionCandidates(excluding user: String, query: String) -> [ChatMention] {
        let ids = members.keys.filter {
            $0 != user && $0.range(of:#"^@[^:\s]+:[^\s]+$"#,options:.regularExpression) != nil
        }
        let counts = Dictionary(grouping:members.keys) { $0.prefix { $0 != ":" } }
        return ids.sorted().compactMap { id in
            let local = id.prefix { $0 != ":" }
            let display = members[id] ?? ""
            let name = display.isEmpty || display == id ? String(local.dropFirst()) : display
            guard query.isEmpty || id.localizedCaseInsensitiveContains(query) || name.localizedCaseInsensitiveContains(query)
            else { return nil }
            return ChatMention(id:id,name:name,token:counts[local]?.count == 1 ? String(local) : id)
        }
    }

    func quote(_ event: String, teams: [Team] = []) -> String {
        if let excerpt = excerpt(event,teams:teams) { return excerpt }
        return wasRedacted(event) ? "原消息已撤回" : "原消息尚未加载"
    }
}

extension Draft {
    mutating func beginEditing(_ message: ChatMessage, in room: ChatRoom, user: String) {
        guard canBeginEditing else { return }
        if !text.isEmpty || mention != nil || reply != nil {
            beforeEdit = (text,inlineMentions,mention,reply)
        }
        let missing = message.missingMentions(in:room).filter { room.members[$0] != nil && $0 != user }
        text = (missing + [message.body]).joined(separator:" ")
        edit = message.id
        reply = nil
        mention = nil
        let ids = Set(message.mentionedUsers)
        inlineMentions = room.mentionCandidates(excluding:user,query:"").compactMap { member in
            guard ids.contains(member.id) else { return nil }
            if ChatMention.contains(member.token,in:text) { return member }
            let full = ChatMention(id:member.id,name:member.name,token:member.id)
            return ChatMention.contains(full.token,in:text) ? full : nil
        }
    }

    func mentionQuery(at cursor: Int? = nil) -> String? {
        let head = text.prefix(cursor ?? text.count)
        guard let at = head.lastIndex(of:"@"), at == head.startIndex || head[head.index(before:at)].isWhitespace,
              !head[at...].contains(where:\.isWhitespace) else { return nil }
        return String(head[head.index(after:at)...])
    }

    @discardableResult
    mutating func insertMention(_ member: ChatMention, at cursor: Int? = nil) -> Int {
        var head = text.prefix(cursor ?? text.count)
        let tail = text[head.endIndex...]
        if mentionQuery(at:cursor) != nil, let at = head.lastIndex(of:"@") { head = head[..<at] }
        var prefix = String(head)
        if let last = head.last, !last.isWhitespace { prefix += " " }
        prefix += member.token + " "
        text = prefix + tail
        if !inlineMentions.contains(where:{ $0.id == member.id }) { inlineMentions.append(member) }
        return prefix.count
    }

    var targets: [String] {
        var ids = inlineMentions.map(\.id)
        if let mention, !ids.contains(mention) { ids.append(mention) }
        return ids
    }

    func addressed(_ body: String, in room: ChatRoom, user: String, leader: String?) -> (text:String,ids:[String]) {
        var ids = inlineMentions.map(\.id)
        var text = body
        let explicit = mention ?? (ids.isEmpty && reply == nil ? leader : nil)
        let recipient = reply.flatMap { id in room.messages.first { $0.id == id }?.sender }
        for id in [explicit,recipient].compactMap({ $0 }) where id != user && !ids.contains(id) {
            guard room.members[id] != nil || id == explicit else { continue }
            text = room.mentionToken(id) + " " + text
            ids.append(id)
        }
        return (text,ids)
    }
}

extension ChatMessage {
    var mentionedUsers: [String] { content["m.mentions"]?.object?["user_ids"]?.strings ?? [] }

    func missingMentions(in room: ChatRoom) -> [String] {
        var seen = Set<String>()
        return mentionedUsers.filter { id in
            seen.insert(id).inserted && !ChatMention.contains(room.mentionToken(id),in:body) && !ChatMention.contains(id,in:body)
        }
    }
}

extension Draft {
    func address(_ body: inout String, extra: inout [String:JSONValue], room: ChatRoom, user: String, leader: String?) {
        func mentions(_ ids: [String]) -> JSONValue {
            .object(["user_ids":.array(ids.map(JSONValue.string))])
        }
        if let edit {
            extra = ChatMessage.editContent(event:edit,text:body)
            let previous = room.messages.first { $0.id == edit }?.mentionedUsers ?? []
            var replacement = extra["m.new_content"]?.object ?? [:]
            if !targets.isEmpty || !previous.isEmpty {
                replacement["m.mentions"] = mentions(targets)
                extra["m.new_content"] = .object(replacement)
                extra["m.mentions"] = mentions(targets.filter { !previous.contains($0) })
            }
            body = "* " + body
        } else {
            let addressed = addressed(body,in:room,user:user,leader:leader)
            body = addressed.text
            if !addressed.ids.isEmpty { extra["m.mentions"] = mentions(addressed.ids) }
        }
    }
}

struct MentionChoices: View {
    let store: AppStore
    let room: ChatRoom
    let user: String
    let query: String
    let choose: (ChatMention?) -> Void
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let matches = room.mentionCandidates(excluding:user,query:query)
        HStack(spacing:4) {
            if matches.isEmpty {
                Text("没有匹配的成员").font(.meta).foregroundStyle(Color.muted)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing:0) {
                        ForEach(matches) { member in
                            Button { choose(member) } label: {
                                HStack(alignment:.top,spacing:8) {
                                    Avatar(store:store,roomID:room.id,userID:member.id,side:28)
                                    VStack(alignment:.leading,spacing:2) {
                                        Text("@" + member.name).font(.copy.weight(.medium)).foregroundStyle(MessageMentions.blue).lineLimit(1)
                                        if member.token != "@" + member.name {
                                            Text(member.token).font(.meta).foregroundStyle(Color.muted)
                                                .lineLimit(size.isAccessibilitySize ? nil : 2).truncationMode(.middle)
                                        }
                                    }
                                    Spacer(minLength:0)
                                }.dynamicTypeSize(...DynamicTypeSize.accessibility1)
                                    .frame(minHeight:44).contentShape(Rectangle())
                            }.buttonStyle(.plain).multilineTextAlignment(.leading)
                                .accessibilityLabel(member.name + "，" + member.id)
                                .accessibilityIdentifier("mention." + member.id)
                        }
                    }
                }.frame(height:min(154,CGFloat(matches.count) * (size.isAccessibilitySize ? 112 : 52)))
                    .id(query)
            }
            Button { choose(nil) } label: {
                Image(systemName:"xmark").frame(width:44,height:44).contentShape(Rectangle())
            }.accessibilityLabel("关闭成员选择")
        }.padding(.leading,8)
    }
}
