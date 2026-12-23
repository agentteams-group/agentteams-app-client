import SwiftUI

extension Color {
    static let brand = Color(red: 27 / 255, green: 198 / 255, blue: 123 / 255)
    static let mark = Color(red: 34 / 255, green: 201 / 255, blue: 103 / 255)
    static let panel = Color(red: 0.105, green: 0.113, blue: 0.12)
    static let quiet = Color(white: 0.69)
    static let warning = Color(red: 1, green: 0.46, blue: 0.47)
}

extension Font {
    static let watchBody = Font.custom("PingFangSC-Light", size: 15, relativeTo: .body)
    static let watchMeta = Font.custom("PingFangSC-Light", size: 12, relativeTo: .caption)
    static let watchSymbol = Font.system(size: 16, weight: .light)
}

enum Layout {
    static let gap: CGFloat = 6
    static let inset: CGFloat = 12
    static let icon: CGFloat = 18
    static let labelGap: CGFloat = 8
    static let row: CGFloat = 38
    static let radius: CGFloat = 15
}

struct Tile: View {
    let icon: String
    let color: Color
    let title: String
    var value = ""
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Layout.labelGap) {
                Image(systemName: icon).font(.watchSymbol).foregroundStyle(color).frame(width: Layout.icon)
                Text(title).foregroundStyle(color == .warning ? color : .white).lineLimit(1).minimumScaleFactor(0.78)
                Spacer(minLength: 1)
                if !value.isEmpty {
                    Text(value).foregroundStyle(color).font(.system(size: 15, weight: .light, design: .rounded))
                }
            }.font(.watchBody).padding(.horizontal, Layout.inset)
                .frame(maxWidth: .infinity, minHeight: Layout.row)
                .background(Color.panel, in: RoundedRectangle(cornerRadius: Layout.radius))
        }.buttonStyle(.plain)
    }
}

enum Screen: Hashable {
    case pending, running, recent, talk, settings, assistants
    case detail(String)
}

struct Home: View {
    var board: Board
    var assistant: String
    var open: (Screen) -> Void

    var body: some View {
        VStack(spacing: Layout.gap) {
            Button {
                open(.talk)
            } label: {
                HStack(spacing: Layout.labelGap) {
                    Image(systemName: "waveform").font(.watchSymbol)
                        .foregroundStyle(Color.mark).frame(width: Layout.icon, height: 22)
                    Text("语音").font(.watchBody).fixedSize()
                    Spacer(minLength: 0)
                    Text(assistant).font(.watchMeta).foregroundStyle(Color.brand).lineLimit(1)
                }.padding(.horizontal, Layout.inset).frame(minHeight: Layout.row).contentShape(Rectangle()).background(
                    LinearGradient(
                        colors: [.brand.opacity(0.20), .brand.opacity(0.055)],
                        startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: Layout.radius))
            }.buttonStyle(.plain)
            Tile(icon: "tray", color: .brand, title: "待处理", value: String(board.pending.count)) { open(.pending) }
            Tile(icon: "bolt", color: .brand, title: "执行中", value: String(board.active.count)) { open(.running) }
            Tile(icon: "bell", color: .brand, title: "消息与提醒") { open(.recent) }
            Tile(icon: "person.2", color: .quiet, title: "切换助手") { open(.assistants) }
            Tile(icon: "gearshape", color: .quiet, title: "设置") { open(.settings) }
        }
    }
}

struct Cards: View {
    let cards: [Card]
    let open: (Card) -> Void

    var body: some View {
        VStack(spacing: Layout.gap) {
            if cards.isEmpty { Text("暂无内容").foregroundStyle(Color.quiet).padding(.vertical, 30) }
            ForEach(cards) { item in
                Button {
                    open(item)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: Layout.labelGap) {
                            Text(item.label).foregroundStyle(Color.brand)
                            Text(item.route.name).foregroundStyle(Color.quiet).lineLimit(1)
                        }.font(.watchMeta)
                        Text(item.title).font(.watchBody).lineSpacing(2).lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }.padding(.horizontal, Layout.inset).padding(.vertical, 9).frame(
                        maxWidth: .infinity, alignment: .leading
                    )
                    .background(Color.panel, in: RoundedRectangle(cornerRadius: Layout.radius))
                }.buttonStyle(.plain)
            }
        }
    }
}

struct ConfirmationPanel: View {
    let action: WatchConfirmation
    let title: String
    let respond: (Bool) -> Void

    var body: some View {
        VStack(spacing: 10) {
            Text(action.title + "？").font(.watchBody).foregroundStyle(.white)
            Text(title).font(.watchMeta).foregroundStyle(Color.quiet).lineLimit(2)
            HStack(spacing: 24) {
                ForEach([false, true], id: \.self) { accept in
                    let tint = action.positive ? Color.brand : Color.warning
                    Button { respond(accept) } label: {
                        Image(systemName: accept ? "checkmark" : "xmark")
                            .font(.system(size: 20, weight: .light))
                            .foregroundStyle(accept ? tint : Color.quiet)
                            .frame(width: 48, height: 48)
                            .background(accept ? tint.opacity(0.16) : Color.panel, in: Circle())
                            .contentShape(Circle())
                    }.buttonStyle(.plain).accessibilityLabel(accept ? action.title : "取消")
                }
            }.padding(.top, 4)
        }
        .multilineTextAlignment(.center).padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
    }
}

struct Detail: View {
    @Environment(\.accessibilityReduceMotion) private var reducePersistMotion
    @State private var expanded = false
    private var heading: String { card.heading }
    let card: Card
    let approve: (Bool) -> Void
    let compose: () -> Void
    let stop: () -> Void
    var persist: (String, String) -> Void = { _, _ in }
    @State private var target = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(card.route.name).padding(.horizontal, Layout.inset)
                .foregroundStyle(Color.brand).font(.watchMeta)
            Text(heading).font(.watchBody).lineSpacing(2).padding(.horizontal, Layout.inset).fixedSize(
                horizontal: false, vertical: true)
            switch card.kind {
            case .approval(let a):
                if let reason = card.reason {
                    Text(reason).font(.watchMeta).lineSpacing(2).foregroundStyle(Color.quiet)
                        .padding(.horizontal, Layout.inset).fixedSize(horizontal: false, vertical: true)
                }
                if a.taskID != nil {
                    if let risk = a.riskDetails {
                        let prefix = "是否批准「\(heading)」这份提交？"
                        Text(risk.hasPrefix(prefix) ? String(risk.dropFirst(prefix.count)) : risk)
                            .font(.watchMeta).foregroundStyle(Color.quiet).padding(.horizontal, Layout.inset)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !a.parameters.isEmpty && a.taskID == nil {
                    Text(a.parameters).font(.system(size: 12, weight: .light, design: .monospaced)).fixedSize(
                        horizontal: false, vertical: true
                    )
                    .padding(.horizontal, Layout.inset).padding(.vertical, 8).frame(
                        maxWidth: .infinity, alignment: .leading
                    )
                    .background(Color.panel, in: RoundedRectangle(cornerRadius: 10))
                }
                if a.taskID == nil, let risk = a.riskDetails {
                    Text(risk).font(.watchMeta).lineSpacing(2).padding(.horizontal, Layout.inset).foregroundStyle(
                        Color.quiet)
                }
                if a.watchAllowed {
                    HStack(spacing: 30) {
                        ForEach([false, true], id: \.self) { allow in
                            let tint = allow ? Color.brand : Color.warning
                            Button { approve(allow) } label: {
                                Image(systemName: allow ? "checkmark" : "xmark")
                                    .font(.system(size: 19, weight: .light))
                                    .foregroundStyle(tint).frame(width: 44, height: 44)
                                    .background(tint.opacity(0.16), in: Circle())
                            }.buttonStyle(.plain)
                                .accessibilityLabel(allow ? (a.taskID == nil ? "批准一次" : "批准交付") : "拒绝")
                        }
                    }.frame(maxWidth: .infinity).padding(.top, 3)
                } else {
                    Text("请在 Web 或手机端核对后处理").foregroundStyle(Color.brand)
                }
                if a.taskID != nil && !a.parameters.isEmpty {
                    Button(expanded ? "收起详情" : "提交详情") { expanded.toggle() }
                        .buttonStyle(.plain).font(.watchMeta).foregroundStyle(Color.brand)
                        .frame(maxWidth: .infinity, minHeight: 36)
                    if expanded {
                        Text(a.parameters).font(.watchMeta.monospaced()).fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, Layout.inset)
                    }
                }
            case .run(let run):
                if run.steer { Tile(icon: "waveform", color: .brand, title: "追加指令", action: compose) }
                if run.stop { Tile(icon: "stop.fill", color: .warning, title: "停止执行", action: stop) }
            case .task:
                if let task = card.trackedTask {
                    HStack(spacing: 5) {
                        if let watch = task.persist {
                            let paused = reducePersistMotion || task.status == "blocked" || watch.state == "unavailable"
                            TimelineView(.animation(minimumInterval: 1.0 / 15, paused: paused)) { time in
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .foregroundStyle(Color.primary)
                                    .rotationEffect(.degrees(paused ? 0 : time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 5) * 72))
                                    .accessibilityHidden(true)
                            }.fixedSize()
                        }
                        Text("持续模式 · " + (task.persist != nil && task.status == "blocked" ? "已暂停" : task.persist?.progress ?? "已关闭"))
                    }.font(.watchMeta)
                    if let url = task.persist?.goal, !url.isEmpty { Text(url).font(.watchMeta) }
                    if card.managesTask {
                        if task.persist != nil {
                            Tile(icon: "stop.fill", color: .warning, title: "关闭巡检") { persist("off", "") }
                        } else {
                            TextField("目标与验收条件", text: $target)
                            Tile(icon: "repeat", color: .brand, title: "开启巡检") {
                                let url = target.trimmingCharacters(in: .whitespacesAndNewlines)
                                persist("follow_up", url)
                            }
                        }
                    }
                }
            default: Tile(icon: "arrowshape.turn.up.left.fill", color: .brand, title: "语音回复", action: compose)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Composer: View {
    let name: String
    @Binding var text: String
    let dictate: () -> Void
    let send: () -> Void

    var body: some View {
        VStack(spacing: Layout.gap) {
            Button(action: dictate) {
                Label("发给 " + name, systemImage: "mic").font(.watchBody).lineLimit(1).foregroundStyle(Color.mark)
                    .frame(maxWidth: .infinity, minHeight: 40).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("听写，发给 " + name)
            Button(action: dictate) {
                Text(text.isEmpty ? "轻点开始听写" : text).font(.watchBody).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                    .padding(.horizontal, Layout.inset).padding(.vertical, 8).frame(
                        maxWidth: .infinity, alignment: .leading
                    )
                    .background(Color.panel, in: RoundedRectangle(cornerRadius: Layout.radius))
            }.buttonStyle(.plain)
            Tile(icon: "paperplane.fill", color: .brand, title: "确认发送", action: send)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
}
