import Foundation

package struct SubagentGroup: Identifiable {
    package let id: String
    package var indices: [Int] = []
    package var name = ""
    package var task = ""
    package var status = ""
    package var avatar = 0

    private static let labels = ["creating":"创建中", "pendingInit":"创建中", "running":"工作中", "completed":"已完成",
                                 "failed":"失败", "errored":"失败", "stopped":"已停止", "interrupted":"已停止",
                                 "shutdown":"已关闭", "created":"已创建"]

    package static func counts(_ rows: [SubagentGroup], steps: Int, tools: Int, live: Bool) -> String {
        var parts = ["\(steps) 步"]
        if tools > 0 { parts.append("\(tools) 次工具") }
        let total = rows.count { !$0.name.isEmpty }
        if total > 0 {
            let working = live ? rows.count { $0.status == "工作中" || $0.status == "创建中" } : 0
            parts.append(working > 0 ? "\(working) 个子智能体工作中" : "\(total) 个子智能体")
        }
        return parts.joined(separator:" · ")
    }

    private static func children(_ data: [String:JSONValue]) -> [[String:JSONValue]] {
        if case .array(let values) = data["subagents"] { return values.compactMap(\.object) }
        let action = (data["subagent_action"] ?? data["tool_name"])?.string ?? ""
        guard ["spawn_agent","wait_agent","send_input","resume_agent","close_agent"].contains(action) else { return [] }
        if case .array(let values) = data["result"]?.object?["agents"], !values.isEmpty { return values.compactMap(\.object) }
        guard let target = (data["subagent_target"] ?? data["arguments"]?.object?["target"])?.string,
              !target.isEmpty else { return [] }
        let parts = target.components(separatedBy:" · ")
        return [["name":.string(parts.count > 1 ? parts[0] : ""), "task":.string(parts.count > 1 ? parts.dropFirst().joined(separator:" · ") : target)]]
    }

    package static func rows(_ blocks: [[String:JSONValue]]) -> [SubagentGroup] {
        var rows = [SubagentGroup]()
        var positions = [String:Int]()
        var avatars = [String:Int]()
        for (index, block) in blocks.enumerated() {
            let entries = children(block)
            if entries.isEmpty { rows.append(SubagentGroup(id:"step-\(index)",indices:[index])) }
            for (offset, child) in entries.enumerated() {
                let name = child["name"]?.string ?? ""
                let key = child["id"]?.string ?? (name.isEmpty ? "anonymous-\(index)-\(offset)" : name)
                let position = positions[key] ?? rows.count
                if position == rows.count {
                    let display = name.isEmpty ? "子智能体 \(positions.count+1)" : name
                    var avatar = avatars[display] ?? display.utf8.reduce(0) { (31 * $0 + Int($1)) % 6 }
                    if avatars[display] == nil && avatars.count < 6 {
                        while avatars.values.contains(avatar) { avatar = (avatar+1)%6 }
                    }
                    avatars[display] = avatar
                    positions[key] = position
                    rows.append(SubagentGroup(id:"child-"+key,name:display,avatar:avatar+1))
                }
                if rows[position].indices.last != index { rows[position].indices.append(index) }
                if rows[position].task.isEmpty { rows[position].task = child["task"]?.string ?? "" }
                let fallback = block["status"] == .string("failed") ? "failed" : block["status"] == .string("running") ? "creating" : "created"
                rows[position].status = labels[child["status"]?.string ?? fallback] ?? "结果未确认"
            }
        }
        return rows
    }
}
