import SwiftUI
import ATCore

struct ToolStep: View {
    let block: Object
    var tool: String { block["tool_name"]?.string ?? block["name"]?.string ?? "工具" }
    var label: (String,String) {
        if block.text("type") == "thinking" { return ("思考摘要","text.alignleft") }
        if block.text("type") == "error" { return ("执行异常","exclamationmark.triangle") }
        let name = tool.lowercased()
        for (word,title,icon) in [("read","读取文件","doc"),("write","写入文件","pencil"),
                                  ("edit","编辑文件","pencil"),("search","搜索","magnifyingglass"),
                                  ("exec","执行命令","terminal"),("shell","执行命令","terminal"),
                                  ("spawn","分派任务","person.2"),("mcp","外部工具","puzzlepiece")] {
            if name.contains(word) { return (title,icon) }
        }
        return (tool,"wrench")
    }
    var status: String {
        if ["thinking","error"].contains(block.text("type")) { return "" }
        return ["running":"进行中","pending":"等待中","succeeded":"成功","completed":"完成","failed":"失败",
                "cancelled":"已取消","waiting_approval":"等待审批"][block.text("status")] ?? "结果未确认"
    }
    var body: some View {
        DisclosureGroup {
            if !tool.isEmpty && tool != "工具" { Text(tool).font(.caption).textSelection(.enabled) }
            ForEach(["content","message","text","arguments","input","result","output","error"],id:\.self) { key in
                if let value = block[key],value != .null {
                    HStack {
                        Text(["arguments":"参数","result":"结果","error":"错误"][key] ?? key).foregroundStyle(.secondary)
                        Spacer()
                        Button("复制") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(value.formatted,forType:.string) }
                    }.font(.caption)
                    ScrollView {
                        Text(verbatim:value.formatted).font(.system(size:12,design:.monospaced))
                            .textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                    }.frame(maxHeight:190)
                }
            }
        } label: {
            HStack {
                Label(label.0,systemImage:label.1).lineLimit(1)
                Spacer()
                if case .number(let start) = block["started_at"],case .number(let end) = block["finished_at"],end >= start {
                    Text(String(format:"%.1f 秒",(end-start)/1000)).foregroundStyle(.secondary)
                }
                Text(status).foregroundStyle(status == "失败" ? Color.red : .secondary)
            }
        }.font(.system(size:13)).padding(.vertical,3)
    }
}
