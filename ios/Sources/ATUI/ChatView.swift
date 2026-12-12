import SwiftUI
import ATCore

struct ChatView: View {
    @Bindable var store: AppStore
    let destination: RoomDestination
    @State private var ready = false
    @State private var roomError: String?
    @State private var loadingHistory = false
    @State private var search: String?
    @State private var thread: String?
    @State private var context = false
    @State private var following = true
    @State private var newMessages = false
    @State private var scrollTarget: String?
    @State private var retract: ChatMessage?
    @State private var initialRead: String?
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var room: ChatRoom? { store.matrix.rooms[destination.id] }
    private var key: String { destination.id + "|" + (thread ?? "") }
    private var draft: Draft {
        get { store.drafts[key] ?? Draft() }
        nonmutating set {
            var next = newValue
            next.transaction = UUID().uuidString
            next.failed = false
            store.drafts[key] = next
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let error = roomError ?? store.syncError {
                HStack {
                    ErrorBanner(text: error)
                    Button("重试") { Task { await prepare() } }.buttonStyle(ActionStyle(primary: false))
                }
            }
            if room?.encrypted == true { Text("加密房间请使用支持端到端加密的客户端。") }
            else {
                if search != nil { results }
                if let thread {
                    Button("返回完整会话") { self.thread = nil; scrollTarget = thread }.frame(minHeight: 44)
                }
                timeline
                if !ready && roomError == nil { ProgressView("正在连接房间…").padding() }
            }
        }
        .background(Color.surface)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if room?.encrypted != true { composer }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 8) {
                    Avatar(name: destination.name, side: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(destination.name).font(.bar).lineLimit(1)
                        Text(destination.target == nil ? "\(room?.members.count ?? 0) 位成员" : destination.team.map { "团队助手 · " + $0 } ?? "平台助手")
                            .font(.meta).foregroundStyle(Color.muted)
                    }
                }
            }
            ToolbarItem {
                Button { search = search == nil ? "" : nil } label: { Image(systemName: "magnifyingglass") }.accessibilityLabel("搜索会话")
            }
            ToolbarItem {
                Button { context = true } label: { Image(systemName: "ellipsis") }.accessibilityLabel("会话上下文")
            }
        }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .sheet(isPresented: $context) { roomContext }
        .task { await prepare() }
        .onChange(of: room?.id) { _, id in
            if id == nil { ready = false; roomError = "你已离开这个房间。" }
        }
        .confirmationDialog("撤回这条消息？", isPresented: Binding(get: { retract != nil }, set: { if !$0 { retract = nil } }), presenting: retract) { message in
            Button("撤回", role: .destructive) {
                guard let session = store.session else { return }
                Task {
                    do { try await store.api.redact(session, room: destination.id, event: message.id, transactionID: UUID().uuidString) }
                    catch { roomError = error.localizedDescription }
                }
            }
        }
    }

    private var roomContext: some View {
        NavigationStack {
            List {
                Section("成员") {
                    ForEach(room?.members.keys.sorted() ?? [], id: \.self) { id in
                        let agent = store.allAssistants.first { $0.matrixUserID == id }
                        LabeledContent(room?.members[id] ?? id, value: agent?.role ?? (agent == nil ? "成员" : "Manager"))
                    }
                }
                Section("关联任务") {
                    ForEach(store.tasks.filter { $0.roomID == destination.id }) { task in
                        Button(task.title) { context = false; store.path.append(.task(task.id)) }
                    }
                }
                Section("活动") {
                    ForEach((room?.messages ?? []).suffix(5)) { message in
                        Button(message.body) { context = false; scrollTarget = message.id }.lineLimit(2)
                    }
                }
            }.detailBar("会话上下文").toolbar { Button("返回会话") { context = false } }
        }
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("搜索本会话消息", text: Binding(get: { search ?? "" }, set: { search = $0 }))
                .textFieldStyle(.roundedBorder)
            let matches = (room?.messages ?? []).filter { $0.body.localizedCaseInsensitiveContains(search ?? "") }
            Text("已搜索加载的历史 · \(matches.count) 条").font(.meta).foregroundStyle(Color.muted)
            if !matches.isEmpty {
                ScrollView {
                    LazyVStack {
                        ForEach(matches) { message in
                            Button {
                                thread = nil
                                scrollTarget = message.id
                                search = nil
                            } label: {
                                HStack {
                                    Text(message.body).lineLimit(1)
                                    Spacer()
                                    Text(Date(timeIntervalSince1970: message.timestamp / 1000), style: .time).font(.meta)
                                }.frame(minHeight: 44)
                            }
                        }
                    }
                }.frame(maxHeight: 150)
            }
        }.padding(12)
    }

    private var timeline: some View {
        let messages = (room?.messages ?? []).filter { thread == nil || $0.id == thread || $0.threadID == thread }
        let last = room?.latestEventID
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 9) {
                    if room?.previousBatch != nil {
                        Button(loadingHistory ? "加载中…" : "加载更早消息") {
                            Task {
                                let anchor = messages.first?.id
                                await older()
                                if let anchor { proxy.scrollTo(anchor, anchor: .top) }
                            }
                        }.frame(minHeight: 44).disabled(loadingHistory)
                    }
                    ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                        let date = Date(timeIntervalSince1970: message.timestamp / 1000)
                        if index == 0 || !Calendar.current.isDate(date, inSameDayAs: Date(timeIntervalSince1970: messages[index-1].timestamp / 1000)) {
                            HStack {
                                Color.line.frame(height: 1)
                                Text(date, format: .dateTime.month().day()).fixedSize().font(.meta)
                                Color.line.frame(height: 1)
                            }.foregroundStyle(Color.muted)
                        }
                        bubble(message).id(message.id)
                        if initialRead == message.latestID && index < messages.count - 1 {
                            Text("以下为未读消息").font(.meta).foregroundStyle(Color.muted)
                        }
                    }
                    Color.clear.frame(height: 1).id("bottom")
                        .onAppear { following = true; newMessages = false; acknowledge() }
                        .onDisappear { following = false }
                }.padding(.horizontal, 12).padding(.vertical, 7)
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom)
            .onChange(of: last) { _, _ in
                if following && thread == nil {
                    proxy.scrollTo("bottom", anchor: .bottom)
                    acknowledge()
                } else { newMessages = true }
            }
            .onChange(of: scrollTarget) { _, target in
                guard let target else { return }
                withAnimation(reduced ? nil : .easeOut(duration: 0.2)) {
                    proxy.scrollTo(target, anchor: target == "bottom" ? .bottom : .center)
                }
                scrollTarget = nil
            }
            .overlay(alignment: .bottomTrailing) {
                if newMessages {
                    Button("↓ 新消息") { thread = nil; scrollTarget = "bottom"; newMessages = false }
                        .buttonStyle(ActionStyle(primary: false)).padding(.trailing, 12)
                }
            }
        }
    }

    private func acknowledge() {
        guard ready, thread == nil, store.path.last == .room(destination) else { return }
        Task { await store.markRead(destination.id) }
    }

    private func bubble(_ message: ChatMessage) -> some View {
        MessageBubble(store: store, message: message, roomID: destination.id) { id in
            Task { await locate(id) }
        }
        .contextMenu {
            #if os(iOS)
            Button("复制") { UIPasteboard.general.string = message.body }
            #endif
            Button("引用回复") { draft.reply = message.id; draft.edit = nil }
            Button("打开话题") { thread = message.threadID ?? message.id; scrollTarget = thread }
            if message.sender == store.session?.userID {
                if message.content["msgtype"]?.string == "m.text" && message.content["com.agentteams.answer"] == nil {
                    Button("编辑") { draft.text = message.body; draft.edit = message.id; draft.reply = nil }
                }
                Button("撤回", role: .destructive) { retract = message }
            }
        }
    }

    private var composer: some View {
        VStack(spacing: 0) {
            Divider()
            if draft.failed { Text("发送失败，草稿已保留").foregroundStyle(.red) }
            if let id = draft.edit ?? draft.reply {
                HStack {
                    Text(draft.edit != nil ? "编辑消息" : room?.messages.first { $0.id == id }?.body ?? "原消息已撤回或尚未加载").lineLimit(1)
                    Spacer()
                    Button("取消") { draft.edit = nil; draft.reply = nil }.frame(minHeight: 44)
                }
            }
            if let user = draft.mention {
                Button("@\(room?.members[user] ?? user) ×") { draft.mention = nil }.frame(minHeight: 44)
            }
            HStack(spacing: 0) {
                Menu {
                    ForEach((room?.members.keys.sorted() ?? []).filter { $0 != store.session?.userID }, id: \.self) { user in
                        Button(room?.members[user] ?? user) { draft.mention = user }
                    }
                } label: { Image(systemName: "at").frame(width: 44, height: 44) }.accessibilityLabel("提及成员")
                TextField("写消息…", text: Binding(get: { draft.text }, set: { draft.text = $0 }), axis: .vertical)
                    .lineLimit(1...6).textFieldStyle(.plain)
                Button(draft.failed ? "重试" : store.sending ? "发送中" : "发送") {
                    Task { await send() }
                }.buttonStyle(ActionStyle())
                    .disabled(!ready || store.sending || draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.padding(.trailing, 6).background(Color.canvas, in: RoundedRectangle(cornerRadius: 13))
                .padding(.vertical, 6)
        }.padding(.horizontal, 12).background(Color.surface)
    }

    private func send() async {
        let outgoing = draft
        let originalKey = key
        var text = outgoing.text.trimmingCharacters(in: .whitespacesAndNewlines)
        var extra: [String: JSONValue] = [:]
        if let edit = outgoing.edit {
            extra["m.relates_to"] = .object(["rel_type": .string("m.replace"), "event_id": .string(edit)])
            extra["m.new_content"] = .object(["msgtype": .string("m.text"), "body": .string(text)])
            text = "* " + text
        } else if let parent = outgoing.reply ?? thread {
            var relation: [String: JSONValue] = ["m.in_reply_to": .object(["event_id": .string(parent)])]
            if let thread { relation["rel_type"] = .string("m.thread"); relation["event_id"] = .string(thread) }
            extra["m.relates_to"] = .object(relation)
        }
        let success = await store.send(room: destination.id, text: text, target: outgoing.edit == nil ? outgoing.mention : nil,
                                       transactionID: outgoing.transaction, extra: extra)
        guard store.drafts[originalKey]?.transaction == outgoing.transaction else { return }
        if success { store.drafts[originalKey] = nil; scrollTarget = "bottom" }
        else { store.drafts[originalKey]?.failed = true }
    }

    private func older() async {
        guard !loadingHistory else { return }
        loadingHistory = true
        defer { loadingHistory = false }
        do { try await store.olderMessages(destination.id) }
        catch { roomError = error.localizedDescription }
    }

    private func locate(_ id: String) async {
        thread = nil
        while room?.events[id] == nil, let cursor = room?.previousBatch, !Task.isCancelled {
            await older()
            if cursor == room?.previousBatch { break }
        }
        if let message = room?.messages.first(where: { $0.id == id || $0.latestID == id }) { scrollTarget = message.id }
        else { roomError = "原消息已撤回或暂不可读。" }
    }

    private func prepare() async {
        ready = false
        roomError = nil
        do {
            try await store.loadRoom(destination.id)
            guard !Task.isCancelled else { return }
            ready = true
            initialRead = room?.fullyRead
            if let id = destination.event { await locate(id) }
            else if following { scrollTarget = "bottom"; acknowledge() }
        } catch { if !Task.isCancelled { roomError = error.localizedDescription } }
    }
}

private struct MessageBubble: View {
    var store: AppStore
    let message: ChatMessage
    let roomID: String
    let locate: (String) -> Void
    private var mine: Bool { message.sender == store.session?.userID }
    private var room: ChatRoom? { store.matrix.rooms[roomID] }
    private var read: Bool {
        room?.receivedBy[message.latestID]?.contains(where: { $0 != message.sender && room?.members[$0] != nil }) == true ||
        room?.receipts.contains { user, id in user != message.sender && (room?.events[id]?.timestamp ?? 0) >= message.updatedAt } == true
    }
    var body: some View {
        let name = mine ? "你" : room?.members[message.sender] ?? message.sender.components(separatedBy: ":").first ?? message.sender
        HStack(alignment: .top, spacing: 8) {
            if mine { Spacer(minLength: 28) } else { Avatar(name: name, side: 28) }
            VStack(alignment: mine ? .trailing : .leading, spacing: 6) {
                HStack(spacing: 7) {
                    if !mine { Text(name).fontWeight(.medium) }
                    Text(Date(timeIntervalSince1970: message.timestamp / 1000), style: .time).font(.meta).foregroundStyle(Color.muted)
                    if mine {
                        Text(read ? "已读" : "已发送").font(.meta).foregroundStyle(Color.muted)
                        Text("你").fontWeight(.medium)
                    }
                }
                if let id = message.replyID {
                    Button { locate(id) } label: {
                        Text(room?.messages.first { $0.id == id }?.body ?? "原消息已撤回或尚未加载").lineLimit(2)
                            .font(.meta).foregroundStyle(Color.muted).padding(.leading, 8)
                            .overlay(alignment: .leading) { Color.line.frame(width: 2) }
                    }
                }
                if !message.body.isEmpty {
                    let markdown = try? AttributedString(markdown: message.body, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
                    Text(markdown ?? AttributedString(message.body)).lineSpacing(2)
                        .padding(.horizontal, 9).padding(.vertical, 6)
                        .background(mine ? Color.selected : Color.canvas, in: UnevenRoundedRectangle(
                            topLeadingRadius: mine ? 11 : 0, bottomLeadingRadius: 11, bottomTrailingRadius: 11, topTrailingRadius: mine ? 0 : 11))
                }
                if message.content["org.agentteams.approval"] != nil, let approval = store.approvals.first(where: { $0.eventID == message.id && $0.roomID == roomID }) {
                    ApprovalActions(store: store, approval: approval)
                }
                ForEach((!QuestionRequest.parse(message, roomID: roomID).isEmpty ? store.questions : []).filter { $0.eventID == message.id && $0.roomID == roomID }) { question in
                    QuestionActions(store: store, request: question)
                }
            }
            if mine { Avatar(name: "我", side: 28) } else { Spacer(minLength: 0) }
        }
    }
}

private struct QuestionActions: View {
    var store: AppStore
    let request: QuestionRequest
    @State private var selected: [String: Set<String>] = [:]
    @State private var custom: [String: String] = [:]
    @State private var transaction = UUID().uuidString
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("等待人工 · 需要你的回答", systemImage: "questionmark.bubble")
            ForEach(request.questions) { question in
                Text(question.text).font(.subheadline)
                ForEach(question.options) { option in
                    Button {
                        var choices = selected[question.id] ?? []
                        if choices.contains(option.id) { choices.remove(option.id) }
                        else if question.multiSelect { choices.insert(option.id) }
                        else { choices = [option.id] }
                        selected[question.id] = choices
                    } label: {
                        Label(option.label, systemImage: (selected[question.id] ?? []).contains(option.id) ? "checkmark.circle.fill" : "circle")
                    }
                }
                TextField("补充回答", text: Binding(get: { custom[question.id] ?? "" }, set: { custom[question.id] = $0 }))
                    .textFieldStyle(.roundedBorder)
            }
            if store.submittedApprovals.contains(request.id) {
                Text("已提交，等待运行时确认").font(.caption)
            } else {
                Button("提交回答") { Task { _ = await store.answer(request, selected: selected, custom: custom, transactionID: transaction) } }
                    .disabled(store.sending || request.response(selected: selected, custom: custom, actor: store.session?.userID ?? "") == nil)
            }
        }
        .padding(12).background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .disabled(store.submittedApprovals.contains(request.id))
    }
}

private struct ApprovalActions: View {
    var store: AppStore
    let approval: Approval
    @State private var choice: Bool?
    @State private var approveTransaction = UUID().uuidString
    @State private var rejectTransaction = UUID().uuidString
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("工具审批 · \(approval.tool)", systemImage: "hand.raised")
            if !approval.parameters.isEmpty { Text(approval.parameters).font(.caption.monospaced()).textSelection(.enabled) }
            HStack {
                Button("批准本次") { choice = true }.buttonStyle(.borderedProminent)
                Button("拒绝", role: .destructive) { choice = false }.buttonStyle(.bordered)
            }.disabled(store.sending)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
        .confirmationDialog(choice == true ? "批准这次工具调用？" : "拒绝这次工具调用？", isPresented: Binding(get: { choice != nil }, set: { if !$0 { choice = nil } }), titleVisibility: .visible) {
            let approve = choice == true
            Button(approve ? "批准本次" : "拒绝本次", role: approve ? nil : .destructive) {
                Task { _ = await store.answer(approval, approve: approve, transactionID: approve ? approveTransaction : rejectTransaction) }
                choice = nil
            }
        } message: { Text("仅处理请求 \(approval.requestID)，结果将发送到当前协作房间。") }
    }
}
