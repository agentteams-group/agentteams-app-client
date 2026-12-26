#if os(iOS)
import SwiftUI
import ATCore
import AVFoundation

@MainActor @Observable
final class VoiceRailState {
    enum Request { case toggle, confirm, end }
    var request: Request?
    var expanded = false
    var paused = false
    var busy = false
    struct Review {
        let action: String
        let target: Execution?
    }
    var review: Review?
    var confirm: Bool { review != nil }
    var status = "持续语音 · 停顿一秒后自动发送"
    var pending = ""
    let input = SpeechInput()
    var words: String {
        (pending + (pending.isEmpty ? "" : " ") + input.draft.text)
            .trimmingCharacters(in:.whitespacesAndNewlines)
    }
}

struct VoiceRailControl: View {
    let state: VoiceRailState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var active: Bool { !state.paused && !state.busy }
    private var tint: Color { state.paused ? .muted : .rgb(0x19B85C) }

    var body: some View {
        Button { state.expanded.toggle() } label: {
            ZStack {
                Circle().stroke(tint.opacity(0.18),lineWidth:1.5)
                if active {
                    TimelineView(.animation(minimumInterval:1.0/30,paused:reduceMotion)) { frame in
                        Circle().trim(from:0,to:reduceMotion ? 1 : 0.68)
                            .stroke(tint,style:StrokeStyle(lineWidth:1.8,lineCap:.round))
                            .rotationEffect(.degrees(reduceMotion ? 0 : frame.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy:1.5)*240))
                    }
                }
                Image(systemName:state.confirm ? "exclamationmark" : state.paused ? "pause.fill" : "mic.fill")
                    .font(.system(size:15,weight:.medium)).foregroundStyle(tint)
            }.frame(width:31,height:31).frame(width:44,height:44).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityIdentifier("navigation.voice.active")
            .accessibilityLabel(state.paused ? "持续语音已暂停" : "持续语音")
            .accessibilityValue(state.status)
            .accessibilityHint("轻点显示语音控制")
            .accessibilityAction(named:"结束持续语音") { state.request = .end }
            .overlay(alignment:.trailing) {
                if state.expanded {
                    panel.fixedSize(horizontal:true,vertical:true).offset(x:-48)
                }
            }
    }

    private var panel: some View {
        VStack(alignment:.leading,spacing:4) {
            Text(state.status).font(.meta).foregroundStyle(Color.muted)
                .fixedSize(horizontal:false,vertical:true)
            if state.paused && !state.words.isEmpty {
                ScrollView {
                    Text(verbatim:state.words).font(.copy).frame(maxWidth:.infinity,alignment:.leading)
                }.frame(height:64)
            }
            HStack(spacing:6) {
                Button {
                    state.request = state.confirm ? .confirm : .toggle
                } label: {
                    Label(state.confirm ? (state.review?.action == "stop" ? "确认停止" : "确认发送") : state.paused ? "继续监听" : "暂停监听",
                          systemImage:state.confirm ? "checkmark" : state.paused ? "play.fill" : "pause.fill")
                        .frame(minHeight:44)
                }.disabled(state.busy)
                Spacer()
                Button { state.request = .end } label: {
                    Label("结束",systemImage:"xmark").frame(minHeight:44)
                }.accessibilityLabel("结束持续语音")
            }.font(.copy.weight(.medium))
        }.padding(.horizontal,13).padding(.top,10).padding(.bottom,2).frame(width:226)
            .background(.regularMaterial,in:RoundedRectangle(cornerRadius:16))
            .shadow(color:.black.opacity(0.1),radius:8,y:2)
    }
}

struct CloudSpeechPreference: View {
    @AppStorage private var enabled: Bool
    static func key(_ session:AccountSession) -> String {
        "speech.\(session.controller.base.absoluteString).\(session.userID).continuous.dashscope"
    }
    init(session:AccountSession) {
        _enabled = AppStorage(wrappedValue:false,Self.key(session))
    }
    var body:some View { Toggle("会话持续语音使用百炼",isOn:$enabled) }
}

struct ContinuousSpeech: View {
    let controls: VoiceRailState
    let store: AppStore
    let answer: ((String) -> Void)?
    let destination: RoomDestination?
    let run: Execution?
    let finish: () -> Void
    let navigate: (VoiceNavigationAction,String) -> Void
    let insertDraft: (String) -> Void
    let submit: (String,String,Execution?) async -> Bool
    var fromComposer = false
    private var cloud:Bool {
        guard fromComposer, let session = store.session else { return false }
        return UserDefaults.standard.bool(forKey:CloudSpeechPreference.key(session))
    }
    private var input: SpeechInput { controls.input }
    @Environment(\.scenePhase) private var phase
    @AppStorage("speech.language") private var language = SpeechLanguage.chinese
    private var paused: Bool { get { controls.paused } nonmutating set { controls.paused = newValue } }
    private var pending: String { get { controls.pending } nonmutating set { controls.pending = newValue } }
    private var status: String { get { controls.status } nonmutating set { controls.status = newValue } }
    private var busy: Bool { get { controls.busy } nonmutating set { controls.busy = newValue } }
    @State private var cycle = UUID()
    #if DEBUG && targetEnvironment(simulator)
    @State private var sampleIndex = 0
    private var samples: [String] {
        ProcessInfo.processInfo.environment["AT_UI_CONTINUOUS_TRANSCRIPTS"]?.components(separatedBy:"\n") ?? []
    }
    #endif
    private let scope = "continuous-chat"
    private var route: Route? { store.path.last }
    private var hasCurrentTask: Bool {
        switch route {
        case .task, .taskSection: return true
        case .room(let room): return store.tasks.filter { $0.roomID == room.id }.count == 1
        default: return false
        }
    }
    private var currentAssistant: String? {
        guard case .room(let current) = route, current.id == destination?.id else { return nil }
        return current.id
    }
    private var words: String { controls.words }
    var body: some View {
        Color.clear.frame(width:0,height:0).allowsHitTesting(false).accessibilityHidden(true)
            .onChange(of:controls.request) { _, request in
                guard let request else { return }
                controls.request = nil
                switch request {
                case .end: close()
                case .toggle:
                    if paused { restart(clear:false) }
                    else { suspend("已暂停",words) }
                case .confirm:
                    guard let review = controls.review, review.target == run, !busy else { return }
                    controls.review = nil
                    busy = true
                    let words = pending
                    Task { await deliver(words,review.action,review.target) }
                }
            }
            .task(id:cycle) {
                guard !paused, !input.draft.busy else { return }
                #if DEBUG && targetEnvironment(simulator)
                if !samples.isEmpty {
                    input.draft = SpeechDraft(scope:scope)
                    input.draft.phase = .recording
                    guard samples.indices.contains(sampleIndex) else { return }
                    let sample = samples[sampleIndex]
                    sampleIndex += 1
                    do { try await Task.sleep(for:.seconds(1.8)) } catch { return }
                    input.draft.text = sample
                    return
                }
                #endif
                if cloud {
                    status = "持续语音 · 百炼分段识别"
                    await input.startCloud(language,scope:scope)
                    return
                }
                input.prepare(language,scope:scope)
                await input.start(localOnly:true,prompt:input.draft.id)
            }
            // Renew an idle on-device request independently of the composer deadline.
            .task(id:"\(input.draft.id)-\(input.draft.phase)") {
                guard input.draft.scope == scope else { return }
                if cloud, input.draft.phase == .transcribing, let session = store.session {
                    status = "正在百炼识别…"
                    await input.transcribeCloud(api:store.api,session:session)
                    return
                }
                guard input.draft.phase == .recording else { return }
                do {
                    try await Task.sleep(for:.seconds(50))
                    if cloud {
                        if input.waveform.speechTick == 0 { restart(clear:false) }
                        else { suspend("单段语音过长，未发送。请分段重说","") }
                        return
                    }
                    while !paused && !busy && input.draft.phase == .recording {
                        let tick = input.waveform.speechTick
                        let text = words
                        try await Task.sleep(for:.seconds(2))
                        guard tick == input.waveform.speechTick, text == words else { continue }
                        if input.draft.text.isEmpty || status == "请继续说…" {
                            pending = text
                            restart(clear:false)
                            return
                        }
                    }
                } catch {}
            }
            .task(id:"\(input.draft.id)-\(input.waveform.speechTick)-\(input.draft.text)-\(input.draft.phase)") {
                guard !busy, !paused, input.draft.scope == scope else { return }
                if let failure = input.draft.failure {
                    suspend(failure,words)
                    return
                }
                guard [.recording,.editing].contains(input.draft.phase) else { return }
                if cloud && input.draft.phase == .recording {
                    let tick = input.waveform.speechTick
                    guard tick > 0 else { return }
                    do { try await Task.sleep(for:.milliseconds(850)) } catch { return }
                    if !Task.isCancelled && tick == input.waveform.speechTick { input.stop() }
                    return
                }
                if input.draft.text.isEmpty {
                    if input.draft.phase == .editing { restart(clear:false) }
                    return
                }
                let origin = route
                let tab = store.selectedTab
                let snapshot = words
                let tick = input.waveform.speechTick
                let id = input.draft.id
                let target = run
                status = "正在听…"
                @MainActor func current() -> Bool {
                    !Task.isCancelled && route == origin && store.selectedTab == tab && input.draft.id == id && input.waveform.speechTick == tick && words == snapshot && !paused
                }
                do {
                    // Wait for stable speech before scanning titles. More audio or a
                    // revised transcript cancels both the lookup and its deadline.
                    let clock = ContinuousClock()
                    let start = clock.now
                    if !cloud { try await clock.sleep(until:start.advanced(by:.milliseconds(280))) }
                    guard current() else { return }
                    let local = !fromComposer && answer == nil ? VoiceNavigationAction.quickNavigation(snapshot,tasks:store.tasks,
                        assistants:store.assistantRooms.map(\.name),hasCurrentTask:hasCurrentTask) : nil
                    let delay = answer != nil ? 420 : local != nil ? 550 : 1000
                    if !cloud { try await clock.sleep(until:start.advanced(by:.milliseconds(delay))) }
                    guard current(), let session = store.session else { return }
                    let command = input.draft.text.filter { $0.isLetter || $0.isNumber }
                    if ["结束语音","退出持续语音","停止监听"].contains(command) { close(); return }
                    if command == "暂停监听" { suspend("已暂停",pending); return }
                    if let content = VoiceDraftCommand.content(snapshot) {
                        if fromComposer { restart() } else { close() }
                        insertDraft(content)
                        return
                    }
                    if let answer { restart(); answer(snapshot); return }
                    if command == "停止当前执行" {
                        guard let target, target.status == "running", target.stop, !target.group,
                              let room = currentAssistant, !store.stopping(target,room:room) else {
                            suspend("当前没有可停止的执行","")
                            return
                        }
                        controls.review = .init(action:"stop",target:target)
                        suspend("确认停止当前执行？",snapshot)
                        return
                    }
                    status = "正在理解…"
                    if let action = local {
                        restart()
                        navigate(action,snapshot)
                        return
                    }
                    var brief: JSONValue?
                    if fromComposer, language == .chinese, let room = destination?.id {
                        brief = store.matrix.rooms[room]?.chineseSpeechContext(user:session.userID,
                            task:store.tasks.first { $0.roomID == room }?.title)
                    }
                    let result = try await store.api.classifySpeech(snapshot,running:target != nil,hasCurrentTask:hasCurrentTask,
                        fromComposer:fromComposer,assistantChat:destination.flatMap { store.topicParent($0) } != nil,
                        context:brief,session:session)
                    guard current(), session.id == store.session?.id else { return }
                    if let action = result.navigation {
                        restart()
                        if !fromComposer { navigate(action,snapshot) }
                        return
                    }
                    if currentAssistant == nil && result.action != "hold" {
                        restart()
                        return
                    }
                    switch result.action {
                    case "hold":
                        status = "请继续说…"
                        if input.draft.phase == .editing { pending = snapshot; restart(clear:false) }
                    case "ignore": restart()
                    case "send","supplement","queue":
                        await deliver(brief == nil ? snapshot : result.correctedText ?? snapshot,result.action,target)
                    default:
                        controls.review = .init(action:target == nil ? "send" : "queue",target:target)
                        suspend("请核对指令后确认",snapshot)
                    }
                } catch {
                    guard current() else { return }
                    // Navigation retries are fresh commands. Preserve unsent chat drafts.
                    let retained = currentAssistant == nil ? "" : snapshot
                    switch error {
                    case APIError.http(504, _):
                        suspend("理解指令超时，未发送。请重试",retained)
                    case let failure as URLError where failure.code == .timedOut:
                        suspend("理解指令超时，未发送。请重试",retained)
                    default:
                        suspend("无法解析指令，未发送。请重试",retained)
                    }
                }
            }
            .onChange(of:run) { _, current in
                guard let review = controls.review, review.target != current else { return }
                controls.review = nil
                suspend("执行已变化，请重新说出指令","")
            }
            .onChange(of:route) { _, _ in changedPage() }
            .onChange(of:store.selectedTab) { _, _ in changedPage() }
            .onDisappear { release() }
            .onChange(of:phase) { _, value in if !fromComposer && value == .background { close() } }
            .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.interruptionNotification)) { note in
                if note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue { close() }
            }
    }

    private func changedPage() {
        controls.expanded = false
        guard !busy else { return }
        if paused {
            pending = ""
            controls.review = nil
            status = "已暂停"
        } else if !input.draft.text.isEmpty || !pending.isEmpty {
            restart()
        }
    }
    private func release() { if input.draft.scope == scope { input.reset() } }
    private func close() { paused = true; release(); finish() }
    private func suspend(_ reason:String,_ transcript:String) {
        controls.expanded = true
        paused = true; pending = transcript; status = reason; release()
    }
    private func restart(clear:Bool = true) {
        release()
        if clear { pending = "" }
        controls.expanded = false
        paused = false; controls.review = nil
        status = currentAssistant == nil ? "持续语音 · 可继续说导航指令" : "持续语音 · 明确指令自动发送"
        cycle = UUID()
    }
    private func deliver(_ text:String,_ action:String,_ target:Execution?) async {
        #if DEBUG && targetEnvironment(simulator)
        if !samples.isEmpty { busy = false; suspend("测试指令未发送",text); return }
        #endif
        busy = true; pending = text; release(); status = "正在提交…"
        let success = await Task { await submit(text,action,target) }.value
        busy = false; controls.review = nil
        if success { restart() }
        else { suspend("提交未成功，请检查会话状态",text) }
    }
}
#endif
