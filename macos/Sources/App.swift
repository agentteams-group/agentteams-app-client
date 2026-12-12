import SwiftUI
import ATCore

#if !SNAPSHOT
@main struct AgentTeamsApp: App {
    @State private var workspace = Workspace(restore:!CommandLine.arguments.contains("--login-local-stdin"))
    var body: some Scene {
        Window("AgentTeams", id:"main") {
            RootView(store:workspace)
                .frame(minWidth:800,minHeight:540)
                .task(id:workspace.session?.id) {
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
    static let ink = Color(rgb:0x22252a)
    static let canvas = Color(nsColor:NSColor(name:nil) { mode in
        mode.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua ? NSColor(Color(rgb:0x1b1d22)) : NSColor(Color(rgb:0xf1f2f4))
    })
    static let surface = Color(nsColor:NSColor(name:nil) { mode in
        mode.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua ? NSColor(Color(rgb:0x22252b)) : .white
    })
    static let chosen = Color(nsColor:NSColor(name:nil) { mode in
        mode.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua ? NSColor(Color(rgb:0x34373e)) : NSColor(Color(rgb:0xeceef1))
    })
}

struct Primary: ButtonStyle {
    @Environment(\.isEnabled) var enabled
    @Environment(\.controlSize) var size
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size:13,weight:.medium))
            .foregroundStyle(enabled ? Color.ink : Color.secondary)
            .padding(.horizontal,size == .small ? 10 : 13).frame(minHeight:size == .small ? 26 : 32)
            .background(enabled ? (configuration.isPressed ? Color(rgb:0xcee36e) : .lime) : .chosen,
                        in:RoundedRectangle(cornerRadius:8))
    }
}

struct Brand: View {
    var body: some View {
        HStack(spacing:10) {
            Image(systemName:"point.3.connected.trianglepath.dotted")
                .font(.system(size:18)).frame(width:32,height:32).foregroundStyle(Color.ink)
                .background(Color.lime,in:RoundedRectangle(cornerRadius:10))
            Text("AgentTeams").font(.system(size:15,weight:.medium)).lineLimit(1).minimumScaleFactor(0.85)
        }
    }
}

struct RootView: View {
    @Bindable var store: Workspace
    @State private var compact = false
    var body: some View {
        Group {
            if let s = store.session {
                HStack(spacing:0) {
                    sidebar(s)
                    Divider()
                    if store.section == .work {
                        Workbench(store:store)
                    } else {
                        let conversations = store.conversations.filter { $0.assistant == (store.section == .assistant) }
                        let row = conversations.first { $0.id == store.selected }
                        if !compact || row == nil {
                            RoomList(store:store, rooms:conversations).frame(width:242)
                            Divider()
                        }
                        if let room = store.room,let row {
                            Timeline(store:store,room:room,row:row,compact:compact).id(room.id)
                        } else {
                            ContentUnavailableView("选择会话",systemImage:"bubble.left.and.bubble.right",
                                description:Text(store.matrix.nextBatch == nil ? "正在同步…" : "从左侧打开一个已加入的会话"))
                        }
                    }
                }.onChange(of:store.section) { _,_ in store.selectInitial() }
            } else { Login(store:store) }
        }
        .font(.system(size:14)).frame(maxWidth:.infinity,maxHeight:.infinity)
        .onGeometryChange(for:Bool.self) { $0.size.width < 920 } action: { compact = $0 }
        .background(Color.surface)
        .sheet(item:$store.preview) { file in FilePreview(store:store,file:file) }
        .alert("操作未完成",isPresented:Binding(get:{store.error != nil},set:{if !$0 { store.error = nil }})) {
            Button("知道了") { store.error = nil }
        } message: { Text(store.error ?? "") }
    }

    func sidebar(_ session: AccountSession) -> some View {
        VStack(alignment:.leading,spacing:6) {
            Brand().padding(.horizontal,4).padding(.vertical,19)
            ForEach(SectionID.allCases,id:\.self) { item in
                Button {
                    store.switchSection(item)
                } label: {
                    HStack(spacing:11) {
                        Image(systemName:item.symbol).frame(width:19)
                        Text(item.rawValue)
                        Spacer()
                        if item == .teams && !store.visibleInvites.isEmpty {
                            Text("\(store.visibleInvites.count)").font(.caption)
                        }
                    }.padding(.horizontal,12).frame(height:41)
                    .background(store.section == item ? Color.chosen : .clear,in:RoundedRectangle(cornerRadius:9))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            Spacer()
            if let warning = store.syncError ?? store.resourceError {
                Button { store.error = warning } label: {
                    Label(store.syncError == nil ? "部分内容未加载" : "正在重新连接",systemImage:"exclamationmark.circle")
                }.buttonStyle(.plain).font(.caption).foregroundStyle(.orange).help(warning)
            }
            Divider()
            HStack(spacing:6) {
                if let name = store.profile?.name {
                    Avatar(store:store,name:name,pictures:[Portrait(kind:"human",name:name)],size:24)
                }
                Menu {
                    Text(session.userID)
                    Text(session.matrix.base.absoluteString)
                    Text(session.controller.base.absoluteString)
                    Button("刷新数据") { Task { await store.refresh(session) } }
                    Button("退出登录",role:.destructive) { Task { await store.logout() } }
                } label: {
                    Text(store.profile?.name ?? "账号与连接").lineLimit(1)
                }.menuStyle(.borderlessButton)
            }.padding(7)
        }.padding(12).frame(width:176).background(Color.canvas.opacity(0.55))
    }
}

struct Login: View {
    @Bindable var store: Workspace
    @AppStorage("matrixAddress") private var matrix = "http://127.0.0.1:18080"
    @AppStorage("controllerAddress") private var controller = ""
    @State private var name = ""
    @State private var password = ""
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Brand().padding(.bottom,15)
            Text("登录工作区").font(.system(size:24,weight:.semibold))
            field("Matrix 地址",placeholder:"https://matrix.example.com",value:$matrix)
            field("Controller 地址",placeholder:"默认与 Matrix 相同",value:$controller)
            field("账号",placeholder:"用户名或 Matrix ID",value:$name)
            VStack(alignment:.leading,spacing:6) {
                Text("密码").font(.subheadline).foregroundStyle(.secondary)
                SecureField("密码",text:$password)
            }
            Button {
                Task {
                    await store.login(matrix:matrix,controller:controller.isEmpty ? matrix : controller,user:name,password:password)
                    password = ""
                }
            } label: { Text(store.loading ? "正在登录…" : "登录").frame(maxWidth:.infinity) }
            .buttonStyle(Primary()).keyboardShortcut(.defaultAction)
            .disabled(matrix.isEmpty || name.isEmpty || password.isEmpty || store.loading)
        }.textFieldStyle(.roundedBorder).controlSize(.large).frame(width:340).padding(24)
    }
    func field(_ label:String,placeholder:String,value:Binding<String>) -> some View {
        VStack(alignment:.leading,spacing:6) {
            Text(label).font(.subheadline).foregroundStyle(.secondary)
            TextField(placeholder,text:value)
        }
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
    var onSelect: (() -> Void)?
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text(store.section.rawValue).font(.system(size:18,weight:.medium))
                Spacer()
                InboxButton(store:store,rooms:rooms,aggregate:true,onSelect:onSelect)
            }.padding(.top,20).padding(.horizontal,16)
            TextField("搜索会话",text:$store.search).textFieldStyle(.roundedBorder).padding(.horizontal,12)
            ScrollView {
                LazyVStack(alignment:.leading,spacing:3) {
                    if store.section == .teams {
                        ForEach(store.visibleInvites,id:\.self) { id in
                            invitation(id)
                        }
                    }
                    let filtered = rooms.filter { store.search.isEmpty || $0.title.localizedCaseInsensitiveContains(store.search) }
                    let groups = Dictionary(grouping:filtered) { $0.subtitle.components(separatedBy:" · ").first ?? "协作房间" }
                    ForEach(["平台助手","团队助手","团队群聊","任务协作","协作房间"],id:\.self) { group in
                        if let items = groups[group] {
                            Text(group).font(.system(size:12)).foregroundStyle(.secondary).padding(.horizontal,8).padding(.top,9)
                            ForEach(items) { item in roomButton(item) }
                        }
                    }
                    if filtered.isEmpty { Text(store.matrix.nextBatch == nil ? "同步中…" : "暂无匹配会话").foregroundStyle(.secondary).padding() }
                }.padding(.horizontal,8)
            }
        }
    }
    @ViewBuilder func roomButton(_ item: Conversation) -> some View {
        if let room = store.matrix.rooms[item.id] {
            let recent = store.feeds[item.id]?.bubbles.filter { !$0.message.processOnly && $0.message.content["com.agentteams.execution"] == nil }
                .max { $0.message.timestamp < $1.message.timestamp }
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
                                    .font(.system(size:11)).foregroundStyle(.secondary).fixedSize()
                            }
                        }
                        HStack(spacing:4) {
                            if !room.encrypted {
                                if unread.contains(where:{ $0.reminder != nil }) { Image(systemName:"bell.fill").accessibilityLabel("未读提醒") }
                                if unread.contains(where:\.isMention) { Text("@你") }
                                else if room.highlights > 0 { Image(systemName:"bell.badge").accessibilityLabel("有重点通知") }
                            }
                            Text(room.encrypted ? "加密房间" : recent?.text ?? item.subtitle).lineLimit(1)
                        }.font(.system(size:12)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength:2)
                    if room.unread > 0 {
                        Text(room.unread > 99 ? "99+" : "\(room.unread)").font(.caption).padding(5)
                            .foregroundStyle(Color.ink).background(Color.lime,in:Capsule())
                            .accessibilityLabel("\(room.unread) 条未读")
                    }
                }.padding(9).frame(height:60)
                .background(store.selected == item.id ? Color.chosen : .clear,in:RoundedRectangle(cornerRadius:10))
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
                    Button("拒绝") { Task { await store.perform { try await store.api.rejectInvite($0,room:id) } } }
                }
            }
        }.padding(9)
    }
}
