import SwiftUI
import ATCore

// Same 24-point wand geometry in the composer popover and confirmation action.
struct ContextWand: View {
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x:size.width / 24,y:size.height / 24)
            var rays = Path()
            rays.move(to:CGPoint(x:14.4,y:2)); rays.addLine(to:CGPoint(x:14.4,y:4))
            rays.move(to:CGPoint(x:19.1,y:4.9)); rays.addLine(to:CGPoint(x:20.8,y:3.2))
            rays.move(to:CGPoint(x:20,y:9.6)); rays.addLine(to:CGPoint(x:22,y:9.6))
            context.stroke(rays,with:.foreground,style:StrokeStyle(lineWidth:1.85,lineCap:.round))
            context.translateBy(x:15.8,y:8.2)
            context.rotate(by:.degrees(45))
            var handle = Path(roundedRect:CGRect(x:-2.05,y:0,width:4.1,height:16.1),cornerRadius:1.05)
            handle.move(to:CGPoint(x:-2,y:4.65)); handle.addLine(to:CGPoint(x:2,y:4.65))
            context.stroke(handle,with:.foreground,lineWidth:1.7)
        }.frame(width:16,height:16)
    }
}

private struct UsageRing: View {
    let usage: ChatContextUsage?
    var group = false
    private var tint: Color {
        switch usage?.band {
        case .green: Color(red:0.20,green:0.51,blue:0.37)
        case .yellow: Color(red:0.84,green:0.68,blue:0.02)
        case .orange: Color(red:0.91,green:0.49,blue:0.09)
        case .red: Color(red:0.83,green:0.24,blue:0.24)
        case nil: .secondary
        }
    }
    var body: some View {
        ZStack {
            Circle().stroke(tint.opacity(0.22),lineWidth:2)
            if let value = usage?.fraction, value > 0 {
                Circle().trim(from:0,to:min(1,value)).stroke(tint,style:StrokeStyle(lineWidth:2,lineCap:.round))
                    .rotationEffect(.degrees(-90))
            }
            if group { Image(systemName:"person.2.fill").font(.system(size:10)) }
        }.accessibilityHidden(true)
    }
}

struct ContextMeter<Picture:View>: View {
    let api: APIClient
    let session: AccountSession
    let room: ChatRoom
    let agents: Set<String>
    let group: Bool
    let runs: [Execution]
    let picture: (String) -> Picture

    var body: some View {
        let ids = agents.intersection(room.members.keys).subtracting([session.userID]).sorted()
        if !ids.isEmpty && !room.encrypted && room.members[session.userID] != nil {
            ContextControl(api:api,session:session,room:room,ids:ids,group:group || ids.count > 1,
                           runs:runs,picture:picture)
                .id([session.id.uuidString,room.id] + ids)
        }
    }
}

private struct ContextControl<Picture:View>: View {
    let api: APIClient
    let session: AccountSession
    let room: ChatRoom
    let ids: [String]
    let group: Bool
    let runs: [Execution]
    let picture: (String) -> Picture
    @Environment(\.scenePhase) private var phase
    @State private var values = [String:ChatContextUsage]()
    @State private var jobs = [String:Task<Void,Never>]()
    @State private var writing = Set<String>()
    @State private var failures = Set<String>()
    @State private var completed = Set<String>()
    @State private var opened = false
    @State private var target: String?

    private var ordered: [String] {
        ids.sorted { (values[$0]?.fraction ?? -1) > (values[$1]?.fraction ?? -1) }
    }
    private var hint: String {
        guard let id = ordered.first, let value = values[id]?.summary else { return "上下文用量暂不可用" }
        return (group ? name(id) + " · " : "") + "上下文用量 " + value
    }
    private func name(_ id: String) -> String {
        guard let name = room.members[id], !name.isEmpty,
              !ids.contains(where:{ $0 != id && room.members[$0] == name }) else { return id }
        return name
    }

    var body: some View {
        Button {
            target = nil
            opened = true
            refresh()
        } label: {
            UsageRing(usage:ordered.first.flatMap { values[$0] }, group:group)
                #if os(iOS)
                .frame(width:16,height:16)
                .composerToolTarget()
                #else
                .frame(width:19,height:19)
                .frame(width:26,height:26)
                .contentShape(Rectangle())
                #endif
        }
        .buttonStyle(.plain).help(hint).accessibilityLabel(hint).accessibilityIdentifier("chat.context")
        .popover(isPresented:$opened) {
            panel
                .presentationCompactAdaptation(.popover)
        }
        .onChange(of:runs,initial:true) { previous,current in
            if previous == current { refresh(); return }
            for id in ids {
                let wasActive = previous.contains { $0.agent == id }
                let active = current.contains { $0.agent == id }
                if wasActive != active { request(id,afterReply:wasActive) }
            }
        }
        .onChange(of:phase) { _,new in
            if new == .active { refresh() }
            if new == .background { stop() }
        }
        .onDisappear { stop() }
    }

    private let estimate = "预计用时几秒到几十秒，长对话可能需要几分钟。"

    private var panel: some View {
        VStack(alignment:.leading,spacing:6) {
            if let id = target, let value = values[id], value.canOptimize {
                Text(value.status == "busy" ? "排队优化上下文？" : "优化上下文？").font(.headline)
                HStack { picture(id); Text(name(id)).lineLimit(2).truncationMode(.middle) }
                Text("较早的对话将整理为摘要。摘要可能省略细节，原始聊天记录会保留。")
                    .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                Text((value.status == "busy" ? "本轮结束后开始。" : "") + estimate)
                    .fixedSize(horizontal:false,vertical:true)
                HStack {
                    Spacer()
                    Button("取消") { target = nil }
                    Button {
                        target = nil
                        request(id,action:.compact)
                    } label: {
                        HStack(spacing:4) { ContextWand(); Text(value.status == "busy" ? "确认排队" : "确认优化") }
                            .padding(.horizontal,9).padding(.vertical,6).foregroundStyle(.black)
                            .background(Color.actionPrimary,in:RoundedRectangle(cornerRadius:7))
                    }.buttonStyle(.plain)
                }
            } else {
                HStack {
                    VStack(alignment:.leading,spacing:2) {
                        Text("上下文用量").font(.headline)
                        Text("已用 / 总量 · 占用率").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { refresh() } label: {
                        Image(systemName:"arrow.clockwise").frame(width:hit,height:hit).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("刷新用量").accessibilityLabel("刷新用量")
                }
                if ids.count > 6 { ScrollView { rows }.frame(height:6 * (hit + 1)) }
                else { rows }
                let active = ids.contains { values[$0]?.status == "compacting" }
                if active || ids.contains(where: { values[$0]?.status == "queued" }) {
                    Text((active ? "" : "本轮结束后开始。") + estimate)
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
            }
        }.font(.system(size:13)).padding(12).frame(width:308).fixedSize(horizontal:false,vertical:true)
    }

    private var rows: some View {
        VStack(spacing:1) {
            ForEach(ordered,id:\.self) { id in
                let usage = values[id]
                HStack(spacing:7) {
                    picture(id)
                    UsageRing(usage:usage).frame(width:16,height:16)
                    VStack(alignment:.leading,spacing:3) {
                        Text(name(id)).lineLimit(2).truncationMode(.middle)
                        if let summary = usage?.summary {
                            Text(summary).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        if usage?.status == "failed" { Text("优化失败").font(.caption).foregroundStyle(Color.danger) }
                        else if usage?.status == "busy" { Text("执行中").font(.caption).foregroundStyle(.secondary) }
                        else if completed.contains(id) { Text("已优化").font(.caption).foregroundStyle(Color.success) }
                    }
                    Spacer(minLength:0)
                    actions(id,usage)
                }.frame(minHeight:hit)
                    .accessibilityElement(children:.contain)
            }
        }.fixedSize(horizontal:false,vertical:true)
    }

    @ViewBuilder private func actions(_ id: String, _ usage: ChatContextUsage?) -> some View {
        Group {
            if failures.contains(id) {
                Button("请求失败，重试") { request(id) }
            } else if writing.contains(id) || usage == nil {
                ProgressView().controlSize(.small)
            } else if let usage {
                if usage.status == "queued" {
                    if usage.read_only == true { Text("已排队") }
                    else { Button("取消排队") { request(id,action:.cancel) } }
                } else if usage.status == "compacting" {
                    Text("优化中…")
                } else if usage.canOptimize {
                    let label = usage.status == "busy" ? "排队优化" : usage.status == "failed" ? "重试优化" : "优化上下文"
                    Button { target = id } label: {
                        HStack(spacing:3) { ContextWand(); Text(usage.status == "failed" ? "重试" : "优化") }
                            .frame(minWidth:hit,minHeight:hit).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(label).accessibilityLabel(name(id) + " · " + label)
                } else if usage.status == "unsupported" {
                    Text("不支持优化")
                } else if usage.status == "unavailable" && usage.summary == nil {
                    Text("暂无用量")
                } else if usage.read_only == true {
                    Text("只读")
                } else if usage.summary == nil {
                    Button("暂不可用，重试") { request(id) }
                }
            }
        }.font(.caption).frame(minWidth:hit,minHeight:hit)
    }

    #if os(iOS)
    private let hit: CGFloat = 44
    #else
    private let hit: CGFloat = 30
    #endif

    private func stop() {
        for task in jobs.values { task.cancel() }
        jobs.removeAll()
        writing.removeAll()
        target = nil
        opened = false
    }

    private func refresh() {
        guard phase == .active else { return }
        for id in ids where !writing.contains(id) { request(id) }
    }

    private func request(_ id: String, action: ContextAction? = nil, afterReply: Bool = false) {
        guard !writing.contains(id), phase == .active else { return }
        jobs[id]?.cancel()
        if action != nil { writing.insert(id) }
        failures.remove(id)
        completed.remove(id)
        jobs[id] = Task { @MainActor in
            do {
                // A mutation is sent once. Only follow an actual pending operation, never idle sessions.
                for attempt in 0...60 {
                    try Task.checkCancellation()
                    let next = try await api.chatContext(session,room:room.id,agent:id,action:attempt == 0 ? action : nil)
                    try Task.checkCancellation()
                    writing.remove(id)
                    if action != .cancel && values[id]?.status == "compacting" && next.status == "ready" {
                        completed.insert(id)
                    }
                    values[id] = next
                    if target == id && !next.canOptimize { target = nil }
                    if afterReply && action == nil && attempt == 0 && next.status == "unavailable" {
                        try await Task.sleep(for:.seconds(1))
                        continue
                    }
                    if !next.pending || attempt == 60 { break }
                    try await Task.sleep(for:.seconds(next.status == "queued" ? 5 : 2))
                }
            } catch {
                guard !Task.isCancelled else { return }
                writing.remove(id)
                failures.insert(id)
                if target == id { target = nil }
                values[id] = nil
            }
            jobs[id] = nil
        }
    }
}

struct RoomTokenMeter: View {
    let api: APIClient
    let session: AccountSession?
    let room: String

    var body: some View {
        RoomTokenContent(api: api, session: session, room: room)
            .id(session?.id)
            .id(room)
    }
}

private struct WorkerTokenPie: View {
    let shares: [RoomTokenUsage.Share]

    private func color(_ index:Int) -> Color {
        let palette: [Color] = [.indigo,.teal,.orange,.pink,.blue,.purple]
        if index < 0 { return .gray }
        if index < palette.count { return palette[index] }
        return Color(hue:(Double(index)*0.382).truncatingRemainder(dividingBy:1),saturation:0.7,brightness:0.84)
    }

    var body: some View {
        HStack(spacing:12) {
            Canvas { context, size in
                var start = -90.0
                let center = CGPoint(x:size.width/2,y:size.height/2)
                for share in shares {
                    let end = start + 360 * share.fraction
                    var sector = Path()
                    sector.move(to:center)
                    sector.addArc(center:center,radius:size.width/2,startAngle:.degrees(start),endAngle:.degrees(end),clockwise:false)
                    sector.closeSubpath()
                    context.fill(sector,with:.color(color(share.colorIndex)))
                    start = end
                }
            }.frame(width:86,height:86).accessibilityHidden(true)
            ScrollView {
                VStack(alignment:.leading,spacing:9) {
                    ForEach(shares) { share in
                        HStack(alignment:.firstTextBaseline,spacing:6) {
                            Circle().fill(color(share.colorIndex)).frame(width:8,height:8)
                            VStack(alignment:.leading,spacing:1) {
                                Text(share.id).lineLimit(2).truncationMode(.middle)
                                HStack(spacing:4) {
                                    Text(share.tokens.formatted()).foregroundStyle(.secondary)
                                    Spacer(minLength:0)
                                    Text(share.fraction.formatted(.percent.precision(.fractionLength(1)))).bold()
                                }.monospacedDigit()
                            }
                        }.accessibilityElement(children:.combine)
                    }
                }
            }.frame(maxHeight:190).scrollBounceBehavior(.basedOnSize)
        }.font(.caption)
    }
}

private struct RoomTokenContent: View {
    let api: APIClient
    let session: AccountSession?
    let room: String
    @State private var usage: RoomTokenUsage?
    @State private var details = false
    @State private var failures = 0
    @State private var retryID = 0
    @Environment(\.scenePhase) private var phase

    var body: some View {
        HStack(spacing:0) {
            if usage == nil && failures >= 3 {
                Button("重新加载用量") { failures = 0; retryID += 1 }.font(.caption)
            } else if let u = usage {
                let total = u.input + u.output
                Button {
                    if !details && failures == 0 { retryID += 1 }
                    details = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chart.bar.fill")
                        Text("\(total.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)).locale(Locale(identifier:"en_US"))))")
                    }
                    .font(.caption.weight(.semibold)).monospacedDigit().lineLimit(1)
                    .foregroundStyle(Color.indigo).padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Color.indigo.opacity(0.1), in: Capsule())
                    .accessibilityLabel("查看 Token 用量，累计 \(total)")
                }.buttonStyle(.plain).popover(isPresented:$details) {
                    VStack(alignment:.leading,spacing:10) {
                        Text("会话用量 · \(u.turns) 轮").font(.headline)
                        LabeledContent("总计",value:total.formatted())
                        LabeledContent("输入",value:u.input.formatted())
                        LabeledContent("输出",value:u.output.formatted())
                        LabeledContent("缓存命中率",value:u.hitRate?.formatted(.percent.precision(.fractionLength(1))) ?? "—")
                        let shares = u.shares
                        if !shares.isEmpty {
                            Divider()
                            Text("Worker Token 占比").font(.subheadline.weight(.semibold))
                            WorkerTokenPie(shares:shares)
                        }
                        Text("统计截至 \(Date(timeIntervalSince1970:Double(u.updated)).formatted(date: .abbreviated, time: .standard))").font(.caption)
                        if failures >= 3 {
                            Text("连续刷新失败，已暂停更新。").font(.caption)
                            Button("重新加载") { failures = 0; retryID += 1 }
                        } else if failures > 0 {
                            Text("刷新失败，30 秒后重试。").font(.caption)
                        }
                    }.padding().frame(idealWidth:330).presentationCompactAdaptation(.popover)
                }
            }
        }.task(id: "\(phase == .active)-\(room)-\(session?.id.description ?? "")-\(retryID)") {
            guard phase == .active, let session, failures < 3 else { return }
            repeat {
                do {
                    let next = try await api.roomUsage(session, room: room)
                    guard !Task.isCancelled else { return }
                    usage = next
                    failures = 0
                } catch {
                    guard !Task.isCancelled else { return }
                    if case APIError.http(let code, _) = error, code == 401 || code == 403 {
                        usage = nil
                        details = false
                        return
                    }
                    failures += 1
                }
                guard let delay = RoomTokenUsage.refreshDelay(failures: failures) else { return }
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            } while !Task.isCancelled
        }
    }
}
