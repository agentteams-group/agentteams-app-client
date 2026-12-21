import SwiftUI
import ATCore

enum ConversationShelf: String, Identifiable {
    case tasks = "会话任务", files = "会话文件"
    var id: Self { self }
}

struct RailPlacement<Content: View>: View {
    let height: CGFloat
    @ViewBuilder let content: (CGSize, CGFloat) -> Content
    @AppStorage("navigation.railPosition") private var position = 0.5
    @GestureState private var drag: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let travel = max(0, geo.size.height - height - 12)
            let top = 6 + min(travel, max(0, position * travel + drag))
            content(geo.size,top)
                .highPriorityGesture(DragGesture(coordinateSpace:.global).updating($drag) { value,offset,_ in
                    offset = value.translation.height
                }.onEnded { value in
                    if travel > 0 { position = min(1,max(0,position + value.translation.height / travel)) }
                })
                .frame(maxWidth:.infinity,alignment:.trailing).offset(y:top)
        }
    }
}

struct NavigationRail<Actions: View>: View {
    @Binding var collapsed: Bool
    let height: CGFloat
    var unread = false
    var pulse = 0
    let identifier: String
    @ViewBuilder var actions: Actions
    #if os(iOS)
    @Environment(VoiceRailState.self) private var voice: VoiceRailState?
    #endif
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing:0) {
            if !collapsed {
                actions.transition(reduceMotion ? .identity : .offset(x:44).combined(with:.opacity))
            }
            Button {
                #if os(iOS)
                if !collapsed { voice?.expanded = false }
                #endif
                withAnimation(reduceMotion ? nil : .easeInOut(duration:0.18)) { collapsed.toggle() }
            } label: {
                Image(systemName:collapsed ? "chevron.left" : "chevron.right")
                    .font(.system(size:13,weight:.semibold)).foregroundStyle(Color.muted)
                    .symbolEffect(.bounce,options:.nonRepeating,value:collapsed && !reduceMotion ? pulse : 0)
                    .overlay(alignment:.topTrailing) {
                        if collapsed && unread {
                            Circle().fill(Color.danger).frame(width:8,height:8)
                                .overlay(Circle().stroke(Color.surface,lineWidth:1)).offset(x:4,y:-6)
                        }
                    }
                    #if os(iOS)
                    .overlay(alignment:.bottomTrailing) {
                        if collapsed, let voice {
                            Circle().fill(voice.paused ? Color.waiting : Color.rgb(0x19B85C))
                                .frame(width:7,height:7).offset(x:4,y:7)
                        }
                    }
                    #endif
                    .offset(x:collapsed ? 10 : 0)
                    .frame(width:44,height:44).contentShape(Rectangle())
            }
            .accessibilityLabel(collapsed ? "展开右侧工具栏" : "收起右侧工具栏")
            .accessibilityValue(collapsed && unread ? "任务有新进展" : "")
            #if os(iOS)
            .accessibilityHint(collapsed && voice != nil ? (voice?.paused == true ? "持续语音已暂停" : "持续语音中，展开可控制") : "")
            #endif
            .accessibilityIdentifier(identifier)
        }
        .font(.system(size:16,weight:.medium)).foregroundStyle(Color.ink).buttonStyle(.plain)
        .background {
            let shape = UnevenRoundedRectangle(topLeadingRadius:20,bottomLeadingRadius:20,
                                               bottomTrailingRadius:collapsed ? 0 : 20,topTrailingRadius:collapsed ? 0 : 20)
            shape.fill(.regularMaterial).overlay(shape.strokeBorder(Color.line))
                .shadow(color:.black.opacity(0.08),radius:4,y:2)
                .padding(.leading,collapsed ? 20 : 3).padding(.trailing,collapsed ? 0 : 3).padding(.vertical,3)
        }
        .frame(height:height,alignment:.bottom)
    }
}

struct ConversationTools: View {
    let unread: Bool
    let creations: [TaskActivity.Creation]
    let active: Bool
    var voiceNavigation: (() -> Void)? = nil
    let open: (ConversationShelf) -> Void
    @State private var activity = TaskActivity()
    @State private var notice = [TaskActivity.Creation]()
    @State private var arrived = false
    @State private var launched = Date()
    @State private var pulse = 0
    private let duration = 0.52
    @AppStorage("navigation.toolsCollapsed") private var collapsed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func icon(_ name: String, target: Bool = false) -> some View {
        let badge = target && unread && (notice.isEmpty || arrived)
        return Image(systemName:name)
            .symbolEffect(.bounce,options:.nonRepeating,value:target && !reduceMotion ? pulse : 0)
            .overlay(alignment:.topTrailing) {
                if badge {
                    Circle().fill(Color.danger).frame(width:8,height:8)
                        .overlay(Circle().stroke(Color.surface,lineWidth:1)).offset(x:5,y:-4)
                }
            }
            .frame(width:44,height:44).contentShape(Rectangle())
            .accessibilityValue(badge ? "任务有新进展" : "")
    }

    var body: some View {
        let voiceHeight: CGFloat = voiceNavigation == nil ? 0 : 44
        let height: CGFloat = collapsed ? 44 : 132 + voiceHeight
        RailPlacement(height:height) { size, top in
            NavigationRail(collapsed:$collapsed,height:height,unread:unread && (notice.isEmpty || arrived),
                           pulse:pulse,identifier:"chat.tools") {
                #if os(iOS)
                if let voiceNavigation { VoiceNavigationButton(action:voiceNavigation) }
                #endif
                Button { open(.tasks) } label: { icon("checklist",target:true) }
                    .accessibilityLabel("会话任务").accessibilityIdentifier("chat.tasks")
                Button { open(.files) } label: { icon("folder") }
                    .accessibilityLabel("会话文件").accessibilityIdentifier("chat.files")
            }
            .overlay(alignment:.topTrailing) {
                let target = CGPoint(x:size.width - (collapsed ? 12 : 22),y:collapsed ? height - 22 : voiceHeight + 22)
                if let task = notice.first {
                    if arrived {
                        Button { open(.tasks) } label: {
                            taskLabel(task.title,detail:notice.count == 1 ? "任务已创建，进展会通知" : "\(notice.count) 个任务已创建，进展会通知")
                        }.buttonStyle(.plain).accessibilityIdentifier("chat.taskNotice")
                            .frame(width:size.width-48,alignment:.trailing).padding(.trailing,48)
                            .frame(height:44).offset(y:target.y - 22)
                            .transition(.opacity)
                    } else if !reduceMotion {
                        TimelineView(.animation) { frame in
                            let progress = min(1,max(0,frame.date.timeIntervalSince(launched) / duration))
                            let x = size.width / 2
                            let y = size.height - top - 24
                            taskLabel(task.title,detail:nil)
                                .scaleEffect(1 - progress * 0.82)
                                .opacity(min(1,(1 - progress) * 4))
                                .position(x:x + (target.x - x) * progress * progress,y:y + (target.y - y) * progress)
                        }.frame(width:size.width,height:height).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
            }
        }
        .onChange(of:active) { _,enabled in
            if enabled { activity.enteredAt = Date() }
            else { notice = [] }
        }
        .onChange(of:creations) { _,tasks in
            let fresh = activity.receive(tasks)
            guard active, !fresh.isEmpty else { return }
            arrived = reduceMotion
            launched = Date()
            notice = fresh
        }
        .task(id:notice) {
            guard !notice.isEmpty else { return }
            if !reduceMotion {
                do { try await Task.sleep(for:.seconds(duration)) } catch { return }
                pulse += 1
                withAnimation(.easeOut(duration:0.15)) { arrived = true }
            }
            do { try await Task.sleep(for:.seconds(6)) } catch { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration:0.15)) { notice = [] }
        }
    }

    private func taskLabel(_ title:String, detail:String?) -> some View {
        HStack(spacing:7) {
            Image(systemName:"checklist").font(.bar).foregroundStyle(Color.rgb(0x22252A))
                .frame(width:26,height:26).background(Color.actionPrimary,in:RoundedRectangle(cornerRadius:7))
            VStack(alignment:.leading,spacing:2) {
                if let detail { Text(detail).font(.copy.weight(.medium)) }
                Text(title).font(detail == nil ? .copy : .meta).foregroundStyle(detail == nil ? Color.ink : Color.muted)
            }.lineLimit(1)
        }.foregroundStyle(Color.ink).padding(8)
            .frame(maxWidth:240)
            .background(Color.surface,in:RoundedRectangle(cornerRadius:12))
            .overlay(RoundedRectangle(cornerRadius:12).stroke(Color.line))
            .shadow(color:.black.opacity(0.09),radius:5,y:2)
    }
}

struct ConversationPanel: View {
    let store: AppStore
    let roomID: String
    let item: ConversationShelf
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var filter: TaskStage?
    @State private var height = PresentationDetent.medium
    @State private var preview: BrowserFile?

    var body: some View {
        NavigationStack {
            Group {
                if item == .tasks {
                    tasks.onChange(of:store.conversationTasks.unread.contains(roomID),initial:true) { _, unread in
                        if unread { store.conversationTasks.read(roomID) }
                    }
                } else if let room = store.matrix.rooms[roomID], !room.encrypted {
                    ConversationFiles(store:store,room:room) { file in
                        height = .large
                        preview = file
                    }.id(room.previousBatch)
                }
            }
            .detailBar(item.rawValue)
            .navigationDestination(item:$preview) { file in FilePreview(store:store,file:file) }
            .toolbar { Button("完成") { dismiss() } }
            .foregroundStyle(Color.ink).font(.copy)
        }
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium,.large],
                             selection:typeSize.isAccessibilitySize ? .constant(.large) : $height)
        .presentationDragIndicator(.visible)
    }

    private var tasks: some View {
        let rows = store.conversationTasks.list(roomID,in:store.tasks)
        let visible = rows.filter { filter == nil || store.conversationStage($0) == filter }
        return VStack(spacing:0) {
            if !rows.isEmpty {
                ConversationStagePicker(count:rows.count,filter:$filter).padding(.horizontal,12)
            }
            ScrollView {
                LazyVStack(spacing:8) {
                    if let error = store.boardError { ErrorBanner(text:error) }
                    ForEach(visible) { task in
                        TaskCard(store:store,task:task,open:{
                            dismiss()
                            store.path.append(.task(task.id))
                        }).multilineTextAlignment(.leading)
                    }
                    if !rows.isEmpty && visible.isEmpty { Text("暂无对应任务").foregroundStyle(Color.muted) }
                    if rows.isEmpty && store.boardError == nil {
                        if store.loading { ProgressView() }
                        else { Text("本会话还没有创建任务").foregroundStyle(Color.muted).padding() }
                    }
                }.padding(12)
            }.refreshable { await store.refresh() }
        }
    }
}

func conversationFiles(_ room: ChatRoom, agents: Set<String>, teams: [Team]) -> [(file:BrowserFile,message:ChatMessage)] {
    let rows = room.conversation(agents:agents)
    var seen = Set<BrowserFile>()
    return rows.reversed().flatMap { row in
        roomFiles([row],teams:teams).items.filter { seen.insert($0).inserted }.map { ($0,row.message) }
    }
}

private struct ConversationFiles: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let store: AppStore
    let room: ChatRoom
    let open: (BrowserFile) -> Void
    @State private var pages = [MessagePage]()
    @State private var error: String?
    @State private var loading = false
    @State private var request = 0

    // Backfill a local copy so opening files cannot move the chat's scroll anchor.
    private var history: ChatRoom {
        var copy = room
        for page in pages {
            guard let cursor = copy.previousBatch else { break }
            copy.prepend(page,from:cursor)
        }
        return copy
    }

    var body: some View {
        let chat = history
        let files = conversationFiles(chat,agents:Set(store.allAssistants.compactMap(\.matrixUserID)),teams:store.teams)
        return ScrollView {
            LazyVStack(spacing:7) {
                ForEach(files,id:\.file) { file,message in
                    let sender = message.sender == store.session?.userID ? "我" :
                        message.delivery != nil ? "任务交付" : chat.members[message.sender] ?? message.sender
                    let time = Date(timeIntervalSince1970:message.timestamp / 1000)
                    let stamp = time.formatted(date:Calendar.current.isDateInToday(time) ? .omitted : .numeric,time:.shortened)
                    Button { open(file) } label: {
                        FileRow(store:store,item:file,origin:sender + " · " + stamp)
                            .metadata(largeText:typeSize.isAccessibilitySize).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("chat.file")
                }
                if let error { ErrorBanner(text:error) }
                if loading { ProgressView() }
                else if chat.previousBatch != nil {
                    Button(error == nil ? "加载更早的文件" : "重试") { request += 1 }
                        .frame(minHeight:44).foregroundStyle(Color.muted)
                } else if files.isEmpty {
                    Text("本会话暂无文件").foregroundStyle(Color.muted).padding()
                }
            }.padding(12)
        }.task(id:request) {
            guard let session = store.session else { return }
            loading = true
            error = nil
            defer { loading = false }
            var copy = history
            // Dashboard scans the latest 200 events. Matrix history here is paged by 50.
            for _ in 0..<4 {
                guard let cursor = copy.previousBatch, request > 0 || copy.events.count < 200 else { break }
                do {
                    let page = try await store.api.messages(session,room:room.id,from:cursor)
                    guard !Task.isCancelled, store.session?.id == session.id else { return }
                    copy.prepend(page,from:cursor)
                    pages.append(page)
                } catch {
                    if !Task.isCancelled { self.error = connectionMessage(error) }
                    break
                }
            }
        }
    }
}
