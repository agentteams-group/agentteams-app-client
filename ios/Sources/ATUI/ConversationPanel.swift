import SwiftUI
import ATCore

enum ConversationShelf: String, Identifiable {
    case tasks = "会话任务", files = "会话文件"
    var id: Self { self }
}

struct ConversationTools: View {
    let unread: Bool
    let open: (ConversationShelf) -> Void
    @State private var expanded = false
    @State private var position: CGFloat = 0.25
    @GestureState private var drag: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func icon(_ name: String, badge: Bool = false) -> some View {
        Image(systemName:name)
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
        GeometryReader { geo in
            // Keep the toggle fixed while the two actions unfold below it.
            let travel = max(0,geo.size.height - 144)
            VStack(spacing:0) {
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration:0.16)) { expanded.toggle() }
                } label: {
                    icon(expanded ? "chevron.right" : "lightbulb",badge:!expanded && unread)
                }
                .accessibilityLabel(expanded ? "收起任务和文件" : "展开任务和文件")
                .accessibilityIdentifier("chat.tools")
                if expanded {
                    Button { open(.tasks) } label: { icon("checklist",badge:unread) }
                        .accessibilityLabel("会话任务").accessibilityIdentifier("chat.tasks")
                    Button { open(.files) } label: { icon("folder") }
                        .accessibilityLabel("会话文件").accessibilityIdentifier("chat.files")
                }
            }
            .font(.system(size:16,weight:.medium)).foregroundStyle(Color.ink).buttonStyle(.plain)
            .background {
                Capsule().fill(.regularMaterial).overlay(Capsule().stroke(Color.line))
                    .shadow(color:.black.opacity(0.09),radius:4,y:2).padding(expanded ? 3 : 7)
            }
            .highPriorityGesture(DragGesture(coordinateSpace:.global).updating($drag) { value,offset,_ in
                offset = value.translation.height
            }.onEnded { value in
                if travel > 0 { position = min(1,max(0,position + value.translation.height / travel)) }
            })
            .offset(y:6 + min(travel,max(0,position * travel + drag)))
        }.frame(width:44)
    }
}

struct ConversationPanel: View {
    let store: AppStore
    let roomID: String
    let item: ConversationShelf
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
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
        return ScrollView {
            LazyVStack(spacing:8) {
                if let error = store.boardError { ErrorBanner(text:error) }
                ForEach(rows) { task in
                    TaskCard(store:store,task:task,open:{
                        dismiss()
                        store.path.append(.task(task.id))
                    }).multilineTextAlignment(.leading)
                }
                if rows.isEmpty && store.boardError == nil {
                    if store.loading { ProgressView() }
                    else { Text("本会话还没有创建任务").foregroundStyle(Color.muted).padding() }
                }
            }.padding(12)
        }.refreshable { await store.refresh() }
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
