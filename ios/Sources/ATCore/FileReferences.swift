import Foundation

extension TeamFile {
    public static let contentKey = "com.agentteams.file_refs"

    var reference: JSONValue {
        var fields: [String:JSONValue] = ["key":.string(id), "name":.string(name),
            "workspace":.object(["kind":.string("team"),"ownerName":.string(team)])]
        if let size { fields["size"] = .number(Double(size)) }
        return .object(fields)
    }

    public static func payload(_ references: [TeamFile]) -> JSONValue {
        .object(["refs":.array(references.prefix(20).map(\.reference))])
    }

    public static func references(_ value: JSONValue?, teams: [Team]) -> [TeamFile] {
        guard case let .array(items) = value?.object?["refs"] ?? value else { return [] }
        return Array(items.lazy.compactMap { item -> TeamFile? in
            guard let fields = item.object, let scope = fields["workspace"]?.object, scope["kind"] == .string("team"),
                  let owner = scope["ownerName"]?.string, let team = teams.first(where: { $0.name == owner }),
                  valid(team.name), valid(team.title), let key = fields["key"]?.string else { return nil }
            let root = "teams/\(team.title)/shared/"
            guard key.hasPrefix(root) else { return nil }
            let path = String(key.dropFirst(root.count)).components(separatedBy:"/")
            guard let name = path.last, name.utf16.count <= 256, path.allSatisfy(valid),
                  fields["name"] == nil || fields["name"] == .string(name) else { return nil }
            var size: Int64?
            if case let .number(value) = fields["size"], value >= 0 { size = Int64(exactly:value) }
            return TeamFile(team:owner,root:root,components:path,directory:false,size:size)
        }.prefix(20))
    }

    private static let marker = "\n\n引用的工作空间文件（请读取这些指定文件，不要重新选择文件）："

    // Older Dashboard events have only the text fallback. Accept complete, canonical team references only.
    package static func references(in message: ChatMessage, teams: [Team]) -> [TeamFile] {
        if let payload = message.content[contentKey] { return references(payload,teams:teams) }
        guard let start = message.body.range(of:marker + "\n",options:.backwards) else { return [] }
        let lines = message.body[start.upperBound...].split(separator:"\n",maxSplits:20,omittingEmptySubsequences:false)
        guard lines.count <= 20 else { return [] }
        let pattern = #/- 文件名：("(?:[^"\\]|\\.)*")；团队工作空间 ("(?:[^"\\]|\\.)*")；文件键：("(?:[^"\\]|\\.)*")/#
        func decoded(_ field: Substring) -> String? { try? JSONDecoder().decode(String.self,from:Data(field.utf8)) }
        var items = [JSONValue]()
        for line in lines {
            guard let match = line.wholeMatch(of:pattern), let name = decoded(match.1),
                  let team = decoded(match.2), let key = decoded(match.3) else { return [] }
            items.append(.object(["name":.string(name),"key":.string(key),
                                  "workspace":.object(["kind":.string("team"),"ownerName":.string(team)])]))
        }
        let files = references(.array(items),teams:teams)
        guard files.count == items.count, message.body[start.lowerBound...].utf8.elementsEqual(suffix(files).utf8) else { return [] }
        return files
    }

    // The Harness also reads this plain-text fallback. Strip it only on a byte-for-byte match.
    private static func suffix(_ files: [TeamFile]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        func quote(_ value: String) -> String {
            String(decoding:(try? encoder.encode(value)) ?? Data(), as:UTF8.self)
        }
        return marker + files.map {
            "\n- 文件名：\(quote($0.name))；团队工作空间 \(quote($0.team))；文件键：\(quote($0.id))"
        }.joined()
    }

    public static func body(_ text: String, references: [TeamFile]) -> String {
        guard !references.isEmpty else { return text }
        let files = Array(references.prefix(20))
        return (text.isEmpty ? "引用 \(files.count) 个工作空间文件" : text) + suffix(files)
    }

    public static func displayBody(_ text: String, references: [TeamFile]) -> String {
        guard !references.isEmpty else { return text }
        let tail = suffix(references)
        guard text.utf8.suffix(tail.utf8.count).elementsEqual(tail.utf8) else { return text }
        let body = String(text.dropLast(tail.count))
        return body == "引用 \(references.count) 个工作空间文件" ? "" : body
    }
}
