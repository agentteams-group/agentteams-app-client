import SwiftUI
import ATCore

extension ChatRoom {
    func searchMatches(_ term: String, remote: [MatrixEvent]) -> [ChatMessage] {
        let needle = term.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !needle.isEmpty, !encrypted else { return [] }
        // Search pages are sparse. Never advance history, receipts or execution state from them.
        var snapshot = self
        if !remote.isEmpty {
            snapshot.ingest(remote.filter {
                $0.room_id == id && events[$0.event_id ?? ""] == nil &&
                ($0.type == "m.room.message" || ($0.type == "com.agentteams.group_control" && $0.content["action"] == .string("steer")))
            })
        }
        return snapshot.timeline.reversed().filter { $0.body.localizedCaseInsensitiveContains(needle) }
    }
}

struct SearchToolAnchor: PreferenceKey {
    static let id = "chat.search.tool"
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

extension ChatMessage {
    func matchingStep(_ term: String) -> RunProcess.Step? {
        guard !term.isEmpty else { return nil }
        for segment in segments {
            if let step = segment.process?.steps.first(where:{ step in
                let visible = step.thinking ? step.summaryText : step.data["tool_name"]?.string
                return visible?.localizedCaseInsensitiveContains(term) == true
            }) {
                return step
            }
        }
        return nil
    }
}

struct RoomSearchSnippet {
    let before, match, after: String

    init(body: String, term: String) {
        let text = body.replacingOccurrences(of:"\n",with:" ")
        guard let range = text.range(of:term,options:.caseInsensitive) else {
            before = String(text.prefix(50)); match = ""; after = ""
            return
        }
        let left = text[..<range.lowerBound], right = text[range.upperBound...]
        before = (left.count > 12 ? "…" : "") + left.suffix(12)
        match = String(text[range])
        after = right.prefix(32) + (right.count > 32 ? "…" : "")
    }
}

struct RoomSearchView: View {
    let store: AppStore
    let room: ChatRoom
    let loadingHistory: Bool
    let older: () async -> Void
    let select: (String, RunProcess.Step?) -> Void
    let initialTerm: String

    private struct Query: Equatable {
        var text = ""
        var attempt = 0
        var term: String { text.trimmingCharacters(in:.whitespacesAndNewlines) }
    }

    @State private var query = Query()
    @State private var remote = [MatrixEvent]()
    @State private var next: String?
    @State private var supplements: (events:[MatrixEvent],next:String?)?
    @State private var searched = false
    @State private var busy = false
    @State private var failure: String?
    @FocusState private var focused: Bool
    @Environment(\.dynamicTypeSize) private var size

    init(store: AppStore, room: ChatRoom, loadingHistory: Bool, older: @escaping () async -> Void,
         initialTerm: String = "", select: @escaping (String, RunProcess.Step?) -> Void) {
        self.store = store
        self.room = room
        self.loadingHistory = loadingHistory
        self.older = older
        self.initialTerm = initialTerm
        self.select = select
        _query = State(initialValue:Query(text:String(initialTerm.prefix(256))))
    }

    var body: some View {
        let request = query
        let term = request.term
        let matches = room.searchMatches(term,remote:remote + (supplements?.events ?? []))
        VStack(alignment:.leading,spacing:2) {
            HStack(spacing:6) {
                TextField("搜索本会话消息",text:Binding(get:{ query.text },set:{ text in
                    let value = String(text.prefix(256))
                    guard query.text != value else { return }
                    query = Query(text:value)
                    remote = []; next = nil; failure = nil; searched = false
                }),prompt:Text("搜索本会话消息").foregroundColor(.muted))
                .textFieldStyle(.plain).autocorrectionDisabled().focused($focused)
                .frame(minHeight:44).contentShape(Rectangle()).onTapGesture { focused = true }
                if busy { ProgressView().controlSize(.small) }
            }.padding(.horizontal,10).background(Color.canvas,in:RoundedRectangle(cornerRadius:10))
            if !term.isEmpty {
                if let failure { Text(failure).foregroundStyle(Color.waiting).font(.meta) }
                let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:0)) : AnyLayout(HStackLayout(spacing:6))
                layout {
                    Text((searched ? (size.isAccessibilitySize ? "本会话" : "本会话索引和已加载") : "仅已加载") + " · \(matches.count) 条")
                        .font(.meta).foregroundStyle(Color.muted).accessibilityIdentifier("search.scope")
                    if !size.isAccessibilitySize { Spacer(minLength:0) }
                    if failure != nil || next != nil || (searched && supplements?.next != nil) {
                        Button(failure == nil ? "更多结果" : "重试") { query.attempt += 1 }
                            .buttonStyle(ActionStyle(primary:false)).disabled(busy)
                    }
                    if room.previousBatch != nil && (!searched || (next == nil && supplements?.next == nil)) && !busy {
                        Button(loadingHistory ? "加载中…" : "搜索更早消息") { Task { await older() } }
                            .buttonStyle(ActionStyle(primary:false)).disabled(loadingHistory)
                    }
                }
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                if !matches.isEmpty {
                    ScrollView {
                        LazyVStack(spacing:0) {
                            ForEach(matches) { message in
                                row(message,term:term)
                            }
                        }
                    }.id(term)
                        .scrollDismissesKeyboard(.immediately)
                        .accessibilityIdentifier("search.results")
                }
            }
        }
        .padding(.horizontal,12).padding(.vertical,4)
        .frame(maxHeight:term.isEmpty ? nil : .infinity,alignment:.top)
        .background(Color.surface)
        .overlay(alignment:.bottom) { Divider() }
        .onAppear { focused = initialTerm.isEmpty }
        .task(id:request) {
            guard term.count >= 2, !store.readOnly.contains(room.id) else { busy = false; return }
            busy = true
            do {
                if request.attempt == 0 { try await Task.sleep(for:.milliseconds(280)) }
                if !searched || next != nil {
                    let page = try await store.searchMessages(room.id,term:term,next:next,previous:remote)
                    try Task.checkCancellation()
                    guard query == request else { return }
                    remote = page.events
                    next = page.next
                    searched = true
                }
                if next == nil, let cursor = supplements == nil ? room.previousBatch : supplements?.next {
                    let page = try await store.searchSupplements(room.id,from:cursor)
                    try Task.checkCancellation()
                    guard query == request else { return }
                    supplements = ((supplements?.events ?? []) + page.events,page.next)
                }
                failure = nil
            } catch {
                guard !Task.isCancelled, query == request else { return }
                if case APIError.http(let code,_) = error, [400,404,405].contains(code) {
                    failure = searched && next == nil ? "无法补查群聊补充消息" : "服务端全文搜索不可用"
                } else { failure = connectionMessage(error) }
            }
            busy = false
        }
    }

    private func row(_ message: ChatMessage, term: String) -> some View {
        let step = message.matchingStep(term)
        let failed = step?.failed == true
        let exit = step?.exitLabel.map { failed ? "失败 · " + $0 : $0 }
        let hint = step?.toolSearchHint
        var title = message.body
        if hint != nil, let tool = step?.data["tool_name"]?.string {
            let operation = toolLabel(tool).operation
            title = operation.localizedCaseInsensitiveContains(term) ? operation : tool
        }
        let snippet = RoomSearchSnippet(body:title,term:term)
        let mark = Text(snippet.before) + Text(snippet.match).foregroundColor(.running).bold() + Text(snippet.after)
        let date = Date(timeIntervalSince1970:message.timestamp / 1000)
        let outside = room.events[message.id] == nil
        return Button { select(message.id,step) } label: {
            VStack(alignment:.leading,spacing:2) {
                let outcome = exit.map { Text($0).monospacedDigit().foregroundStyle(failed ? Color.danger : Color.muted) }
                VStack(alignment:.leading,spacing:2) {
                    HStack {
                        Text(room.members[message.sender] ?? message.sender).lineLimit(1)
                        Spacer(minLength:0)
                        if !size.isAccessibilitySize { outcome }
                        Text(date,format:.dateTime.month().day().hour().minute())
                    }
                    if size.isAccessibilitySize { outcome }
                }.font(.meta).foregroundStyle(Color.muted).dynamicTypeSize(...DynamicTypeSize.accessibility1)
                if let hint {
                    let layout = size.isAccessibilitySize || exit == nil ? AnyLayout(VStackLayout(alignment:.leading,spacing:2)) : AnyLayout(HStackLayout(spacing:6))
                    layout {
                        mark.lineLimit(size.isAccessibilitySize ? 2 : 1).layoutPriority(1)
                        Text(hint).lineLimit(size.isAccessibilitySize ? (exit == nil ? 5 : 2) : 1)
                            .truncationMode(.middle).fixedSize(horizontal:false,vertical:true)
                    }.font(.copy)
                } else {
                    mark.font(.copy).lineLimit(2)
                }
            }.padding(.vertical,4).frame(maxWidth:.infinity,minHeight:44,alignment:.leading).contentShape(Rectangle())
        }.buttonStyle(.plain).multilineTextAlignment(.leading)
            .accessibilityLabel(snippet.before + snippet.match + snippet.after + "，" + (room.members[message.sender] ?? message.sender) + "，" + date.formatted())
            .accessibilityValue([exit,hint].compactMap { $0 }.joined(separator:"，"))
            .accessibilityIdentifier((outside ? "search.remote." : "search.local.") + message.id)
            .disabled(loadingHistory)
    }
}
