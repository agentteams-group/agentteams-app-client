import SwiftUI
import ATCore

struct MessageMentions: EnvironmentKey {
    static let defaultValue = MessageMentions(members:[:],explicit:[])
    let members: [String:String]
    let explicit: [String]

    static let blue: Color = {
        let light = Color(red:23.0/255,green:92.0/255,blue:205.0/255)
        let dark = Color(red:121.0/255,green:181.0/255,blue:1)
        #if os(iOS)
        return Color(uiColor:UIColor { UIColor($0.userInterfaceStyle == .dark ? dark : light) })
        #else
        return Color(nsColor:NSColor(name:nil) {
            NSColor($0.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua ? dark : light)
        })
        #endif
    }()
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
