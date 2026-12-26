import SwiftUI
import ATCore

#if !SNAPSHOT
@main struct AgentTeamsApp: App {
    @State private var workspace = Workspace(restore:!CommandLine.arguments.contains("--login-local-stdin"))
    var body: some Scene {
        Window("AgentTeams", id:"main") {
            RootView(store:workspace)
                .frame(minWidth:800,minHeight:540)
                .task(id:[workspace.session?.id,workspace.cacheEpoch,workspace.syncRetry]) {
                    if let s = workspace.session { await workspace.connect(s) }
                }
                .task {
                    guard CommandLine.arguments.contains("--login-local-stdin"), workspace.session == nil,
                          isatty(STDIN_FILENO) == 0, let user = readLine(), let password = readLine() else { return }
                    let address = "http://127.0.0.1:18080"
                    await workspace.login(matrix:address,controller:address,user:user,password:password)
                    print(workspace.session == nil ? "Local sign-in failed" : "Local sign-in succeeded")
                    fflush(stdout)
                }
                .onChange(of:workspace.matrix.nextBatch) { previous, next in
                    guard previous == nil, next != nil else { return }
                    print("Matrix connected: \(workspace.matrix.rooms.count) joined rooms")
                    fflush(stdout)
                }
                .onAppear { NSApp.activate(ignoringOtherApps:true) }
        }
        .defaultSize(width:1160,height:780)
        .commands {
            CommandMenu("工作区") {
                ForEach(Array(SectionID.allCases.enumerated()),id:\.offset) { i, area in
                    Button(area.rawValue) { workspace.switchSection(area) }
                        .keyboardShortcut(KeyEquivalent(Character(String(i+1))),modifiers:.command)
                }
                Divider()
                Button("刷新") { if let s = workspace.session { Task { await workspace.refresh(s) } } }
                    .keyboardShortcut("r")
            }
        }
    }
}

#endif
extension Color {
    init(rgb: Int) {
        self.init(.sRGB, red:Double(rgb >> 16)/255, green:Double(rgb >> 8 & 255)/255, blue:Double(rgb & 255)/255)
    }
    static let lime = Color(rgb:0xdaee7b)
    static let actionPrimary = Color(rgb:0x1bc67b)
    static let actionPrimaryPressed = Color(rgb:0x16a868)
    static let actionPrimaryInk = Color(rgb:0x092b20)
    static let tabIndicator = adaptive(0x098554,0x1bc67b)
    static let ink = Color(rgb:0x22252a)
    static func adaptive(_ light:Int,_ dark:Int) -> Color {
        Color(nsColor:NSColor(name:nil) { mode in
            NSColor(Color(rgb:mode.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua ? dark : light))
        })
    }
    static let muted = adaptive(0x5e646d,0xa5aab4)
    static let pendingTool = adaptive(0x87510b,0xf6c36b)
    static let danger = adaptive(0xac0216,0xff696d)
    static let running = adaptive(0x007833,0x62e89a)
    static let success = running
    static let canvas = Color(nsColor:NSColor(name:nil) { mode in
        mode.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua ? NSColor(Color(rgb:0x1b1d22)) : NSColor(Color(rgb:0xf1f2f4))
    })
    static let surface = Color(nsColor:NSColor(name:nil) { mode in
        mode.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua ? NSColor(Color(rgb:0x22252b)) : .white
    })
    static let chosen = Color(nsColor:NSColor(name:nil) { mode in
        mode.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua ? NSColor(Color(rgb:0x2d3037)) : NSColor(Color(rgb:0xeceef1))
    })
}

struct Primary: ButtonStyle {
    @Environment(\.isEnabled) var enabled
    @Environment(\.controlSize) var size
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size:13,weight:.medium))
            .foregroundStyle(enabled ? Color.actionPrimaryInk : Color.muted)
            .padding(.horizontal,size == .small ? 8 : 10).frame(minHeight:size == .small ? 26 : 28)
            .background(enabled ? (configuration.isPressed ? Color.actionPrimaryPressed : .actionPrimary) : .chosen,
                        in:RoundedRectangle(cornerRadius:6))
    }
}

struct Brand: View {
    var narrow = false
    private static let logo = Bundle.main.url(forResource:"AgentTeamsBrand",withExtension:"png").flatMap { NSImage(contentsOf:$0) }

    var body: some View {
        HStack(spacing:10) {
            if let logo = Self.logo {
                Image(nsImage:logo).resizable().scaledToFit().frame(width:32,height:32).accessibilityHidden(true)
            }
            if !narrow { Text("AgentTeams").font(.system(size:15,weight:.medium)).lineLimit(1).minimumScaleFactor(0.85) }
        }
    }
}

struct RootView: View {
    @Bindable var store: Workspace
    private enum Layout { case compact, narrow, regular }
    @State private var layout = Layout.regular
    @State private var listHidden = false
    @State private var assistantOpen = true
    @State private var navigating = false
    @State private var editingAvatar = false
    @State private var editingTimezone = false
    @State private var continuousVoice = false
    @Environment(\.scenePhase) private var voicePhase
    private var assistants:Bool { store.section == .assistant }
    private var narrow:Bool { !assistants && layout != .regular }
    private var compact:Bool { layout == .compact }
    var body: some View {
        Group {
            if let s = store.session {
                HStack(spacing:0) {
                    let conversations = store.section == .work || store.section == .home ? [] : store.conversations.filter { $0.assistant == assistants }
                    if store.focusedTask == nil || store.taskNavigationExpanded {
                        sidebar(s,rooms:conversations)
                        Divider()
                    }
                    if let context = store.taskWorkspace, let room = store.room, context.room == room.id,
                       !room.encrypted, let row = conversations.first(where:{ $0.id == room.id }) {
                        TaskWorkspaceView(store:store,context:context,room:room,row:row).id([context.item.id,context.kind.rawValue])
                    } else if store.section == .home {
                        DesktopHome(store:store).id(s.id)
                    } else if store.section == .work {
                        Workbench(store:store)
                    } else {
                        let row = conversations.first { $0.id == store.selected }
                        if !assistants && ((!compact && !listHidden) || row == nil) {
                            RoomList(store:store, rooms:conversations).frame(width:242)
                            Divider()
                        }
                        if let room = store.room,let row {
                            Timeline(store:store,room:room,row:row,compact:compact,listHidden:$listHidden).id(room.id)
                        } else {
                            ContentUnavailableView("选择会话",systemImage:"bubble.left.and.bubble.right",
                                description:Text(store.matrix.nextBatch == nil ? "正在同步…" : "从左侧打开一个已加入的会话"))
                        }
                    }
                }.onChange(of:store.focusedTask) { _,_ in store.taskNavigationExpanded = false }
                .onChange(of:store.section) { _,area in
                    if area == .assistant { assistantOpen = true }
                    store.selectInitial()
                }
            } else { Login(store:store) }
        }
        .font(.system(size:14)).frame(maxWidth:.infinity,maxHeight:.infinity)
        .onGeometryChange(for:Layout.self) { view in
            view.size.width < 906 ? .compact : view.size.width < 1030 ? .narrow : .regular
        } action: { layout = $0 }
        .background(Color.surface)
        .overlay {
            if !navigating, store.session != nil {
                DesktopVoiceDock { continuous in
                    continuousVoice = continuous
                    navigating = true
                }
            }
            if navigating, let signed = store.signed, store.listeningHere,
               store.listeningRoom == nil || voicePhase == .active {
                NavigationBubble(store:store,signed:signed,presented:$navigating,continuous:continuousVoice)
                    .id([signed.account.id.uuidString,store.listeningRoom ?? ""])
            }
        }
        .onChange(of:store.listeningRoom) { _,room in
            continuousVoice = room != nil
            navigating = room != nil
        }
        .onChange(of:navigating) { _,active in
            if !active { store.listeningRoom = nil }
        }
        .onChange(of:store.session?.id) { _,_ in navigating = false; store.listeningRoom = nil }
        .sheet(isPresented:$store.showArchivedChats) { TopicBrowser(store:store,parent:nil) }
        .sheet(item:$store.voiceTopicParent) { TopicBrowser(store:store,parent:$0) }
        .sheet(isPresented:$store.showAccountInfo) {
            if let session = store.session {
                VStack(alignment:.leading,spacing:14) {
                    Text("账号与连接").font(.headline)
                    LabeledContent("账号",value:session.userID)
                    LabeledContent("Matrix",value:session.matrix.base.absoluteString)
                    LabeledContent("Controller",value:session.controller.base.absoluteString)
                    Button("完成") { store.showAccountInfo = false }.keyboardShortcut(.defaultAction)
                }.textSelection(.enabled).padding(24).frame(minWidth:400)
            }
        }
        .sheet(isPresented: $editingTimezone) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Agent 回复时区").font(.headline)
                if let session = store.session {
                    ReportingTimezoneView(api: store.api, session: session).id(session.id)
                }
                Button("关闭") { editingTimezone = false }.keyboardShortcut(.cancelAction)
            }.padding(24).frame(width: 400)
        }
        .sheet(isPresented:$editingAvatar) {
            if let login = store.signed,let name = store.profile?.name {
                if let library = store.avatarLibrary {
                    AvatarEditor(library:library,name:name) {
                        Avatar(store:store,name:name,pictures:[store.accountPortrait],size:78)
                    } connection: {
                        DashboardSignIn(store:store,account:login.account)
                    } updated: { _ in
                        guard login.account.id == store.session?.id else { return }
                        store.portraits.clear()
                        store.portraitRevision = UUID()
                    }.frame(width:440,height:650)
                } else {
                    ProgressView().onAppear {
                        store.avatarLibrary = AvatarLibrary(api:store.api,session:login.account,cookie:login.cookie)
                    }
                }
            }
        }
        .sheet(item:$store.preview) { file in FilePreview(store:store,file:file) }
        .alert("操作未完成",isPresented:Binding(get:{store.error != nil},set:{if !$0 { store.error = nil }})) {
            Button("知道了") { store.error = nil }
        } message: { Text(store.error ?? "") }
    }

    func sidebar(_ session: AccountSession,rooms:[Conversation]) -> some View {
        VStack(alignment:narrow ? .center : .leading,spacing:4) {
            Brand(narrow:narrow).padding(.horizontal,4).frame(height:46)
            ForEach(SectionID.allCases,id:\.self) { item in
                Button {
                    if item == .assistant && assistants { assistantOpen.toggle() }
                    else { store.switchSection(item) }
                } label: {
                    HStack(spacing:11) {
                        Image(systemName:item.symbol).frame(width:19)
                        if !narrow { Text(item.rawValue); Spacer() }
                        if item == .assistant && assistants {
                            Image(systemName:assistantOpen ? "chevron.down" : "chevron.right")
                                .font(.system(size:11)).foregroundStyle(Color.muted)
                        }
                        if !narrow && item == .teams && !store.visibleInvites.isEmpty {
                            Text("\(store.visibleInvites.count)").font(.caption)
                        }
                    }.padding(.horizontal,10).frame(height:36)
                    .overlay(alignment:.topTrailing) {
                        if narrow && item == .teams && !store.visibleInvites.isEmpty {
                            Circle().fill(Color.pendingTool).frame(width:6,height:6)
                        }
                    }
                    .foregroundStyle(store.section == item ? Color.primary : .muted)
                    .background(store.section == item ? Color.chosen : .clear,in:RoundedRectangle(cornerRadius:9))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).help(item == .assistant && assistants ? (assistantOpen ? "收起助手列表" : "展开助手列表") : item.rawValue)
                    .accessibilityLabel(item.rawValue)
                    .accessibilityValue(item == .assistant && assistants ? (assistantOpen ? "已展开" : "已收起") : "")
                    .accessibilityAddTraits(store.section == item ? .isSelected : [])
                if item == .assistant && assistants && assistantOpen {
                    RoomList(store:store,rooms:rooms,embedded:true).padding(.vertical,3)
                    Divider().padding(.vertical,3)
                }
            }
            Spacer()
            if store.syncError != nil {
                Button { store.syncRetry = UUID() } label: {
                    HStack {
                        Image(systemName:"wifi.exclamationmark")
                        if !narrow { Text("正在重新连接…") }
                    }
                }.buttonStyle(.plain).font(.caption).foregroundStyle(Color.muted)
                    .help("立即重试").accessibilityLabel("正在重新连接，立即重试")
            } else if let warning = store.resourceError {
                Button { store.error = warning } label: {
                    HStack {
                        Image(systemName:"exclamationmark.circle")
                        if !narrow { Text("部分内容未加载") }
                    }
                }.buttonStyle(.plain).font(.caption).foregroundStyle(Color.pendingTool).help(warning).accessibilityLabel(warning)
            }
            Divider()
            let layout = narrow ? AnyLayout(VStackLayout(spacing:10)) : AnyLayout(HStackLayout(spacing:6))
            layout {
                if narrow { InboxButton(store:store) }
                Menu {
                    Text(session.userID)
                    Text(session.matrix.base.absoluteString)
                    Text(session.controller.base.absoluteString)
                    Button("Agent 回复时区") { editingTimezone = true }
                    Button("更换头像") { editingAvatar = true }.disabled(store.profile == nil)
                    Button("刷新数据") { Task { await store.refresh(session) } }
                    Button("清除消息缓存") { Task { await store.clearMessageCache() } }
                    Button("退出登录",role:.destructive) { Task { await store.logout() } }
                } label: {
                    HStack(spacing:6) {
                        Avatar(store:store,name:store.accountPortrait.name,pictures:[store.accountPortrait],size:26)
                        if !narrow { Text(store.profile?.name ?? "账号与连接").lineLimit(1) }
                    }
                }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel(store.profile?.name ?? "账号与连接")
                if !narrow {
                    Spacer(minLength:0)
                    InboxButton(store:store)
                }
            }.padding(narrow ? 0 : 7)
        }.padding(9).frame(width:assistants && assistantOpen ? (compact ? 222 : 248) : narrow ? 60 : 160).background(Color.canvas.opacity(0.55))
    }
}

struct Login: View {
    @Bindable var store: Workspace
    @AppStorage("matrixAddress") private var address = "http://127.0.0.1:18080"
    @State private var name = ""
    @State private var password = ""
    @State private var showAddressHelp = false
    private static let night = Bundle.main.url(forResource:"WorkspaceNight",withExtension:"webp").flatMap { NSImage(contentsOf:$0) }

    var body: some View {
        GeometryReader { area in
            let compact = area.size.height < 640
            let wide = area.size.width >= 1000
            VStack(spacing:0) {
                Brand().foregroundStyle(.white)
                    .frame(maxWidth:.infinity,alignment:.leading)
                    .padding(.vertical,compact ? 10 : 20)
                Color.white.opacity(0.15).frame(height:1)
                HStack(spacing:wide ? 48 : 24) {
                    VStack(alignment:.leading,spacing:0) {
                        Text(verbatim:"随时随地，连接你的")
                        Text(verbatim:"7×24 Agent助手团队").foregroundStyle(Color.actionPrimary)
                        Text("人与Agent团队，协作进化")
                            .font(.system(size:wide ? 20 : 16))
                            .foregroundStyle(Color(rgb:0xd4e2e4)).padding(.top,20)
                    }
                    .font(.system(size:wide ? 44 : 32,weight:.semibold))
                    .foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8)
                    .frame(maxWidth:.infinity,alignment:.leading)
                    form(spacing:compact ? 10 : 14)
                        .background {
                            RoundedRectangle(cornerRadius:16).fill(.white)
                                .shadow(color:.black.opacity(0.22),radius:20,y:8)
                        }
                }
                .frame(maxWidth:wide ? 920 : 704)
                .frame(maxHeight:.infinity)
                .padding(.bottom,compact ? 14 : 28)
            }
            .padding(.horizontal,wide ? 52 : 28)
            .frame(maxWidth:1280)
            .frame(maxWidth:.infinity)
        }
        .background {
            if let night = Self.night {
                Image(nsImage:night).resizable().scaledToFill()
                    .overlay(LinearGradient(colors:[Color(rgb:0x08111c).opacity(0.7),Color(rgb:0x08111c).opacity(0.18)],
                                            startPoint:.topLeading,endPoint:.trailing))
                    .accessibilityHidden(true)
            }
        }
        .background(Color(rgb:0x101e26)).clipped()
        .alert("地址说明",isPresented:$showAddressHelp) {
            Button("知道了",role:.cancel) {}
        } message: {
            Text("填写 AgentTeams 部署地址，包含 HTTP 或 HTTPS。")
        }
    }

    private func form(spacing:CGFloat) -> some View {
        VStack(alignment:.leading,spacing:spacing) {
            VStack(alignment:.leading,spacing:6) {
                HStack(spacing:6) {
                    Text("地址")
                    Button { showAddressHelp = true } label: { Image(systemName:"info.circle") }
                        .buttonStyle(.plain).foregroundStyle(Color.muted).accessibilityLabel("地址说明")
                }
                TextField("https://at.example.com",text:$address).accessibilityLabel("地址").loginInput()
                if (try? ServerAddress(address))?.usesUnencryptedHTTP == true {
                    Text("HTTP 连接未加密，建议仅在可信局域网内使用。其他网络请使用 HTTPS。")
                        .font(.footnote).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
                }
            }
            field("账号",placeholder:"用户名或完整 Matrix ID",value:$name)
            VStack(alignment:.leading,spacing:6) {
                Text("密码")
                SecureField("密码",text:$password).loginInput()
            }
            let disabled = address.isEmpty || name.isEmpty || password.isEmpty || store.loading
            Button {
                Task {
                    await store.login(matrix:address,controller:address,user:name,password:password,confirmTrust:confirmTrust)
                    password = ""
                }
            } label: {
                Text(store.loading ? "正在进入…" : "进入工作区")
                    .font(.system(size:15,weight:.medium))
                    .frame(maxWidth:.infinity,minHeight:46)
                    .foregroundStyle(disabled ? Color.muted : Color.actionPrimaryInk)
                    .background(disabled ? Color.canvas : Color.actionPrimary,in:RoundedRectangle(cornerRadius:10))
            }
            .buttonStyle(.plain).keyboardShortcut(.defaultAction).disabled(disabled)
        }
        .font(.system(size:14,weight:.medium)).foregroundStyle(Color.ink)
        .frame(width:348).padding(20).environment(\.colorScheme,.light)
    }

    @MainActor private func confirmTrust(_ prompt:LocalTrustPrompt) async -> Bool {
        guard let window = NSApp.mainWindow else { return false }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = prompt.changed ? "此实例的根证书已更换" : "信任此 AgentTeams 实例？"
        alert.informativeText = """
        \(prompt.address)
        AgentTeams Local Root CA

        请与部署主机 Dashboard 中的根证书指纹核对。信任仅在此 App 中生效。
        """
        let fingerprint = NSTextField(wrappingLabelWithString:"SHA-256\n\(prompt.fingerprint)")
        fingerprint.font = .monospacedSystemFont(ofSize:12,weight:.regular)
        fingerprint.isSelectable = true
        fingerprint.lineBreakMode = .byCharWrapping
        fingerprint.preferredMaxLayoutWidth = 320
        fingerprint.frame.size = fingerprint.fittingSize
        alert.accessoryView = fingerprint
        alert.addButton(withTitle:"信任并登录").keyEquivalent = ""
        alert.addButton(withTitle:"取消").keyEquivalent = "\u{1b}"
        return await alert.beginSheetModal(for:window) == .alertFirstButtonReturn
    }

    private func field(_ label:String,placeholder:String,value:Binding<String>) -> some View {
        VStack(alignment:.leading,spacing:6) {
            Text(label)
            TextField(placeholder,text:value).accessibilityLabel(label).loginInput()
        }
    }
}

private extension View {
    func loginInput() -> some View {
        textFieldStyle(.plain).font(.system(size:15))
            .padding(.horizontal,12).frame(minHeight:44)
            .background(Color.canvas,in:RoundedRectangle(cornerRadius:10))
    }
}

struct ReturnButton: View {
    let store: Workspace
    var body: some View {
        if store.canGoBack {
            Button("返回",systemImage:"chevron.left") { store.goBack() }
                .labelStyle(.iconOnly).buttonStyle(.plain).keyboardShortcut("[")
                .help("返回上一页 ⌘[")
        }
    }
}

struct RoomList: View {
    @Bindable var store: Workspace
    let rooms: [Conversation]
    var embedded = false
    @State private var listHeight:CGFloat?
    var onSelect: (() -> Void)?
    var body: some View {
        let listed = store.listedRooms(rooms)
        VStack(alignment:.leading,spacing:embedded ? 3 : 12) {
            HStack {
                if embedded {
                    TextField("搜索助手",text:$store.search).textFieldStyle(.roundedBorder)
                    TopicBrowserButton(store:store, parent:nil)
                } else {
                    Text(store.section.rawValue).font(.system(size:18,weight:.medium))
                    Spacer()
                }
            }.padding(.top,embedded ? 2 : 14).padding(.horizontal,embedded ? 4 : 16)
            if !embedded {
                TextField("搜索会话",text:$store.search).textFieldStyle(.roundedBorder).padding(.horizontal,12)
            }
            ScrollView {
                LazyVStack(alignment:.leading,spacing:3) {
                    if store.section == .teams {
                        ForEach(store.visibleInvites,id:\.self) { id in
                            invitation(id)
                        }
                    }
                    let filtered = listed.filter { store.search.isEmpty || $0.title.localizedCaseInsensitiveContains(store.search) }
                    let groups = Dictionary(grouping:filtered) { $0.subtitle.components(separatedBy:" · ").first ?? "协作房间" }
                    ForEach(["平台助手","团队助手","团队群聊"],id:\.self) { group in
                        if let items = groups[group] {
                            Text(group).font(.system(size:12)).foregroundStyle(Color.muted).padding(.horizontal,8).padding(.top,9)
                            ForEach(items) { item in
                                HStack(spacing:0) {
                                    roomButton(item)
                                    if item.assistant { TopicBrowserButton(store:store,parent:item) }
                                }
                            }
                        }
                    }
                    if filtered.isEmpty { Text(store.matrix.nextBatch == nil ? "同步中…" : "暂无匹配会话").foregroundStyle(Color.muted).padding() }
                }.padding(.horizontal,embedded ? 0 : 8)
                    .onGeometryChange(for:CGFloat.self) { $0.size.height } action: { if embedded { listHeight = $0 } }
            }.frame(maxHeight:embedded ? listHeight : .infinity)
        }
    }
    @ViewBuilder func roomButton(_ item: Conversation) -> some View {
        if let room = store.matrix.rooms[item.id] {
            let recent = store.feeds[item.id]?.bubbles.filter { !$0.message.processOnly && $0.message.content["com.agentteams.execution"] == nil }
                .max { $0.message.timestamp < $1.message.timestamp }
            let preview = recent.map { message in
                let firstLine = String(message.text.prefix { !$0.isNewline })
                return MarkdownHeading(firstLine)?.text ?? message.text
            }
            let unread = store.feeds[item.id]?.unreadNotices(for:store.user,after:store.markers[item.id],in:room) ?? []
            Button { store.selected = item.id; onSelect?() } label: {
                HStack(spacing:9) {
                    Avatar(store:store,name:item.title,pictures:store.pictures(room))
                    VStack(alignment:.leading,spacing:4) {
                        HStack(spacing:3) {
                            Text(item.title).lineLimit(1).fontWeight(.medium)
                            Spacer(minLength:0)
                            if let recent {
                                let date = Date(timeIntervalSince1970:recent.message.timestamp/1000)
                                Text(Calendar.current.isDateInToday(date) ? date.formatted(.dateTime.hour().minute()) : date.formatted(.dateTime.month(.twoDigits).day()))
                                    .font(.system(size:11)).foregroundStyle(Color.muted).fixedSize()
                            }
                        }
                        HStack(spacing:4) {
                            if !room.encrypted {
                                if unread.contains(where:{ $0.reminder != nil }) { Image(systemName:"bell.fill").accessibilityLabel("未读提醒") }
                                if unread.contains(where:\.isMention) { Text("@你") }
                            }
                            Text(room.encrypted ? "加密房间" : preview ?? item.subtitle).lineLimit(1)
                            Spacer(minLength:0)
                            if room.unread > 0 {
                                Text(room.unread > 99 ? "99+" : "\(room.unread)").font(.system(size:11))
                                    .padding(.horizontal,5).frame(minWidth:17,minHeight:17).fixedSize()
                                    .foregroundStyle(Color.ink).background(Color.actionPrimary,in:Capsule())
                                    .accessibilityLabel("\(room.unread) 条未读")
                            }
                        }.font(.system(size:12)).foregroundStyle(Color.muted)
                    }
                }.padding(.horizontal,9).frame(height:52)
                .background(store.selected == item.id ? (embedded ? Color.surface : Color.chosen) : .clear,in:RoundedRectangle(cornerRadius:10))
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }
    func invitation(_ id:String) -> some View {
        let name = store.matrix.invites[id] ?? "房间邀请"
        return HStack(alignment:.top,spacing:9) {
            Avatar(store:store,name:name == id ? "邀" : name,pictures:store.invitationPictures[id].map { [$0] } ?? [])
            VStack(alignment:.leading) {
                Text(name).lineLimit(2)
                if let sender = store.inviters[id] { Text("邀请人 · " + sender).lineLimit(1).font(.caption).help(sender) }
                HStack {
                    Button("接受") { Task { await store.perform { try await store.api.join($0,room:id) } } }
                        .buttonStyle(Primary())
                    Button("拒绝") { Task { await store.perform { try await store.api.rejectInvite($0,room:id) } } }
                }
            }
        }.padding(9)
    }
}
