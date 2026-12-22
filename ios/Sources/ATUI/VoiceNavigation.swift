import Foundation
import SwiftUI
import ATCore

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
    case insertDraft(String,String)
    case locate(String,String,String)
    case tasks, files, context, topics, search(String), roomSearch(String,String), roomPanel(String,VoiceNavigationPage)
}

enum VoiceNavigationDestination {
    case locate(String,String)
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

extension EnvironmentValues {
    @Entry var startContinuousVoice: (() -> Void)? = nil
}

struct VoiceNavigationButton: View {
    @Environment(VoiceRailState.self) private var rail: VoiceRailState?
    @Environment(SpeechInput.self) private var speech
    @Environment(\.startContinuousVoice) private var continuous
    let action: () -> Void

    var body: some View {
        if let rail {
            VoiceRailControl(state:rail)
        } else if let continuous {
            Image(systemName:"mic").font(.system(size:16,weight:.medium))
                .frame(width:44,height:44).contentShape(Rectangle())
                .gesture(LongPressGesture(minimumDuration:0.55).exclusively(before:TapGesture())
                    .onEnded { value in
                        switch value {
                        case .first: continuous()
                        case .second: action()
                        }
                    })
                .accessibilityAddTraits(.isButton).accessibilityAction { action() }
                .accessibilityAction(named:"持续语音") { continuous() }
                .accessibilityLabel("语音导航").accessibilityHint("长按开启持续语音，自动发送指令")
                .accessibilityIdentifier("navigation.voice")
                .disabled(speech.draft.busy)
        } else {
        Button(action:action) {
            Image(systemName:"mic").font(.system(size:16,weight:.medium))
                .frame(width:44,height:44).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(Color.ink)
            .accessibilityLabel("语音导航").accessibilityIdentifier("navigation.voice")
            .disabled(speech.draft.busy)
        }
    }
}

struct VoiceNavigationDock: View {
    let action: () -> Void
    @AppStorage("navigation.toolsCollapsed") private var collapsed = false

    var body: some View {
        let height: CGFloat = collapsed ? 44 : 88
        RailPlacement(height:height) { _,_ in
            NavigationRail(collapsed:$collapsed,height:height,identifier:"navigation.tools") {
                VoiceNavigationButton(action:action)
            }
        }
    }
}

struct VoiceFeedback<Content: View>: View {
    let status: String
    let words: String
    let spinning: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack(spacing:9) {
                Group {
                    if spinning { ProgressView().tint(.white).controlSize(.small) }
                    else { Image(systemName:"waveform").foregroundStyle(Color.rgb(0x76E6AA)) }
                }.frame(width:18,height:18).accessibilityHidden(true)
                Text(status).font(.subheadline.weight(.medium)).accessibilityIdentifier("navigation.status")
            }
            if !words.isEmpty {
                Text(verbatim:words).font(.body).lineLimit(3).truncationMode(.head)
                    .accessibilityIdentifier("navigation.transcript")
            }
            content()
        }
        .foregroundStyle(.white).multilineTextAlignment(.leading)
        .padding(.horizontal,16).padding(.vertical,13).frame(maxWidth:320,alignment:.leading)
        .background(Color.rgb(0x222428),in:RoundedRectangle(cornerRadius:18))
        .shadow(color:.black.opacity(0.16),radius:12,y:4)
        .padding(.horizontal,20).padding(.top,72)
    }
}

struct ContinuousFeedback: View {
    let state: VoiceRailState
    var body: some View {
        if !state.paused && !state.words.isEmpty {
            VoiceFeedback(status:state.status,words:state.words,spinning:state.busy || state.status == "正在理解…") {}
        }
    }
}

struct VoiceNavigationBubble: View {
    let store: AppStore
    let speech: SpeechInput
    let artifactTask: String?
    var resolved: VoiceNavigationAction? = nil
    @Binding var answer: String?
    let testTranscript: String?
    let close: () -> Void
    let navigate: (VoiceNavigationDestination) -> Void
    let insertDraft: (String) -> Void
    @AppStorage("speech.language") private var language = SpeechLanguage.chinese
    @Environment(\.scenePhase) private var scene
    @Binding var transcript: String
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
        ZStack(alignment:.top) {
            Color.black.opacity(0.1).ignoresSafeArea().onTapGesture(perform:close).accessibilityHidden(true)
            VoiceFeedback(status:status,words:transcript.isEmpty ? speech.draft.text : transcript,spinning:processing) {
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
                        VStack(alignment:.leading,spacing:6) {
                        ForEach(Array(choices.enumerated()),id:\.element.id) { index, choice in
                            Button { open(choice.destination,taskAction:choice.taskAction) } label: {
                                VStack(alignment:.leading,spacing:3) {
                                    Text("\(index + 1). \(choice.title)").font(.callout.weight(.medium)).fixedSize(horizontal:false,vertical:true)
                                    if let subtitle = choice.subtitle {
                                        Text(subtitle).font(.caption).foregroundStyle(.white.opacity(0.8))
                                    }
                                }.frame(maxWidth:.infinity,minHeight:44,alignment:.leading).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                        }
                    }.frame(maxHeight:min(220,CGFloat(choices.count)*82))
                }
            }
            .accessibilityElement(children:.contain).accessibilityIdentifier("navigation.bubble")
            .accessibilityAddTraits(.isModal).accessibilityAction(.escape,close)
        }
        .task { await startListening() }
        .onChange(of:answer) { _, value in
            guard let value else { return }
            answer = nil
            chooseSpoken(value)
        }
        .task(id:choices.map(\.id)) {
            if !choices.isEmpty { await listenForChoice() }
        }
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
            if choices.isEmpty { submit(words) } else { chooseSpoken(words) }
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
        .task(id:"\(speech.draft.id)-\(speech.waveform.speechTick)-\(speech.draft.text)") {
            guard speech.draft.scope == speechScope, speech.draft.phase == .recording,
                  !speech.draft.text.isEmpty else { return }
            let words = speech.draft.text
            let tick = speech.waveform.speechTick
            do {
                let start = ContinuousClock.now
                try await Task.sleep(for:.milliseconds(280))
                let quick = choices.isEmpty ? VoiceNavigationAction.quickNavigation(words,tasks:store.tasks,
                    assistants:store.assistantRooms.map(\.name),hasCurrentTask:currentContext.task != nil) : nil
                let delay = !choices.isEmpty ? 420 : quick != nil ? 550 : 1000
                try await ContinuousClock().sleep(until:start.advanced(by:.milliseconds(delay)))
                guard !Task.isCancelled, tick == speech.waveform.speechTick, words == speech.draft.text,
                      speech.draft.phase == .recording else { return }
                if !choices.isEmpty { speech.reset(); chooseSpoken(words) }
                else if let quick { speech.reset(); resolve(quick,currentTask:currentContext.task) }
                else { speech.stop() }
            } catch {}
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
                if let local = VoiceNavigationAction.quickNavigation(command,tasks:store.tasks,assistants:store.assistantRooms.map(\.name),hasCurrentTask:context.task != nil) {
                    resolve(local,currentTask:context.task)
                    return
                }
                let action = try await store.api.resolveNavigation(command, session: session,
                    page: context.page, hasCurrentTask: context.task != nil)
                guard !Task.isCancelled, store.session?.accessToken == session.accessToken else { return }
                resolve(action,currentTask:context.task)
            } catch {
                if !Task.isCancelled { message = error.localizedDescription }
            }
        }
    }

    private func listenForChoice() async {
        guard resolved == nil, testTranscript == nil, !choices.isEmpty, speech.draft.phase == .ready else { return }
        speech.prepare(language,scope:speechScope)
        if speech.local && speech.draft.failure == nil { await speech.start(localOnly:true,prompt:speech.draft.id) }
    }

    private func chooseSpoken(_ words:String) {
        if ["取消","算了","返回"].contains(words.filter(\.isLetter)) { close(); return }
        guard !choices.isEmpty else { return }
        transcript = words
        if let index = VoiceNavigationAction.taskChoice(words,titles:choices.map(\.title)) {
            let choice = choices[index]
            open(choice.destination,taskAction:choice.taskAction)
        } else {
            message = "请说序号或名称关键词，也可以点选。"
            Task { await listenForChoice() }
        }
    }

    private func startListening() async {
        if let resolved { resolve(resolved,currentTask:currentContext.task); return }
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
            if store.selectedTab == 3 { return ("home",nil) }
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
        if let content = VoiceDraftCommand.content(value) {
            close()
            insertDraft(content)
            return
        }
        if value.count <= 300 { command = value }
        else { message = "请将指令缩短到 300 字以内。" }
    }

    private func resolve(_ action: VoiceNavigationAction, currentTask: String?) {
        switch action.action {
        case .locate: locate(action.scope ?? "",target:action.target ?? "",current:currentTask)
        case .openTaskBoard: navigate(.page(.taskBoard))
        case .openArtifacts: open(.route(.voiceArtifacts(nil)))
        case .openPage:
            guard let page = VoiceNavigationPage(rawValue:action.target ?? "") else {
                message = "当前版本暂不支持该项能力"
                return
            }
            switch page {
            case .chatTopics, .reminderSettings:
                guard case .room(let room) = store.path.last, store.topicParent(room) != nil else {
                    message = "请先打开助手会话。"
                    return
                }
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
                let query = parent ?? ""
                let byTitle = VoiceNavigationAction.taskMatches(query,in:store.tasks) { $0.title }
                matches = byTitle.isEmpty ? store.tasks.filter { $0.taskID == query || $0.id == query } : byTitle
            }
            show(matches.map {
                let subtitle = [$0.projectTitle, $0.teamID ?? ""].first { !$0.isEmpty } ?? ""
                let route: Route
                if let section { route = .taskSection($0.id,section) }
                else { route = action.action == .openTaskArtifacts ? .voiceArtifacts($0.id) : .task($0.id) }
                return Choice(id:$0.id,title:$0.title,subtitle:subtitle.isEmpty ? nil : subtitle,destination:.route(route),taskAction:action.action)
            }, empty:"没找到这个任务，请换个标题关键词试试。")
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

    private func locate(_ scope:String,target:String,current:String?) {
        func chat(_ id:String, _ event:String? = nil) {
            guard let room = store.rooms.first(where:{ $0.id == id }) else { message = "未找到可访问的会话"; return }
            navigate(.route(.room(.init(id:id,name:room.name,target:nil,event:event))))
        }
        switch scope {
        case "previous_chat": chat(store.previousChatID ?? "")
        case "next_approval","next_question","next_reminder":
            let filter:VoiceInboxFilter = scope == "next_approval" ? .approvals : scope == "next_question" ? .questions : .reminders
            let items = store.inboxItems.visible(at:Date()).filter { filter.includes($0) && $0.event != nil }
            guard !items.isEmpty else { message = "暂无" + filter.title; return }
            let next = items.firstIndex { $0.id == store.lastVoiceEvents[scope] }.map { ($0 + 1) % items.count } ?? 0
            store.lastVoiceEvents[scope] = items[next].id
            chat(items[next].room,items[next].event)
        case "topic":
            let topics = store.assistantRooms.flatMap { store.topics[$0.id] ?? [] }.filter { !$0.archived && store.allowsRoom($0.roomId) }
            let hits = VoiceNavigationAction.matches(target,in:topics) { [$0.title] }
            show(hits.map { Choice(id:$0.roomId,title:$0.title,subtitle:$0.roomId,destination:.route(.room(.init(id:$0.roomId,name:$0.title,target:nil)))) },empty:"未找到已加载的独立会话")
        case "all_messages":
            guard !target.isEmpty else { message = "请说搜索词"; return }
            let matches = store.rooms.filter { !$0.encrypted }.compactMap { room -> Choice? in
                guard let item = room.messages.last(where:{ $0.body.localizedCaseInsensitiveContains(target) }) else { return nil }
                return Choice(id:room.id,title:room.name,subtitle:String(item.body.prefix(60)),destination:.roomSearch(room.id,target))
            }
            show(matches,empty:"已加载的会话中没有匹配消息")
        case "offline":
            let names = store.allAssistants.filter { !$0.isOnline }.map(\.name)
            message = names.isEmpty ? "暂无离线助手" : "离线助手：" + names.joined(separator:"、")
        case "team_members": resolve(.init(action:.openTeam,target:target),currentTask:nil)
        case "new_chat","main_chat":
            if case .room(let room) = store.path.last, let parent = store.topicParent(room) {
                if scope == "main_chat" { chat(parent.id) } else { navigate(.locate(scope,parent.id)) }
            } else if scope == "new_chat" {
                show(store.assistantRooms.map { Choice(id:$0.id,title:$0.name,subtitle:$0.team,destination:.locate(scope,$0.id)) },empty:"没有可用助手")
            } else { message = "请先进入助手会话" }
        case "latest_message","first_unread","latest_reply","readers","thread","reply","queue","gallery","activity","members","attach","mention":
            guard canOpenChat(protectedContent:true) else { return }
            navigate(.locate(scope,target))
        case "parent_task","active_node","failed_node":
            guard let task = store.tasks.first(where:{ $0.id == current }) else { message = "请先打开任务"; return }
            let records = store.taskIndex.filter { task.belongsToSameProject(as:$0) }
            if scope == "parent_task" {
                guard let item = taskRecord(task), let parent = item.parent_task_id ?? item.main_task_id,
                      let row = store.tasks.first(where:{ $0.taskID == parent && $0.id != task.id && $0.belongsToSameProject(as:item) }) else {
                    message = "当前没有可访问的父任务"; return
                }
                navigate(.route(.task(row.id)))
            } else {
                let steps = records.filter { item in
                    (item.parent_task_id ?? item.main_task_id) == task.taskID && item.task_id != task.taskID &&
                    (scope == "active_node" ? TaskStage(status:item.status ?? "") == .active : ["failed","error"].contains(item.status ?? ""))
                }
                if steps.isEmpty { navigate(.route(.taskSection(task.id,.topology))); return }
                show(steps.map { Choice(id:$0.task_id,title:$0.title ?? $0.task_id,subtitle:$0.status,destination:.route(.taskSection(task.id,.subtask($0.task_id)))) },empty:"找不到节点")
            }
        case "node_outputs":
            guard let current else { message = "请先打开任务"; return }
            navigate(.route(.voiceArtifacts(current)))
        case "recent_task","today","today_completed","yesterday","team_tasks","project_tasks","failed","pending","cancelled","completed":
            let rows = store.tasks.map { task -> VoiceTaskRow in
                let record = taskRecord(task)
                let team = store.teams.first { $0.name == task.teamID }?.title ?? ""
                return VoiceTaskRow(id:task.id,key:task.taskID,team:(task.teamID ?? "") + team,project:task.projectID + task.projectTitle,title:task.title,status:task.status,parent:"",created:TaskEvent.date(record?.created_at),completed:TaskEvent.date(record?.completed_at))
            }
            let matches = VoiceTaskRow.results(scope,target:target,current:current,rows:rows) ?? []
            show(matches.map { Choice(id:$0.id,title:$0.title,subtitle:$0.id,destination:.route(.task($0.id))) },empty:"已加载的任务中没有匹配项")
        default: navigate(.locate(scope,target))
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
            message = found.isEmpty ? empty : "找到 \(found.count) 项，请说序号或名称关键词。"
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
