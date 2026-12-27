import SwiftUI
import ATCore

struct ChatMemberText: View {
    let store: Workspace
    let room: ChatRoom
    let message: ChatMessage
    let text: String
    let hiddenRecipient: String?
    @Environment(\.openURL) private var openURL
    @State private var member: ChatMention?

    var body: some View {
        let explicit = (message.content["m.mentions"]?.object?["user_ids"]?.strings ?? []).filter { $0 != hiddenRecipient }
        let mentions = MessageMentions(members:room.members,explicit:explicit)
        let missing = mentions.missing(in:text)
        VStack(alignment:.leading,spacing:4) {
            if !missing.isEmpty { Text(mentions.render(AttributedString(missing.joined(separator:"、")))) }
            let lines = text.components(separatedBy:"\n")
            if !text.contains("```"),!text.contains("~~~"),
               lines.contains(where:{ MarkdownHeading($0) != nil || listParts($0) != nil }) {
                ForEach(Array(lines.enumerated()),id:\.offset) { _,line in
                    if let heading = MarkdownHeading(line) {
                        Text(inline(heading.text,mentions:mentions))
                            .font(.system(size:max(14,18 - CGFloat(heading.level)),weight:.semibold))
                            .fixedSize(horizontal:false,vertical:true)
                            .accessibilityAddTraits(.isHeader).textSelection(.enabled)
                    } else if let (marker,body) = listParts(line) {
                        HStack(alignment:.firstTextBaseline,spacing:6) {
                            Text(marker).foregroundStyle(.secondary).accessibilityHidden(true)
                            Text(inline(body,mentions:mentions)).textSelection(.enabled)
                        }.accessibilityElement(children:.combine)
                    } else {
                        Text(inline(line.isEmpty ? " " : line,mentions:mentions))
                            .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                    }
                }
            } else if store.agentIDs.contains(message.sender), !text.contains("```"), !text.contains("~~~"),
                      text.contains("\n\n") || text.contains("\r\n\r\n") {
                let paragraphs = text.split(separator: #/\R(?:[ \t]*\R)+/#)
                VStack(alignment:.leading,spacing:9) {
                    ForEach(paragraphs.indices,id:\.self) { index in
                        Text(inline(String(paragraphs[index]),mentions:mentions)).textSelection(.enabled)
                    }
                }
            } else if !text.isEmpty {
                Text(inline(text,mentions:mentions)).textSelection(.enabled)
            }
        }
        .environment(\.openURL,OpenURLAction { url in
            if let person = mentions.member(url) { member = person; return .handled }
            openURL(url)
            return .handled
        })
        .popover(item:$member) { person in
            HStack(spacing:10) {
                Avatar(store:store,name:person.name,pictures:[store.portrait(person.id,in:room)])
                VStack(alignment:.leading,spacing:4) {
                    Text(person.name).font(.headline)
                    Text(person.id).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }.padding(14)
        }
    }

    private func inline(_ value:String,mentions:MessageMentions) -> AttributedString {
        let parsed = (try? AttributedString(markdown:value,options:.init(interpretedSyntax:.inlineOnlyPreservingWhitespace)))
            ?? AttributedString(value)
        return mentions.render(parsed)
    }

    private func listParts(_ value:String) -> (String,String)? {
        let line = value.trimmingCharacters(in:.whitespaces)
        guard let split = line.firstIndex(of:" "),split != line.startIndex else { return nil }
        let marker = line[..<split]
        if ["-","*","+"].contains(marker) { return ("•",String(line[line.index(after:split)...])) }
        guard let suffix = marker.last,(suffix == "." || suffix == ")"),!marker.dropLast().isEmpty,
              marker.dropLast().allSatisfy(\.isNumber) else { return nil }
        return (String(marker),String(line[line.index(after:split)...]))
    }
}
