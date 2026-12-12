import SwiftUI
import ATCore

struct ReviewReport {
    struct Issue: Identifiable {
        let id: String
        let blocker: Bool
        let anchor, repro, owner: String
        var label: String { blocker ? "阻断" : "建议" }
        var title: String { anchor.isEmpty ? id : anchor }
    }
    let round: Int
    let verdict, title, summary: String
    let issues: [Issue]

    init?(_ block:Object) {
        guard block.text("type") == "review.report",let round = block["round"]?.bytes,round > 0,
              let verdict = ["pass":"通过","revision_needed":"需修订","blocked":"受阻"][block.text("verdict")] else { return nil }
        self.round = round
        self.verdict = verdict
        title = block.text("title")
        summary = block.text("summary")
        var seen = Set<String>()
        issues = block.rows("issues").compactMap { item in
            let id = item.text("id"),severity = item.text("severity")
            guard !id.isEmpty,["blocker","suggestion"].contains(severity),seen.insert(id).inserted else { return nil }
            return Issue(id:id,blocker:severity == "blocker",anchor:item.text("anchor"),
                         repro:item.text("repro"),owner:item.text("owner_node"))
        }
        if issues.isEmpty { return nil }
    }
}

extension Workspace {
    func canFollowReview(_ message:ChatMessage,room id:String) -> Bool {
        guard let level = profile?.permissionLevel,[1,2].contains(level),
              canAccessRoom(id),let room = matrix.rooms[id],!room.encrypted,!isArchived(id),agentIDs.contains(message.sender),
              drafts[id]?.edit == nil,!sending.contains(id) else { return false }
        let power = room.events.values.filter { $0.type == "m.room.power_levels" && $0.state_key == "" }
            .max { $0.timestamp < $1.timestamp }?.content
        let actual = power?["users"]?.object?[user]?.bytes ?? power?["users_default"]?.bytes ?? 0
        let required = power?["events"]?.object?["m.room.message"]?.bytes ?? power?["events_default"]?.bytes ?? 0
        return actual >= required
    }

    func appendReview(_ report:ReviewReport,selected:Set<String>,message:ChatMessage,room id:String) {
        let picked = report.issues.filter { selected.contains($0.id) }
        guard !picked.isEmpty,canFollowReview(message,room:id),
              feeds[id]?.messages.contains(where:{ $0.id == message.id && $0.content == message.content }) == true else { return }
        var lines = ["【修复派单 · 第 \(report.round) 轮】","请处理以下 \(picked.count) 个审查问题（原报告事件 \(message.id)）",""]
        for (index,issue) in picked.enumerated() {
            lines.append("\(index + 1). [\(issue.label)] \(issue.title)")
            if !issue.repro.isEmpty { lines.append("   复现步骤 · " + issue.repro) }
            if !issue.owner.isEmpty { lines.append("   责任节点 · " + issue.owner) }
        }
        var draft = drafts[id] ?? Draft()
        draft.text += (draft.text.isEmpty ? "" : "\n\n") + lines.joined(separator:"\n")
        draft.transaction = UUID().uuidString
        drafts[id] = draft
        failed[id] = nil
    }
}

struct ReviewCard: View {
    let store: Workspace
    let room: String
    let message: ChatMessage
    let report: ReviewReport
    @State private var chosen: Set<String> = []
    @State private var expanded = true

    var body: some View {
        let editable = store.canFollowReview(message,room:room)
        DisclosureGroup(isExpanded:$expanded) {
            VStack(alignment:.leading,spacing:9) {
                if !report.summary.isEmpty { Text(report.summary).textSelection(.enabled) }
                ForEach(report.issues) { issue in
                    Divider()
                    HStack(alignment:.top,spacing:7) {
                        if editable {
                            Toggle(issue.id,isOn:Binding(get:{ chosen.contains(issue.id) },set:{ value in
                                if value { chosen.insert(issue.id) } else { chosen.remove(issue.id) }
                            })).labelsHidden().accessibilityLabel(issue.title)
                        }
                        Text(issue.label).font(.caption).foregroundStyle(issue.blocker ? Color.red : .secondary)
                        VStack(alignment:.leading,spacing:4) {
                            Text(issue.title)
                            if !issue.repro.isEmpty { Text(issue.repro).font(.callout) }
                            if !issue.owner.isEmpty { Text("责任节点 · " + issue.owner).font(.caption).foregroundStyle(.secondary) }
                        }.textSelection(.enabled)
                    }
                }
                if editable {
                    Button(chosen.isEmpty ? "将所选问题加入草稿" : "将 \(chosen.count) 个问题加入草稿") {
                        store.appendReview(report,selected:chosen,message:message,room:room)
                        chosen = []
                    }.controlSize(.small).disabled(chosen.isEmpty)
                }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(.top,7)
        } label: {
            HStack {
                Text(report.title.isEmpty ? "审查报告" : report.title).fontWeight(.medium).lineLimit(1)
                Spacer()
                Text("第 \(report.round) 轮 · " + report.verdict).foregroundStyle(.secondary)
            }
        }.padding(10).background(Color.canvas,in:RoundedRectangle(cornerRadius:9))
    }
}
