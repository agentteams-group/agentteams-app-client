import SwiftUI
import WatchKit

@main struct AgentTeamsWatch: App {
    @StateObject private var store = WatchStore()
    @Environment(\.scenePhase) private var phase
    @WKApplicationDelegateAdaptor(PushDelegate.self) var push

    var body: some Scene {
        WindowGroup {
            NavigationStack(path: $store.path) {
                ScrollView {
                    if store.session != nil || store.demo {
                        if let failure = store.failure {
                            Text(failure).foregroundStyle(Color.warning)
                        }
                        Home(board: store.board, assistant: store.assistant?.name ?? "选择助手") { screen in
                            store.path.append(screen == .talk && store.assistant == nil ? .assistants : screen)
                        }
                        Tile(icon: "arrow.clockwise", color: .quiet, title: "刷新") { Task { await store.refresh() } }
                    } else {
                        SignIn()
                    }
                }
                .navigationTitle {
                    HStack(spacing: 3) {
                        Image("Brand").resizable().frame(width: 26, height: 26).padding(-5)
                        Text("AgentTeams").font(.watchMeta).lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                .navigationBarTitleDisplayMode(.inline)
                .navigationDestination(for: Screen.self) { screen in Page(screen: screen) }
            }
            .environmentObject(store).environmentObject(push)
            .font(.watchBody).tint(.brand)
            .overlay { if store.busy { ProgressView().background(.black.opacity(0.7), in: Circle()) } }
            .alert(
                "AgentTeams", isPresented: Binding(get: { store.notice != nil }, set: { if !$0 { store.notice = nil } })
            ) {
                Button("好") { store.notice = nil }
            } message: {
                Text(store.notice ?? "")
            }
            .task(id: phase == .active ? store.session?.id : nil) {
                guard phase == .active, store.session != nil else { return }
                await store.refresh()
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(45)) } catch { return }
                    if store.path.isEmpty { await store.refresh() }
                }
            }
            .task(id: store.session?.id) {
                push.status = ""
                if let session = store.session { push.restore(session) }
            }
            .task(id: push.event) {
                guard let event = push.event, let session = store.session else { return }
                while store.busy {
                    do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                }
                guard store.session?.id == session.id else { return }
                await store.refresh()
                guard !Task.isCancelled, store.session?.id == session.id else { return }
                if let item = store.board.cards.first(where: { $0.event == event }) {
                    store.path = [.detail(item.id)]
                } else {
                    store.path = [.recent]
                }
                push.event = nil
            }
            .task(id: push.token) {
                guard let token = push.token, let session = store.session else { return }
                await push.attach(token, to: session, api: store.api)
                push.token = nil
            }
        }
    }
}

private struct PrivacyLink: View {
    var body: some View {
        NavigationLink("隐私政策") {
            ScrollView {
                Text(ClientPrivacy.policy).font(.watchBody).frame(maxWidth: .infinity, alignment: .leading)
            }.navigationTitle("隐私政策")
        }
    }
}

private struct SignIn: View {
    @EnvironmentObject var store: WatchStore
    @State private var address = "https://"
    @State private var name = ""
    @State private var password = ""

    private func submit() {
        Task {
            await store.login(address, name, password)
            if store.trustPrompt == nil { password = "" }
        }
    }

    var body: some View {
        if let prompt = store.trustPrompt {
            VStack(spacing: Layout.gap) {
                Text(prompt.changed ? "根证书已变更" : "核对根证书 SHA-256").foregroundStyle(Color.warning)
                Text(prompt.address).font(.watchMeta)
                Text(prompt.fingerprint).font(.watchMeta.monospaced()).fixedSize(horizontal: false, vertical: true)
                Tile(icon: "checkmark", color: .brand, title: "一致，信任") {
                    store.trustPrompt = nil
                    do {
                        try LocalServerTrust.accept(prompt)
                        submit()
                    } catch {
                        password = ""
                        store.notice = error.localizedDescription
                    }
                }
                Tile(icon: "xmark", color: .quiet, title: "取消") {
                    password = ""
                    store.trustPrompt = nil
                }
            }
        } else {
            form
        }
    }

    private var form: some View {
        VStack(spacing: Layout.gap) {
            TextField("实例地址", text: $address).textContentType(.URL).textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField("用户名", text: $name).textContentType(.username).textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField("密码", text: $password).textContentType(.password)
            if address.lowercased().hasPrefix("http://") {
                Text("HTTP 未加密，仅限可信局域网").font(.watchMeta).foregroundStyle(Color.warning)
            }
            PrivacyLink()
            Text(ClientPrivacy.consent).font(.watchMeta)
            Tile(icon: "arrow.right", color: .brand, title: "同意并登录") {
                submit()
            }.disabled(store.busy || name.isEmpty || password.isEmpty)
        }
    }
}

private struct AccountIdentity: View {
    @EnvironmentObject var store: WatchStore
    @State private var displayName: String?
    @State private var picture: UIImage?

    var body: some View {
        let user = watchDisplayName(userID: store.session?.userID ?? "预览", profile: nil)
        let name = displayName ?? user
        HStack(spacing: 7) {
            ZStack {
                if let picture {
                    Image(uiImage: picture).resizable().scaledToFill()
                } else {
                    Color.panel
                    Text(name.prefix(1).uppercased()).foregroundStyle(Color.brand)
                }
            }.frame(width: 28, height: 28).clipShape(Circle())
            Text(name).font(.watchBody).lineLimit(1)
        }.frame(maxWidth: .infinity).task {
            guard let session = store.session else { return }
            let profile = try? await store.api.ownProfile(session)
            displayName = watchDisplayName(userID: session.userID, profile: profile?.name)
            if let url = profile?.avatar, url.hasPrefix("mxc://"),
                let data = try? await store.api.thumbnail(session, mxc: url),
                let image = UIImage(data: data) {
                picture = image
            } else if let data = try? await store.api.dashboardAvatar(session, name: user, agent: false) {
                picture = UIImage(data: data)
            }
        }
    }
}

private struct Page: View {
    @EnvironmentObject var store: WatchStore
    let screen: Screen
    @State private var confirmingLogout = false

    var body: some View {
        ScrollView {
            switch screen {
            case .pending, .running, .recent:
                if screen == .recent {
                    ForEach(store.board.health) { notice in
                        Text(notice.title).font(.headline)
                        Text(notice.detail)
                        Text(notice.date, format: .dateTime).font(.caption)
                    }
                }
                if screen != .recent || store.board.health.isEmpty || !store.board.recent.isEmpty {
                    Cards(
                    cards: screen == .pending
                        ? store.board.pending : screen == .running ? store.board.active : store.board.recent
                ) {
                    store.path.append(.detail($0.id))
                }
                }
            case .talk:
                if let route = store.assistant { DraftView(route: route, parent: nil) }
            case .detail(let id):
                if let item = store.board.cards.first(where: { $0.id == id }) {
                    CardPage(item: item)
                } else {
                    Text("内容已更新或已处理")
                }
            case .assistants:
                if store.board.destinations.isEmpty { Text("暂无可用的助手会话") }
                ForEach(store.board.destinations) { destination in
                    Tile(
                        icon: destination == store.assistant ? "checkmark" : "person", color: .brand,
                        title: destination.name
                    ) {
                        store.chosen = destination
                        store.path = []
                    }
                }
            case .settings:
                AccountIdentity().id(store.session?.userID)
                PrivacyLink()
                PushSettings()
                Tile(icon: "rectangle.portrait.and.arrow.right", color: .warning, title: "退出登录") {
                    confirmingLogout = true
                }.disabled(store.busy || store.demo)
                .alert("退出手表登录？", isPresented: $confirmingLogout) {
                    Button("取消", role: .cancel) {}
                    Button("退出登录", role: .destructive) { Task { await store.logout() } }
                } message: {
                    Text("再次使用需要重新登录。")
                }
            }
        }.navigationTitle { Text(title).font(.watchMeta) }.navigationBarTitleDisplayMode(.inline)
    }

    var title: String {
        switch screen {
        case .pending: return "待处理"
        case .running: return "执行中"
        case .recent: return "消息与提醒"
        case .talk: return "语音指令"
        case .assistants: return "切换助手"
        case .settings: return "设置"
        case .detail(let id): return store.board.cards.first { $0.id == id }?.label ?? "详情"
        }
    }
}

private struct CardPage: View {
    @EnvironmentObject var store: WatchStore
    let item: Card
    @State private var compose = false
    @State private var confirmation: WatchConfirmation?
    @State private var transaction = UUID().uuidString

    var body: some View {
        if case .question(let q) = item.kind {
            Questions(card: item, request: q)
        } else {
            Detail(
                card: item, approve: { confirmation = item.confirmation(allow: $0) }, compose: { compose = true },
                stop: { confirmation = .stop },
                persist: { mode, target, deadline, budget in
                    Task {
                        await store.submit(.persist(item, mode, target, deadline: deadline, maxTokens: budget),
                                           transaction: transaction)
                    }
                }
            )
            .disabled(store.busy)
            .navigationDestination(isPresented: $compose) {
                ScrollView { DraftView(route: item.route, parent: item) }
            }
            .fullScreenCover(item: $confirmation) { action in
                ConfirmationPanel(action: action, title: item.heading) { accept in
                    guard confirmation == action else { return }
                    confirmation = nil
                    guard accept, !store.busy else { return }
                    let intent: Intent = action == .stop ? .control(item, nil) : .decide(item, action.positive)
                    Task {
                        await store.submit(intent, transaction: transaction + "-" + action.rawValue)
                    }
                }
                .toolbar(.hidden, for: .navigationBar)
            }
        }
    }
}

private struct DraftView: View {
    @EnvironmentObject var store: WatchStore
    let route: Destination
    let parent: Card?
    @State private var draft = ""
    @State private var transaction = UUID().uuidString

    var body: some View {
        Composer(name: route.name, text: $draft) {
            WKApplication.shared().visibleInterfaceController?.presentTextInputController(
                withSuggestions: nil, allowedInputMode: .plain
            ) {
                if let result = $0?.first as? String { draft = result }
            }
        } send: {
            let intent: Intent =
                if let parent, parent.active { .control(parent, draft) } else { .send(route, draft, parent) }
            Task { await store.submit(intent, transaction: transaction) }
        }
        .disabled(store.busy)
        .onChange(of: draft) { transaction = UUID().uuidString }
    }
}

private struct Questions: View {
    @EnvironmentObject var store: WatchStore
    let card: Card
    let request: QuestionRequest
    @State private var selected: [String: Set<String>] = [:]
    @State private var custom: [String: String] = [:]
    @State private var transaction = UUID().uuidString

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.gap) {
            ForEach(request.questions) { q in
                Text(q.text)
                ForEach(q.options) { option in
                    let checked = selected[q.id]?.contains(option.id) == true
                    Button {
                        if checked {
                            selected[q.id]?.remove(option.id)
                        } else if q.multiSelect {
                            selected[q.id, default: []].insert(option.id)
                        } else {
                            selected[q.id] = [option.id]
                        }
                    } label: {
                        Label(option.label, systemImage: checked ? "checkmark.circle.fill" : "circle")
                            .font(.watchBody).foregroundStyle(checked ? Color.brand : .white)
                    }
                    if let detail = option.detail { Text(detail).font(.watchMeta) }
                }
                TextField("补充回答", text: Binding(get: { custom[q.id] ?? "" }, set: { custom[q.id] = $0 }))
            }
            Tile(icon: "paperplane", color: .brand, title: "提交回答") {
                Task { await store.submit(.answer(card, selected, custom), transaction: transaction) }
            }
        }.disabled(store.busy)
            .onChange(of: selected) { transaction = UUID().uuidString }
            .onChange(of: custom) { transaction = UUID().uuidString }
    }
}
