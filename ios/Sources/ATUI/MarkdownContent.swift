import SwiftUI

enum MarkdownBlock: Equatable {
    case text(AttributedString), heading(AttributedString), listItem(String,AttributedString), code(String), table([[AttributedString]])

    static func parse(_ source: String, separateParagraphs: Bool = false) -> [Self] {
        func inline() -> [Self] {
            let paragraphs = separateParagraphs ? source.split(separator: #/\R(?:[ \t]*\R)+/#) : [source[...]]
            return paragraphs.map { paragraph in
                let value = try? AttributedString(markdown:String(paragraph),options:.init(interpretedSyntax:.inlineOnlyPreservingWhitespace))
                return .text(value ?? AttributedString(String(paragraph)))
            }
        }
        guard source.contains("\n") || source.hasPrefix("#") || source.hasPrefix("- "),
              let value = try? AttributedString(markdown:source) else { return inline() }
        var blocks = [Self]()
        var table = [[AttributedString]]()
        var tableID: Int?
        var formatted = false
        for (intent,range) in value.runs[\.presentationIntent] {
            let parts = intent?.components ?? []
            let text = AttributedString(value[range])
            if case .tableCell(let column) = parts.first?.kind,
               let container = parts.first(where:{ if case .table = $0.kind { return true }; return false }),
               case .table(let columns) = container.kind, columns.indices.contains(column) {
                formatted = true
                if tableID != container.identity {
                    if !table.isEmpty { blocks.append(.table(table)) }
                    tableID = container.identity
                    table = []
                }
                let row: Int
                if case .tableRow(let index) = parts.dropFirst().first?.kind { row = index }
                else { row = 0 }
                while table.count <= row { table.append(Array(repeating:AttributedString(),count:columns.count)) }
                table[row][column] = text
                continue
            }
            if !table.isEmpty { blocks.append(.table(table)); table = [] }
            switch parts.first?.kind {
            case .header: blocks.append(.heading(text)); formatted = true
            case .codeBlock: blocks.append(.code(String(text.characters))); formatted = true
            default:
                var marker: String?
                for item in parts {
                    if case .listItem(let number) = item.kind {
                        let ordered = parts.contains { $0.kind == .orderedList }
                        marker = ordered ? "\(number)." : "•"
                        formatted = true
                        break
                    }
                }
                if let marker { blocks.append(.listItem(marker,text)) }
                else { blocks.append(.text(text)) }
            }
        }
        if !table.isEmpty { blocks.append(.table(table)) }
        return formatted ? blocks : inline()
    }
}

struct MarkdownContent: View {
    let source: String
    var blockSpacing: CGFloat = 5
    var separateParagraphs = false
    @Environment(\.messageMentions) private var mentions
    @ScaledMetric(relativeTo:.caption) private var cellWidth = 152.0

    private func rendered(_ text: AttributedString) -> Text {
        var visible = text
        for (intent,range) in text.runs[\.inlinePresentationIntent] where intent?.contains(.code) == true {
            visible[range].backgroundColor = Color.canvas
        }
        // A simulator without Apple Color Emoji otherwise paints an empty box.
        visible = mentions.render(visible)
        let hasCheck = text.characters.contains("✅")
        let hasURL = text.range(of:"https://") != nil || text.range(of:"http://") != nil
        guard hasCheck || hasURL else { return Text(visible) }
        while let range = visible.range(of:"✅") {
            var mark = AttributedString("✓")
            mark.foregroundColor = Color.running
            visible.replaceSubrange(range,with:mark)
        }
        let spoken = String(mentions.render(text).characters)
            .replacingOccurrences(of:"https://",with:" HTTPS ")
            .replacingOccurrences(of:"http://",with:" HTTP ")
        return Text(visible).accessibilityLabel(Text(verbatim:spoken))
    }

    var body: some View {
        let blocks = MarkdownBlock.parse(source,separateParagraphs:separateParagraphs)
        VStack(alignment:.leading,spacing:blockSpacing) {
            ForEach(blocks.indices,id:\.self) { index in
                switch blocks[index] {
                case .text(let content): rendered(content)
                case .listItem(let marker,let content):
                    HStack(alignment:.firstTextBaseline,spacing:5) {
                        Text(verbatim:marker).fixedSize().accessibilityHidden(marker == "•")
                        rendered(content).fixedSize(horizontal:false,vertical:true)
                            .frame(maxWidth:.infinity,alignment:.leading)
                    }
                    .accessibilityElement(children:.combine)
                case .heading(let title):
                    rendered(title).font(.headline).padding(.top,index == 0 ? 0 : 4)
                        .accessibilityAddTraits(.isHeader)
                case .code(let code):
                    ScrollView(.horizontal) {
                        Text(verbatim:code).font(.subheadline.monospaced()).textSelection(.enabled)
                            .fixedSize(horizontal:true,vertical:false).padding(7)
                    }.background(Color.line.opacity(0.6),in:RoundedRectangle(cornerRadius:6))
                case .table(let rows):
                    let numbered = rows.first?.count == 2 && rows.count > 1 && rows.dropFirst().allSatisfy {
                        $0.count == 2 && Int(String($0[0].characters)) != nil
                    }
                    ScrollView(.horizontal) {
                        VStack(alignment:.leading,spacing:1) {
                            ForEach(rows.indices,id:\.self) { i in
                                HStack(alignment:.top,spacing:1) {
                                    ForEach(rows[i].indices,id:\.self) { j in
                                        rendered(rows[i][j]).fontWeight(i == 0 ? .medium : .regular)
                                            .lineLimit(nil).fixedSize(horizontal:false,vertical:true)
                                            .containerRelativeFrame(.horizontal,alignment:.leading) { width, _ in
                                                if !numbered { return j == 0 ? cellWidth * 0.6 : cellWidth }
                                                let numberWidth = cellWidth * 0.32
                                                return j == 0 ? numberWidth : max(cellWidth, width - numberWidth - 27)
                                            }
                                            .padding(6)
                                    }
                                }.background(i == 0 ? Color.line : Color.surface)
                            }
                        }.fixedSize().padding(1).background(Color.line).clipShape(RoundedRectangle(cornerRadius:6))
                    }
                }
            }
        }
    }
}

func formattedJSON(_ source: String) -> String {
    guard let value = try? JSONSerialization.jsonObject(with:Data(source.utf8)),
          let bytes = try? JSONSerialization.data(withJSONObject:value,options:[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes])
    else { return source }
    return String(decoding:bytes,as:UTF8.self)
}
