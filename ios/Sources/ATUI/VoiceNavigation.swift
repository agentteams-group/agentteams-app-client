import Foundation
import SwiftUI
import ATCore

struct VoiceNavigationAction: Decodable, Equatable {
    enum Kind: String, Decodable {
        case openTaskBoard = "open_task_board"
        case openTask = "open_task"
        case openAssistant = "open_assistant"
        case openArtifacts = "open_artifacts"
        case openTaskArtifacts = "open_task_artifacts"
        case openPage = "open_page"
        case openTeam = "open_team"
        case openTeamChat = "open_team_chat"
        case openTaskView = "open_task_view"
        case openSubtask = "open_subtask"
        case previewFile = "preview_file"
        case openTeamFiles = "open_team_files"
        case openRoom = "open_room"
        case openTaskChat = "open_task_chat"
        case openTaskSource = "open_task_source"
        case filterTasks = "filter_tasks"
        case searchRoom = "search_room"
        case searchTeamFiles = "search_team_files"
        case search
        case clarifyTask = "clarify_task"
        case clarifyAssistant = "clarify_assistant"
        case unsupported
        case unrecognized

        init(from decoder: Decoder) throws {
            let action = try decoder.singleValueContainer().decode(String.self)
            self = Self(rawValue:action) ?? .unrecognized
        }
    }

    let action: Kind
    var target: String? = nil
    var scope: String? = nil

    static func local(_ text: String) -> Self? {
        switch normalized(text) {
        case "打开agentteams助手", "agentteams助手":
            return Self(action:.openAssistant,target:"AgentTeams 助手")
        case "任务首页", "打开任务首页", "任务看板", "打开任务看板", "查看任务列表", "opentaskboard":
            return Self(action:.openTaskBoard)
        case "产物", "打开产物", "打开产物页面", "跳转到产物界面", "查看产物", "看一下产物", "我的产物", "打开我的产物", "openartifacts":
            return Self(action:.openArtifacts)
        case "助手首页", "打开助手首页", "回到助手首页": return page(.assistants)
        case "我的团队", "打开我的团队", "团队列表", "打开团队列表": return page(.teams)
        case "工作台", "打开工作台", "返回工作台": return page(.workbench)
        case "我的文件", "打开我的文件", "个人文件", "打开个人文件": return page(.files)
        case "账号与连接", "打开账号与连接": return page(.account)
        case "我的待办", "打开我的待办", "待处理与提醒", "查看待办": return page(.inbox)
        case "待审批", "打开待审批", "查看待审批": return page(.approvals)
        case "提醒", "查看提醒", "打开我的提醒": return page(.reminders)
        case "谁了我", "谁提到了我", "查看提到我的消息": return page(.mentions)
        case "已归档任务", "查看已归档任务", "打开归档任务", "已归档任务房间": return page(.archivedTasks)
        case "查看未读消息", "哪些会话还有未读", "未读会话": return page(.unread)
        case "有哪些问题等我回答", "查看待回答": return page(.questions)
        case "哪些审批快过期", "哪些审批马上过期": return page(.expiring)
        case "找刚才没发出去的消息", "查看发送失败的消息": return page(.failedMessages)
        case "看看进行中的任务", "进行中的任务": return Self(action:.filterTasks,scope:"active")
        case "哪些任务卡住了", "查看受阻任务": return Self(action:.filterTasks,scope:"blocked")
        case "哪些任务待验收", "查看待验收任务": return Self(action:.filterTasks,scope:"review")
        case "查看会话成员", "查看本群成员": return page(.chatContext)
        case "查看会话照片", "打开会话相册": return page(.chatFiles)
        case "查看会话活动", "查看线程回复", "查看消息已读状态", "查看待发送消息":
            return Self(action:.openRoom)
        case "会话任务", "查看会话任务", "查看这个会话的任务": return page(.chatTasks)
        case "会话文件", "查看会话文件", "查看这个会话的文件": return page(.chatFiles)
        case "会话上下文", "打开会话上下文": return page(.chatContext)
        default: return nil
        }
    }

    private static func page(_ page: VoiceNavigationPage) -> Self {
        Self(action:.openPage,target:page.rawValue)
    }

    static func matches<T>(_ target: String, in values: [T], names: (T) -> [String]) -> [T] {
        let query = normalized(target)
        guard !query.isEmpty else { return [] }
        let candidates = values.map { ($0,names($0).map(normalized)) }
        let exact = candidates.filter { $0.1.contains(query) }
        if !exact.isEmpty { return exact.map(\.0) }
        return candidates.filter { $0.1.contains { $0.contains(query) } }.map(\.0)
    }

    private static func normalized(_ text: String) -> String {
        text.folding(options:[.caseInsensitive,.diacriticInsensitive,.widthInsensitive],locale:.current)
            .filter { $0.isLetter || $0.isNumber }
    }
}

enum VoiceNavigationPage: String {
    case assistants, teams, workbench, files, account, inbox, approvals, reminders, mentions
    case questions, expiring, unread
    case failedMessages = "failed_messages"
    case taskBoard = "task_board"
    case archivedTasks = "archived_tasks"
    case chatTasks = "chat_tasks"
    case chatFiles = "chat_files"
    case chatContext = "chat_context"
}

enum VoiceSearchScope: String {
    case tasks, files
    case currentChat = "current_chat"
}

enum VoiceTaskSection: Hashable {
    case overview, topology, events, subtask(String)

    init?(rawValue: String) {
        switch rawValue {
        case "overview": self = .overview
        case "topology": self = .topology
        case "events": self = .events
        default: return nil
        }
    }

    var tab: Int {
        switch self {
        case .overview: 0
        case .topology, .subtask: 1
        case .events: 2
        }
    }
}

enum VoiceChatAction: Equatable {
    case tasks, files, context, search(String), roomSearch(String,String), roomPanel(String,VoiceNavigationPage)
}

enum VoiceNavigationDestination {
    case route(Route)
    case filteredTasks(TaskBoardFilter.Constraint)
    case files(VoiceFileRequest)
    case roomPanel(String,VoiceNavigationPage)
    case roomSearch(String,String)
    case page(VoiceNavigationPage)
    case search(VoiceSearchScope,String)
}

#if os(iOS)
import AVFoundation

struct VoiceNavigationButton: View {
    @Environment(SpeechInput.self) private var speech
    let action: () -> Void

    var body: some View {
        Button(action:action) {
            Image(systemName:"mic").font(.system(size:16,weight:.medium))
                .frame(width:44,height:44).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(Color.ink)
            .accessibilityLabel("语音导航").accessibilityIdentifier("navigation.voice")
            .disabled(speech.draft.busy)
    }
}

struct VoiceNavigationDock: View {
    let action: () -> Void

    var body: some View {
        GeometryReader { geometry in
            VoiceNavigationButton(action:action)
                .background {
                    Capsule().fill(.regularMaterial).overlay(Capsule().stroke(Color.line))
                        .shadow(color:.black.opacity(0.09),radius:4,y:2).padding(7)
                }
                .frame(maxWidth:.infinity,alignment:.trailing)
                .offset(y:6 + max(0,geometry.size.height - 144) * 0.25)
        }
    }
}

struct VoiceNavigationBubble: View {
    let store: AppStore
    let speech: SpeechInput
    let artifactTask: String?
    let testTranscript: String?
    let close: () -> Void
    let navigate: (VoiceNavigationDestination) -> Void
    @AppStorage("speech.language") private var language = SpeechLanguage.chinese
    @Environment(\.scenePhase) private var scene
    @State private var transcript = ""
    @State private var command: String?
    @State private var message: String?
    @State private var sourceTaskID: String?
    @State private var choices: [Choice] = []
    @State private var awaitingSystemRecognition = false
    private let speechScope = "voice-navigation"

    private struct Choice: Identifiable {
        let id, title: String
        let subtitle: String?
        let destination: VoiceNavigationDestination
        var taskAction: VoiceNavigationAction.Kind? = nil
    }

    private var notice: String? { message ?? speech.draft.failure }
    private var processing: Bool { command != nil || sourceTaskID != nil || speech.draft.phase == .transcribing }
    private var status: String {
        if let notice { return notice }
        if awaitingSystemRecognition { return "本机识别暂不可用" }
        if command != nil || sourceTaskID != nil { return "正在跳转…" }
        if speech.draft.phase == .transcribing { return "正在识别…" }
        if speech.draft.phase == .requesting { return "正在开启麦克风…" }
        return "正在听…"
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.1).ignoresSafeArea().onTapGesture(perform:close).accessibilityHidden(true)
            VStack(spacing:10) {
                if processing { ProgressView().tint(.white).accessibilityHidden(true) }
                else { Image(systemName:"waveform").font(.system(size:23,weight:.medium)).accessibilityHidden(true) }
                Text(status).font(.headline).accessibilityIdentifier("navigation.status")
                let words = transcript.isEmpty ? speech.draft.text : transcript
                if !words.isEmpty {
                    Text(words).font(.subheadline).foregroundStyle(.white.opacity(0.8)).lineLimit(3)
                        .accessibilityIdentifier("navigation.transcript")
                }
                if awaitingSystemRecognition {
                    Text("系统识别可能将音频发送至 Apple。")
                        .font(.caption).foregroundStyle(.white.opacity(0.8))
                    Button("使用系统识别") {
                        awaitingSystemRecognition = false
                        let prompt = speech.draft.id
                        Task { await speech.start(localOnly:false,prompt:prompt) }
                    }.frame(minHeight:44)
                }
                if !choices.isEmpty {
                    ScrollView {
                        ForEach(choices) { choice in
                            Button { open(choice.destination,taskAction:choice.taskAction) } label: {
                                VStack(alignment:.leading,spacing:3) {
                                    Text(choice.title)
                                    if let subtitle = choice.subtitle {
                                        Text(subtitle).font(.caption).foregroundStyle(.white.opacity(0.8))
                                    }
                                }.frame(maxWidth:.infinity,minHeight:44,alignment:.leading).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }.frame(maxHeight:170)
                }
            }
            .foregroundStyle(.white).multilineTextAlignment(.center)
            .padding(.horizontal,24).padding(.vertical,20).frame(minWidth:176,maxWidth:280)
            .background(Color.rgb(0x222428),in:RoundedRectangle(cornerRadius:22))
            .shadow(color:.black.opacity(0.2),radius:18,y:6).padding(.horizontal,24)
            .accessibilityElement(children:.contain).accessibilityIdentifier("navigation.bubble")
            .accessibilityAddTraits(.isModal).accessibilityAction(.escape,close)
        }
        .task { await startListening() }
        .onDisappear { if speech.draft.scope == speechScope { speech.reset() } }
        .onChange(of:scene) { _, phase in if phase == .background { close() } }
        .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.interruptionNotification)) { note in
            if note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue {
                speech.interrupt()
            }
        }
        .onChange(of:speech.draft.phase) { _, phase in
            guard phase == .editing, speech.draft.scope == speechScope, speech.draft.failure == nil,
                  let words = speech.draft.accepted else { return }
            speech.reset()
            submit(words)
        }
        .task(id:notice) {
            guard notice != nil, choices.isEmpty else { return }
            try? await Task.sleep(for:.seconds(3))
            if !Task.isCancelled { close() }
        }
        .task(id:speech.draft.phase) {
            if speech.draft.phase == .recording {
                try? await Task.sleep(for:.seconds(12))
                if !Task.isCancelled { speech.stop() }
            } else if speech.draft.phase == .transcribing {
                try? await Task.sleep(for:.seconds(8))
                if !Task.isCancelled { speech.timeout() }
            }
        }
        .task(id:speech.draft.text) {
            guard speech.draft.phase == .recording, !speech.draft.text.isEmpty else { return }
            try? await Task.sleep(for:.seconds(1.6))
            if !Task.isCancelled { speech.stop() }
        }
        .task(id:sourceTaskID) {
            guard let id = sourceTaskID, let session = store.session else { return }
            guard let task = store.tasks.first(where:{ $0.id == id }) else {
                sourceTaskID = nil
                message = "任务已不可访问。"
                return
            }
            let snapshot = try? await store.api.detail(TaskSnapshot.self,session,task:task)
            var source = taskRecord(task)?.source_room_id
            if source?.isEmpty != false, !Task.isCancelled {
                let metadata = try? await store.api.taskMetadata(session,task:task)
                source = metadata?["source_room_id"]?.string
            }
            guard !Task.isCancelled, store.session?.id == session.id else { return }
            let event = snapshot?.task.matches(task) == true ? snapshot?.task.originEventId : nil
            openTaskRoom(task,roomID:source,event:event)
        }
        .task(id:command) {
            guard let command, let session = store.session else { return }
            let context = currentContext
            defer { if !Task.isCancelled { self.command = nil } }
            do {
                let action: VoiceNavigationAction
                if let local = VoiceNavigationAction.local(command) { action = local }
                else {
                    action = try await store.api.request(VoiceNavigationAction.self,server:session.controller,
                        path:["api","v1","navigation","resolve"],token:session.accessToken,method:"POST",
                        body:["text":.string(command),"page":.string(context.page),"hasCurrentTask":.bool(context.task != nil)])
                }
                guard !Task.isCancelled, store.session?.accessToken == session.accessToken else { return }
                resolve(action,currentTask:context.task)
            } catch {
                if !Task.isCancelled { message = error.localizedDescription }
            }
        }
    }

    private func startListening() async {
        if let testTranscript {
            transcript = testTranscript
            try? await Task.sleep(for:.seconds(2.5))
            if !Task.isCancelled { submit(testTranscript) }
            return
        }
        speech.prepare(language,scope:speechScope)
        guard speech.draft.failure == nil else { return }
        if speech.local { await speech.start(localOnly:true,prompt:speech.draft.id) }
        else { awaitingSystemRecognition = true }
    }

    private var currentContext: (page: String, task: String?) {
        switch store.path.last {
        case .task(let id), .taskSection(let id,_): return ("task",id)
        case .voiceArtifacts: return ("artifacts",artifactTask)
        case .voiceInbox: return ("assistants",nil)
        case .team: return ("team",nil)
        case .room(let room):
            let tasks = store.tasks.filter { $0.roomID == room.id }
            return ("chat",tasks.count == 1 ? tasks.first?.id : nil)
        case nil:
            if store.selectedTab == 2 && store.workspace == 1 { return ("artifacts",store.artifacts.task) }
            return (store.selectedTab == 0 ? "assistants" : store.selectedTab == 1 ? "teams" : "workbench",nil)
        }
    }

    private func submit(_ value: String) {
        let value = value.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !value.isEmpty, command == nil else { return }
        choices = []
        sourceTaskID = nil
        message = nil
        transcript = value
        if value.count <= 300 { command = value }
        else { message = "请将指令缩短到 300 字以内。" }
    }

    private func resolve(_ action: VoiceNavigationAction, currentTask: String?) {
        switch action.action {
        case .openTaskBoard: navigate(.page(.taskBoard))
        case .openArtifacts: open(.route(.voiceArtifacts(nil)))
        case .openPage:
            guard let page = VoiceNavigationPage(rawValue:action.target ?? "") else {
                message = "当前版本暂不支持该项能力"
                return
            }
            switch page {
            case .chatTasks, .chatFiles, .chatContext:
                guard canOpenChat(protectedContent:page == .chatFiles) else { return }
            default: break
            }
            navigate(.page(page))
        case .filterTasks:
            switch action.scope {
            case "active": navigate(.filteredTasks(.stage(.active)))
            case "blocked": navigate(.filteredTasks(.stage(.blocked)))
            case "review": navigate(.filteredTasks(.stage(.review)))
            case "assignee":
                let owners = Set(store.tasks.map(\.assignee)).sorted()
                let matches = VoiceNavigationAction.matches(action.target ?? "",in:owners) { [$0] }
                show(matches.map { Choice(id:$0,title:$0,subtitle:nil,destination:.filteredTasks(.owner($0))) },
                     empty:"找不到对应负责人，请说出完整名称。")
            default: message = "当前版本暂不支持该项能力"
            }
        case .openRoom, .searchRoom:
            let query = action.action == .searchRoom ? action.target : nil
            let name = action.action == .searchRoom ? action.scope : action.target
            if action.action == .openRoom, name == nil {
                guard case .room(let room) = store.path.last else { message = "请说出会话名称。"; return }
                if action.scope == "files" || action.scope == "context" {
                    navigate(.roomPanel(room.id,action.scope == "files" ? .chatFiles : .chatContext))
                } else {
                    navigate(.route(.room(room)))
                }
                return
            }
            let rooms = VoiceNavigationAction.matches(name ?? "",in:store.rooms) { [$0.name,$0.id] }
            show(rooms.map { room in
                let route = Route.room(RoomDestination(id:room.id,name:room.name,target:nil))
                let destination: VoiceNavigationDestination
                if let query { destination = .roomSearch(room.id,query) }
                else if action.scope == "files" { destination = .roomPanel(room.id,.chatFiles) }
                else if action.scope == "context" { destination = .roomPanel(room.id,.chatContext) }
                else { destination = .route(route) }
                return Choice(id:room.id,title:room.name,subtitle:rooms.count > 1 ? room.id : nil,destination:destination)
            },empty:"找不到可访问的会话，请说出完整名称。")
        case .searchTeamFiles, .openTeamFiles, .previewFile:
            let preview = action.action == .previewFile
            let teamName = action.action == .openTeamFiles ? action.target : action.scope
            let query = action.action == .openTeamFiles ? "" : action.target ?? ""
            if preview && teamName == nil {
                navigate(.files(VoiceFileRequest(query:query,preview:true)))
                return
            }
            let teams = VoiceNavigationAction.matches(teamName ?? "",in:store.teams) { [$0.title,$0.name] }
            show(teams.map {
                let request = VoiceFileRequest(team:$0.name,query:query,preview:preview)
                return Choice(id:$0.id,title:$0.title,subtitle:$0.name,destination:.files(request))
            },
                 empty:"找不到可访问的团队，请说出完整团队名称。")
        case .openTeam, .openTeamChat:
            let visibleRooms = Set(store.rooms.map(\.id))
            let teams = store.teams.filter { visibleRooms.contains($0.teamRoomID ?? "") }
            let matches = VoiceNavigationAction.matches(action.target ?? "",in:teams) { [$0.name,$0.title] }
            let routes = matches.compactMap { team -> Choice? in
                guard let roomID = team.teamRoomID else { return nil }
                let route = action.action == .openTeam ? Route.team(team.id) : .room(RoomDestination(id:roomID,name:team.title,target:nil))
                return Choice(id:team.id,title:team.title,subtitle:nil,destination:.route(route))
            }
            show(routes,empty:"找不到可访问的团队，请试试完整团队名称。")
        case .openTask, .openTaskArtifacts, .openTaskView, .openTaskChat, .openTaskSource, .openSubtask:
            var section = action.action == .openTaskView ? VoiceTaskSection(rawValue:action.scope ?? "") : nil
            var parent = action.target
            if action.action == .openSubtask {
                guard let child = action.target else { message = "请说出子任务名称。"; return }
                section = .subtask(child)
                parent = action.scope
            }
            if action.action == .openTaskView && section == nil {
                message = "当前版本暂不支持该项能力"
                return
            }
            let matches: [BoardTask]
            if (section == nil && action.scope == "current_task") || (section != nil && parent == nil) {
                matches = store.tasks.filter { $0.id == currentTask }
            }
            else {
                matches = VoiceNavigationAction.matches(parent ?? "",in:store.tasks) { [$0.title,$0.taskID,$0.id] }
            }
            show(matches.map {
                let subtitle = [$0.projectTitle, $0.teamID ?? "", $0.taskID].filter { !$0.isEmpty }.joined(separator:" · ")
                let route: Route
                if let section { route = .taskSection($0.id,section) }
                else { route = action.action == .openTaskArtifacts ? .voiceArtifacts($0.id) : .task($0.id) }
                return Choice(id:$0.id,title:$0.title,subtitle:subtitle,destination:.route(route),taskAction:action.action)
            }, empty:"找不到对应的任务，请试试完整任务名或 Run ID。")
        case .search:
            guard let scope = VoiceSearchScope(rawValue:action.scope ?? ""), let query = action.target, !query.isEmpty else {
                message = "请说出要搜索的内容。"
                return
            }
            if scope == .currentChat && !canOpenChat(protectedContent:true) { return }
            navigate(.search(scope,query))
        case .openAssistant:
            let matches = VoiceNavigationAction.matches(action.target ?? "",in:store.assistantRooms) { room in
                [room.name,room.name.hasSuffix("助手") ? String(room.name.dropLast(2)) : room.name,room.team ?? ""]
            }
            show(matches.map { Choice(id:$0.id,title:$0.name,subtitle:$0.team,destination:.route(.room($0))) },
                 empty:"找不到对应的助手，请试试完整助手或团队名称。")
        case .clarifyTask: message = "你想看哪一个任务？请说出任务名。"
        case .clarifyAssistant: message = "你想打开哪个助手？请说出助手或团队名称。"
        case .unsupported: message = "可以用语音打开页面，或搜索任务、文件和会话消息。"
        case .unrecognized: message = "当前版本暂不支持该项能力"
        }
    }

    private func canOpenChat(protectedContent: Bool) -> Bool {
        guard case .room(let destination) = store.path.last,
              let room = store.rooms.first(where:{ $0.id == destination.id }) else {
            message = "请先打开要操作的会话。"
            return false
        }
        if room.encrypted && protectedContent {
            message = "当前会话无法搜索消息或查看文件。"
            return false
        }
        return true
    }

    private func show(_ found: [Choice], empty: String) {
        if let only = found.first, found.count == 1 { open(only.destination,taskAction:only.taskAction) }
        else {
            choices = found
            message = found.isEmpty ? empty : "找到多个匹配项，请选择要打开的位置。"
        }
    }

    private func taskRecord(_ task: BoardTask) -> TaskRecord? {
        store.taskIndex.first { $0.task_id == task.taskID && task.belongsToSameProject(as:$0) }
    }

    private func openTaskRoom(_ task: BoardTask, roomID: String?, event: String?) {
        guard store.tasks.contains(where:{ $0.id == task.id }) else {
            message = "任务已不可访问。"
            return
        }
        let raw = roomID ?? ""
        let id = raw.hasPrefix("room:") ? String(raw.dropFirst(5)) : raw
        guard let room = store.rooms.first(where:{ $0.id == id }) else {
            navigate(.route(.task(task.id)))
            return
        }
        navigate(.route(.room(RoomDestination(id:id,name:room.name,target:nil,event:event))))
    }

    private func open(_ destination: VoiceNavigationDestination, taskAction: VoiceNavigationAction.Kind? = nil) {
        guard case .route(let route) = destination else {
            navigate(destination)
            return
        }
        if case .task(let id) = route, let task = store.tasks.first(where:{ $0.id == id }) {
            if taskAction == .openTaskSource {
                choices = []
                message = nil
                sourceTaskID = id
                return
            }
            if taskAction == .openTaskChat {
                openTaskRoom(task,roomID:taskRecord(task)?.room_id,event:nil)
                return
            }
        }
        switch route {
        case .task(let id), .taskSection(let id,_), .voiceArtifacts(.some(let id)):
            guard store.tasks.contains(where:{ $0.id == id }) else { message = "任务已不可访问。"; return }
        case .room(let room):
            guard store.rooms.contains(where:{ $0.id == room.id }) else { message = "会话已不可访问。"; return }
        default: break
        }
        navigate(.route(route))
    }
}
#endif
