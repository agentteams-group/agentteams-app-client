import Foundation
import Testing
@testable import ATUI

struct MarkdownTests {
    @Test func chatParagraphsKeepLineBreaksAndEmphasis() {
        let source = "第一行\n第二行\n\n**结论**"
        #expect(MarkdownBlock.parse(source).count == 1)
        let blocks = MarkdownBlock.parse(source,separateParagraphs:true)
        guard blocks.count == 2, case .text(let first) = blocks[0], case .text(let last) = blocks[1] else {
            Issue.record("聊天段落未按空行分开"); return
        }
        #expect(String(first.characters) == "第一行\n第二行")
        #expect(last.runs.first?.inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
    }

    @Test func headingsListsAndFencesRemainSeparate() throws {
        let blocks = MarkdownBlock.parse("## 任务结果\n\n- **结论** 通过\n- 下一项\n\n```swift\nlet x = \"## title\"\n```")
        #expect(blocks.count == 4)
        guard case .heading(let title) = blocks.first, case .code(let code) = blocks.last else {
            Issue.record("标题和代码块丢失"); return
        }
        #expect(String(title.characters) == "任务结果")
        guard case .listItem(let marker,let item) = blocks[1] else {
            Issue.record("需要将列表标记与可换行的正文分开"); return
        }
        #expect(marker == "•" && String(item.characters) == "结论 通过")
        #expect(item.runs.first?.inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
        #expect(code.contains("## title"))
        #expect(MarkdownBlock.parse("普通文本\n第二行") == [.text(AttributedString("普通文本\n第二行"))])
    }

    @Test func tablePreservesMissingCellsAndEscapedBar() throws {
        let blocks = MarkdownBlock.parse("| 项目 | 详情 |\n|---|---|\n| 执行者 | |\n| | A \\| B |")
        guard case .table(let rows) = blocks.first else { Issue.record("没有解析表格"); return }
        #expect(rows.map { $0.map { String($0.characters) } } == [["项目","详情"],["执行者",""],["","A | B"]])
    }

    @Test func jsonFormattingKeepsInvalidSource() {
        #expect(formattedJSON("bad") == "bad")
        #expect(formattedJSON(#"{"key":[1,2]}"#).contains("\n"))
        #expect(formattedJSON(#"{"path":"a/b"}"#).contains("a/b"))
    }
}
