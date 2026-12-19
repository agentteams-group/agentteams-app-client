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

enum VoiceTaskSection: String, Hashable {
    case overview, topology, events

    var tab: Int {
        switch self {
        case .overview: 0
        case .topology: 1
        case .events: 2
        }
    }
}

enum VoiceChatAction: Equatable {
    case tasks, files, context, search(String)
}

enum VoiceNavigationDestination {
    case route(Route)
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
    @State private var choices: [Choice] = []
    @State private var awaitingSystemRecognition = false
    private let speechScope = "voice-navigation"

    private struct Choice: Identifiable {
        let id, title: String
        let subtitle: String?
        let route: Route
    }

    private var notice: String? { message ?? speech.draft.failure }
    private var processing: Bool { command != nil || speech.draft.phase == .transcribing }
    private var status: String {
        if let notice { return notice }
        if awaitingSystemRecognition { return "本机识别暂不可用" }
        if command != nil { return "正在跳转…" }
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
                            Button { open(choice.route) } label: {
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
        message = nil
        transcript = value
        if value.count <= 300 { command = value }
        else { message = "请将指令缩短到 300 字以内。" }
    }

    private func resolve(_ action: VoiceNavigationAction, currentTask: String?) {
        switch action.action {
        case .openTaskBoard: navigate(.page(.taskBoard))
        case .openArtifacts: open(.voiceArtifacts(nil))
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
        case .openTeam, .openTeamChat:
            let visibleRooms = Set(store.rooms.map(\.id))
            let teams = store.teams.filter { visibleRooms.contains($0.teamRoomID ?? "") }
            let matches = VoiceNavigationAction.matches(action.target ?? "",in:teams) { [$0.name,$0.title] }
            let routes = matches.compactMap { team -> Choice? in
                guard let roomID = team.teamRoomID else { return nil }
                let route = action.action == .openTeam ? Route.team(team.id) : .room(RoomDestination(id:roomID,name:team.title,target:nil))
                return Choice(id:team.id,title:team.title,subtitle:nil,route:route)
            }
            show(routes,empty:"找不到可访问的团队，请试试完整团队名称。")
        case .openTask, .openTaskArtifacts, .openTaskView:
            let section = action.action == .openTaskView ? VoiceTaskSection(rawValue:action.scope ?? "") : nil
            if action.action == .openTaskView && section == nil {
                message = "当前版本暂不支持该项能力"
                return
            }
            let matches: [BoardTask]
            if action.scope == "current_task" || (section != nil && action.target == nil) {
                matches = store.tasks.filter { $0.id == currentTask }
            }
            else {
                matches = VoiceNavigationAction.matches(action.target ?? "",in:store.tasks) { [$0.title,$0.taskID,$0.id] }
            }
            show(matches.map {
                let subtitle = [$0.projectTitle, $0.teamID ?? "", $0.taskID].filter { !$0.isEmpty }.joined(separator:" · ")
                let route: Route
                if let section { route = .taskSection($0.id,section) }
                else { route = action.action == .openTask ? .task($0.id) : .voiceArtifacts($0.id) }
                return Choice(id:$0.id,title:$0.title,subtitle:subtitle,route:route)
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
            show(matches.map { Choice(id:$0.id,title:$0.name,subtitle:$0.team,route:.room($0)) },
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
        if let only = found.first, found.count == 1 { open(only.route) }
        else {
            choices = found
            message = found.isEmpty ? empty : "找到多个匹配项，请选择要打开的位置。"
        }
    }

    private func open(_ route: Route) {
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
