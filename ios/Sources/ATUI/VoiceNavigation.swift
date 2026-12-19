import Foundation
import SwiftUI
import ATCore

struct VoiceNavigationAction: Decodable, Equatable {
    enum Kind: String, Decodable {
        case openTask = "open_task"
        case openAssistant = "open_assistant"
        case openArtifacts = "open_artifacts"
        case openTaskArtifacts = "open_task_artifacts"
        case clarifyTask = "clarify_task"
        case clarifyAssistant = "clarify_assistant"
        case unsupported
    }

    let action: Kind
    var target: String? = nil
    var scope: String? = nil

    static func local(_ text: String) -> Self? {
        switch normalized(text) {
        case "产物", "打开产物", "打开产物页面", "跳转到产物界面", "查看产物", "看一下产物", "openartifacts":
            return Self(action:.openArtifacts)
        default: return nil
        }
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

#if os(iOS)
struct VoiceNavigationSheet: View {
    let store: AppStore
    let speech: SpeechInput
    let artifactTask: String?
    let navigate: (Route) -> Void
    @AppStorage("speech.language") private var language = SpeechLanguage.chinese
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @State private var text = ""
    @State private var command: String?
    @State private var message: String?
    @State private var choices: [Choice] = []
    private let speechScope = "voice-navigation"

    private struct Choice: Identifiable {
        let id, title: String
        let subtitle: String?
        let route: Route
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    Text("说出要打开的页面，例如“打开产物”或“打开 End Team 助手”。")
                        .foregroundStyle(Color.muted)
                    Text("需要模型理解的指令会以文字发送给 AgentTeams 服务。").font(.meta).foregroundStyle(Color.muted)
                    if speech.draft.showsRecordingBar {
                        RecordingControls(wave:speech.waveform,started:speech.started,local:speech.local,
                                          transcript:speech.draft.text,cancel:resetSpeech,stop:{ speech.stop() })
                    } else if speech.draft.phase == .requesting {
                        ProgressView("正在确认录音权限…")
                    } else {
                        if let failure = speech.draft.failure { ErrorBanner(text:failure) }
                        if speech.showSettings, let url = URL(string:UIApplication.openSettingsURLString) {
                            Link("前往设置",destination:url).buttonStyle(ActionStyle(primary:false))
                        } else {
                            let local = speech.local
                            if !local {
                                Text("系统识别可能会将音频发送至 Apple。").font(.meta).foregroundStyle(Color.muted)
                            }
                            Button(local ? "开始录音" : "使用系统识别录音") {
                                resetSpeech()
                                let prompt = speech.draft.id
                                Task { await speech.start(localOnly:local,prompt:prompt) }
                            }.buttonStyle(ActionStyle(primary:false)).disabled(command != nil)
                        }
                    }
                    if let message { Text(message).accessibilityIdentifier("navigation.feedback") }
                    ForEach(choices) { choice in
                        Button {
                            open(choice.route)
                        } label: {
                            VStack(alignment:.leading,spacing:4) {
                                Text(choice.title)
                                if let subtitle = choice.subtitle { Text(subtitle).font(.meta).foregroundStyle(Color.muted) }
                            }.frame(maxWidth:.infinity,minHeight:44,alignment:.leading).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    TextField("也可以输入跳转指令",text:$text)
                        .textFieldStyle(.roundedBorder).submitLabel(.go)
                        .accessibilityIdentifier("navigation.command").onSubmit { submit(text) }
                        .disabled(command != nil || speech.draft.showsRecordingBar || speech.draft.phase == .requesting)
                    if command != nil { ProgressView("正在解析指令…") }
                    else {
                        Button("跳转") { submit(text) }.buttonStyle(ActionStyle())
                            .disabled(text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || speech.draft.showsRecordingBar || speech.draft.phase == .requesting)
                    }
                }.font(.copy).padding(16)
            }.background(Color.surface).detailBar("语音导航")
                .toolbar { Button("关闭") { dismiss() } }
        }
        .task {
            speech.prepare(language,scope:speechScope)
            if speech.authorized && speech.local { await speech.start(localOnly:true,prompt:speech.draft.id) }
        }
        .onDisappear { speech.reset() }
        .onChange(of:scene) { _, phase in
            if phase == .background { speech.reset(); command = nil }
            if phase == .active && (speech.showSettings || speech.draft.scope.isEmpty) { resetSpeech() }
        }
        .onChange(of:speech.draft.phase) { _, phase in
            guard phase == .editing, speech.draft.scope == speechScope, speech.draft.failure == nil,
                  let transcript = speech.draft.accepted else { return }
            resetSpeech()
            text = transcript
            submit(transcript)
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

    private func resetSpeech() {
        speech.reset()
        speech.prepare(language,scope:speechScope)
    }

    private var currentContext: (page: String, task: String?) {
        switch store.path.last {
        case .task(let id): return ("task",id)
        case .voiceArtifacts: return ("artifacts",artifactTask)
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
        if value.count <= 300 { command = value }
        else { message = "请将指令缩短到 300 字以内。" }
    }

    private func resolve(_ action: VoiceNavigationAction, currentTask: String?) {
        switch action.action {
        case .openArtifacts: open(.voiceArtifacts(nil))
        case .openTask, .openTaskArtifacts:
            let matches: [BoardTask]
            if action.scope == "current_task" { matches = store.tasks.filter { $0.id == currentTask } }
            else {
                matches = VoiceNavigationAction.matches(action.target ?? "",in:store.tasks) { [$0.title,$0.taskID,$0.id] }
            }
            show(matches.map {
                let subtitle = [$0.projectTitle, $0.teamID ?? "", $0.taskID].filter { !$0.isEmpty }.joined(separator:" · ")
                return Choice(id:$0.id,title:$0.title,subtitle:subtitle,
                              route:action.action == .openTask ? .task($0.id) : .voiceArtifacts($0.id))
            }, empty:"找不到对应的任务，请试试完整任务名或 Run ID。")
        case .openAssistant:
            let matches = VoiceNavigationAction.matches(action.target ?? "",in:store.assistantRooms) { room in
                [room.name,room.name.hasSuffix("助手") ? String(room.name.dropLast(2)) : room.name,room.team ?? ""]
            }
            show(matches.map { Choice(id:$0.id,title:$0.name,subtitle:$0.team,route:.room($0)) },
                 empty:"找不到对应的助手，请试试完整助手或团队名称。")
        case .clarifyTask: message = "你想看哪一个任务？请说出任务名。"
        case .clarifyAssistant: message = "你想打开哪个助手？请说出助手或团队名称。"
        case .unsupported: message = "可以用语音打开任务、助手会话或产物。"
        }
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
        case .task(let id), .voiceArtifacts(.some(let id)):
            guard store.tasks.contains(where:{ $0.id == id }) else { message = "任务已不可访问。"; return }
        case .room(let room):
            guard store.assistantRooms.contains(where:{ $0.id == room.id }) else { message = "助手已不可访问。"; return }
        default: break
        }
        speech.reset()
        navigate(route)
        dismiss()
    }
}
#endif
