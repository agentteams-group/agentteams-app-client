import Foundation
import ATCore

struct ApprovalSummary {
    let title:String
    let source:String
    let severity:String?
    let risk:String
    let parameters:String
    let fields:[(label:String,value:String)]

    init(tool:String,data:Object) {
        let level = data.text("severity").trimmingCharacters(in:.whitespacesAndNewlines).uppercased()
        severity = ["HIGH":"高风险","CRITICAL":"严重风险","MEDIUM":"中风险","WARN":"中风险",
                    "WARNING":"中风险","LOW":"低风险","INFO":"提示"][level]
        risk = data["risk_details"]?.formatted ?? ""
        let raw = data["parameters"]
        parameters = raw == .null ? "" : raw?.formatted ?? ""
        let input = raw?.object ?? (try? JSONDecoder().decode(Object.self,from:Data(parameters.utf8)))
        let mcp = tool.lowercased() == "mcp"
        let meta = input?["_meta"]?.object ?? input ?? [:]
        let args = mcp ? meta["tool_params"]?.object ?? [:] : input ?? [:]
        let action = mcp ? meta.text("tool_name") : tool
        let server = mcp ? input?.text("serverName") ?? "" : ""
        source = [server,action.isEmpty ? tool : action].filter { !$0.isEmpty }.joined(separator:" · ")
        let github = mcp && (server + " " + meta.text("tool_description")).localizedCaseInsensitiveContains("github")
        let label = ToolActivity(["name":.string(tool),"arguments":.object(args)],index:0).title
        if github && action == "push_files" { title = "推送文件到 GitHub" }
        else if github && action == "create_branch" { title = "创建 GitHub 分支" }
        else if github && action == "create_pull_request" { title = args["draft"] == .bool(true) ? "创建 GitHub 草稿 PR" : "创建 GitHub PR" }
        else if mcp { title = [meta.text("tool_description"),input?.text("message") ?? "",action].first { !$0.isEmpty } ?? "MCP 工具调用" }
        else { title = label == "外部工具" ? tool : label }

        var rows:[(String,String)] = []
        func add(_ label:String,_ value:String) {
            if !value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { rows.append((label,value)) }
        }
        if github && !args.text("owner").isEmpty && !args.text("repo").isEmpty {
            add("仓库",args.text("owner") + "/" + args.text("repo"))
        }
        let keys = [("command","命令"),("cmd","命令"),("cwd","工作目录"),("path","路径"),("file_path","路径"),
                    ("directory","目录"),("url","地址"),("target","操作对象"),("scope","范围"),("action","操作"),
                    ("source","来源"),("destination","目标"),("recipient","接收方"),("to","发送至"),("subject","主题"),
                    ("team","团队"),("name","名称"),("permissions","权限"),("reason","原因"),
                    ("mode","方式"),("query","查询"),("taskId","任务"),("from_branch","来源分支"),
                    ("branch",action == "create_branch" ? "新分支" : "分支"),("head","来源分支"),
                    ("base","目标分支"),("title","标题"),("message",github ? "提交说明" : "消息")]
        for (key,label) in keys {
            if let value = args[key],value != .null { add(label,value.formatted) }
        }
        add("文件",args.rows("files").map { $0.text("path") }.joined(separator:"\n"))
        if input == nil && !["{}","[]","null"].contains(parameters) {
            add("参数",parameters)
        } else if rows.isEmpty && !args.isEmpty {
            for key in args.keys.sorted().prefix(4) {
                guard let value = args[key],value != .null else { continue }
                let hidden = ["password","secret","token","authorization","api_key","cookie"].contains { key.lowercased().contains($0) }
                let preview = hidden ? "••••••" : value.formatted
                add("参数",key + " = " + preview.prefix(120) + (preview.count > 120 ? "…" : ""))
            }
        }
        if let files = data["external_files"],files != .null {
            if case .array(let values) = files { add("外部文件",values.map(\.formatted).joined(separator:"\n")) }
            else { add("外部文件",files.formatted) }
        }
        fields = rows
    }
}
