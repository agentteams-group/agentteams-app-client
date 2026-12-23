import SwiftUI
import ATCore

struct AssistantReminder {
    let title: String?
    let preview: String
    let context: String?
    let sources: [(String, URL)]
    let action: (String, String)?

    init?(_ message: ChatMessage, user: String) {
        guard message.isHomeReminder(for: user), !user.isEmpty,
              message.content["msgtype"] == .string("m.text"),
              let marker = message.content["org.agentteams.assistant_reminder"]?.object,
              marker["requestId"]?.string?.isEmpty == false else { return nil }
        let raw = marker["card"]?.object
        let card = raw?["version"] == .number(1) ? raw : nil
        func text(_ value: JSONValue?) -> String? {
            guard let s = value?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
            return s
        }
        title = text(card?["headline"])
        preview = text(card?["preview"]) ?? message.body
        context = text(card?["contextSummary"])
        if case let .array(values) = card?["sources"] {
            sources = values.prefix(5).compactMap { value in
                guard let name = text(value.object?["label"]), let address = text(value.object?["url"]),
                      let url = URL(string: address), url.scheme == "https", url.host?.isEmpty == false,
                      url.user == nil, url.password == nil else { return nil }
                return (name,url)
            }
        } else { sources = [] }
        if case let .array(actions) = card?["actions"], let first = actions.first?.object,
           let label = text(first["label"]), let draft = text(first["draft"]), label.count <= 24, draft.count <= 500 {
            action = (label,draft)
        } else { action = nil }
    }
}

struct AssistantReminderCard: View {
    let reminder: AssistantReminder
    let message: ChatMessage
    let canFill: Bool
    let fill: (String) -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var expanded = false

    var body: some View {
        let ink = scheme == .dark ? Color(red:0.56,green:0.77,blue:1) : Color(red:0.16,green:0.37,blue:0.62)
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Label("主动提醒",systemImage:"bell.badge").font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                Spacer()
                Text(Date(timeIntervalSince1970:message.timestamp/1000),format:.dateTime.hour().minute())
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let title = reminder.title { Text(title).font(.headline) }
            if expanded {
                Text((try? AttributedString(markdown:message.body,options:.init(interpretedSyntax:.inlineOnlyPreservingWhitespace))) ?? AttributedString(message.body))
                    .textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                if let context = reminder.context {
                    Text("为什么提醒你").font(.subheadline.bold())
                    Text(context).foregroundStyle(.secondary)
                }
                if !reminder.sources.isEmpty {
                    Text("信息来源").font(.subheadline.bold())
                    ForEach(reminder.sources.indices,id:\.self) { index in
                        let source = reminder.sources[index]
                        Link(destination:source.1) {
                            HStack { Text(source.0); Image(systemName:"arrow.up.right.square") }
                        }.foregroundStyle(ink).font(.subheadline)
                    }
                }
            } else {
                Text(reminder.preview).lineLimit(3).fixedSize(horizontal:false,vertical:true)
            }
            ViewThatFits(in:.horizontal) {
                HStack { toggle; Spacer(); action }.fixedSize(horizontal:false,vertical:true)
                VStack(alignment:.leading) { toggle; action }
            }.buttonStyle(.plain).font(.subheadline.weight(.medium)).foregroundStyle(ink)
        }.font(.body).padding(.horizontal,16).padding(.top,15).padding(.bottom,4)
            .background(scheme == .dark ? Color(red:0.09,green:0.16,blue:0.24) : Color(red:0.937,green:0.961,blue:0.992),
                        in:RoundedRectangle(cornerRadius:18))
    }

    private var toggle: some View {
        Button { expanded.toggle() } label: {
            HStack(spacing:4) {
                Text(expanded ? "收起详情" : "查看详情")
                Image(systemName:expanded ? "chevron.up" : "chevron.down").font(.caption)
            }.frame(minHeight:44).contentShape(Rectangle())
        }
    }

    @ViewBuilder private var action: some View {
        if let (label,draft) = reminder.action {
            Button { if canFill { fill(draft) } } label: {
                HStack(spacing:4) { Text(label); Image(systemName:"arrow.up.right").font(.caption) }
                    .frame(minHeight:44).contentShape(Rectangle())
            }.disabled(!canFill).opacity(canFill ? 1 : 0.5).accessibilityHint("填入输入框，不自动发送")
        }
    }
}
