import SwiftUI
import ATCore

struct NavigationBubble: View {
    let store: Workspace
    let signed: LoginSession
    @Binding var presented: Bool
    let continuous: Bool
    @State private var cycle = UUID()
    @State private var navigationPaused = false
    private var paused: Bool {
        get { store.listeningRoom == nil ? navigationPaused : store.listeningPaused }
        nonmutating set {
            if store.listeningRoom == nil { navigationPaused = newValue }
            else { store.listeningPaused = newValue }
        }
    }
    @State private var sending = false
    @State private var held = ""
    @State private var chinese = false
    private struct Confirmation {
        let room: String
        let text: String
        let run: Execution?
        let stop: Bool
    }
    @State private var confirmation: Confirmation?
    @State private var jump: String?
    @State private var voice = VoiceInput()
    @State private var choices: [MacChoice] = []
    @State private var notice: String?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ZStack(alignment:.top) {
            if !continuous { Color.clear.contentShape(Rectangle()).onTapGesture { dismiss() } }
            if !continuous || !words.isEmpty || notice != nil || !choices.isEmpty || jump != nil {
            VStack(spacing:14) {
                HStack(spacing:10) {
                    if jump != nil || voice.session.phase == .ready && notice == nil && choices.isEmpty {
                        ProgressView().controlSize(.small)
                    } else { Image(systemName:"waveform").foregroundStyle(.mint) }
                    Text(title).font(.headline)
                    Spacer()
                    Button(action:dismiss) { Image(systemName:"xmark") }
                        .keyboardShortcut(.cancelAction).accessibilityLabel("取消语音导航")
                }
                if let text = jump ?? (words.isEmpty ? nil : words) {
                    Text(text).font(.title3).lineLimit(3).textSelection(.enabled)
                }
                if let request = confirmation {
                    HStack {
                        Button("取消") { restart() }
                        Button(request.stop ? "确认停止" : "确认发送") {
                            confirmation = nil
                            Task {
                                await deliver(request.room,request.text,request.run,
                                    queue:!request.stop && request.run != nil,stop:request.stop)
                            }
                        }
                    }
                }
                if !continuous, case .recording = voice.session.phase {
                    Button("结束录音") { voice.stop() }.keyboardShortcut(.defaultAction)
                }
                if !choices.isEmpty {
                    ScrollView {
                        VStack(alignment:.leading,spacing:6) {
                            ForEach(choices) { choice in
                                Button { select(choice) } label: {
                                    Text(choice.title).lineLimit(2).frame(maxWidth:.infinity,alignment:.leading)
                                        .padding(9).background(.white.opacity(0.12),in:RoundedRectangle(cornerRadius:8))
                                }
                            }
                        }
                    }.frame(height:min(235,CGFloat(choices.count)*52))
                }
            }
            .buttonStyle(.plain).foregroundStyle(.white).padding(20).frame(width:340)
            .background(Color.black.opacity(0.88),in:RoundedRectangle(cornerRadius:18))
            .shadow(color:.black.opacity(0.2),radius:16,y:5).padding(.top,60)
            }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
        .overlay(alignment:.trailing) {
            if continuous {
                VoicePlacement {
                    VStack(spacing:10) {
                        Button(paused ? "继续监听" : "暂停监听",systemImage:paused ? "play.fill" : "mic.fill") {
                            paused ? restart() : pause()
                        }.labelStyle(.iconOnly).frame(width:36,height:36)
                        .overlay {
                            if !paused {
                                ProgressView().controlSize(.large).tint(.green)
                                    .allowsHitTesting(false).accessibilityHidden(true)
                            }
                        }
                        .help(paused ? "继续监听" : "暂停监听").disabled(sending)
                        Button("结束持续语音",systemImage:"xmark") { dismiss() }.labelStyle(.iconOnly)
                    }.buttonStyle(.plain).padding(8).background(.regularMaterial,in:Capsule()).padding(.trailing,4)
                }
            }
        }
        .task(id:cycle) {
            guard !paused else { return }
            let key = "speech.\(signed.account.controller.base.absoluteString).\(signed.account.userID)"
            let settings = UserDefaults.standard
            let language = SpeechLanguage(rawValue:settings.string(forKey:key + ".language") ?? "") ?? .zh
            chinese = language == .zh
            let cloud = (!continuous || store.listeningRoom != nil) && settings.bool(forKey:key + ".dashscope")
            let service = DashboardSpeech(signed:signed,level:store.profile?.permissionLevel)
            await voice.start(cloud:cloud ? service : nil,language:language)
        }
        .task(id:voice.session.phase) {
            switch voice.session.phase {
            case .recording: await stopAfterSilence()
            case .failed(let reason):
                if continuous && reason.hasPrefix("未识别到语音") { restart(keep:true) }
                else { notice = reason; paused = true }
            case .ready: await resolve()
            default: break
            }
        }
        .task(id:notice) {
            guard !continuous, notice != nil else { return }
            do { try await Task.sleep(for:.seconds(3)) } catch { return }
            dismiss()
        }
        .onChange(of:phase) { _, next in
            if store.listeningRoom == nil && next != .active && voice.session.phase != .authorizing { dismiss() }
        }
        .onChange(of:store.section) { _,_ in
            if store.listeningRoom != nil { return }
            if continuous && jump == nil && !sending { paused ? pause() : restart() }
        }
        .onChange(of:store.selected) { _,_ in
            if store.listeningRoom != nil { return }
            if continuous && jump == nil && !sending { paused ? pause() : restart() }
        }
        .onChange(of:confirmation.flatMap { active($0.room) }) { _, current in
            guard let request = confirmation, request.run != current else { return }
            pause()
            notice = "执行已变化，请重新说出指令"
        }
        .task(id:jump) {
            guard jump != nil else { return }
            do { try await Task.sleep(for:.milliseconds(650)) } catch { return }
            jump = nil
            if !continuous { dismiss() }
        }
        .onDisappear { voice.cancel() }
    }

    private var title: String {
        if jump != nil { return "正在跳转…" }
        if let notice { return notice }
        if !choices.isEmpty { return "请选择要打开的位置" }
        switch voice.session.phase {
        case .recording: return "正在听…"
        case .transcribing: return "正在识别…"
        case .ready: return "正在跳转…"
        default: return "语音导航"
        }
    }

    private func stopAfterSilence() async {
        var lastSpeech: Int?
        for tick in 0..<(continuous ? 480 : 120) {
            do { try await Task.sleep(for:.milliseconds(100)) } catch { return }
            if voice.levels.suffix(3).contains(where:{ $0 > 0.3 }) { lastSpeech = tick }
            if let lastSpeech, tick - lastSpeech >= 6 {
                if tick - lastSpeech >= 10 || !choices.isEmpty || quick(words) != nil { break }
            }
        }
        guard !Task.isCancelled else { return }
        if continuous && lastSpeech == nil && voice.session.cloud { restart(keep:true) }
        else { voice.stop() }
    }

    private var words: String {
        [held,voice.session.text].filter { !$0.isEmpty }.joined(separator:" ")
    }

    private func quick(_ text:String) -> VoiceNavigationAction? {
        guard store.listeningRoom == nil else { return nil }
        return VoiceNavigationAction.quickNavigation(text,titles:store.records.map(\.title),
            assistants:store.conversations.filter(\.assistant).map(\.title))
    }

    private func pause() {
        voice.cancel()
        paused = true
        confirmation = nil
        choices = []
        notice = nil
        held = ""
    }

    private func restart(keep:Bool = false) {
        let pending = held
        let candidates = choices
        pause()
        if keep { held = pending; choices = candidates }
        paused = false
        cycle = UUID()
    }

    private func active(_ room:String) -> Execution? {
        guard let chat = store.matrix.rooms[room] else { return nil }
        if store.listeningRoom == room && !store.conversations.contains(where:{ $0.id == room && $0.assistant }) { return nil }
        return Execution.active(chat,user:store.user,agents:store.agentIDs).first
    }

    private func deliver(_ room:String,_ text:String,_ run:Execution?,queue:Bool,stop:Bool = false) async {
        guard VoiceDraftCommand.content(text) == nil, presented, store.session?.id == signed.account.id, store.acceptsSpeech(room),
              store.selected == room, store.hydrated.contains(room), !store.missingHistory(room),
              !store.isArchived(room), store.canAccessRoom(room), store.canPost(room),
              active(room) == run, run.map({ !store.isStopping($0,in:room) }) ?? true,
              !stop || run?.stop == true else { pause(); notice = "会话已变化，未发送"; return }
        sending = true
        defer { sending = false }
        let draft = Draft(text:text)
        if queue, let run {
            store.queues[room,default:[]].append(QueuedDraft(draft:draft,run:run))
            restart()
            return
        }
        var success = false
        await store.send(room,run:run,stop:stop,spoken:stop ? nil : draft) { success = true }
        if success { restart() }
        else { paused = true; notice = "发送未确认，请先核对会话" }
    }

    private func resolve() async {
        guard !Task.isCancelled, store.listeningHere, phase == .active else { return }
        let context = store.navigationContext
        let room = store.selected
        let text = words
        let run = room.flatMap(active)
        do {
            if let content = VoiceDraftCommand.content(text) {
                pause()
                guard !content.isEmpty, let room, store.session?.id == signed.account.id, store.acceptsSpeech(room),
                      store.canPost(room), !store.isArchived(room), !store.sending.contains(room),
                      store.drafts[room]?.edit == nil, store.drafts[room]?.attempt == nil else {
                    notice = "请在可用的助手输入框中填入内容，未发送。"
                    return
                }
                var draft = store.drafts[room] ?? Draft()
                draft.text += (draft.text.isEmpty ? "" : " ") + content
                draft.transaction = UUID().uuidString
                store.drafts[room] = draft
                if store.listeningRoom != nil { restart() } else { dismiss() }
                return
            }
            if continuous && ["结束语音","退出持续语音","停止监听"].contains(text.filter(\.isLetter)) { dismiss(); return }
            if continuous && text.filter(\.isLetter) == "暂停监听" { pause(); return }
            if !choices.isEmpty {
                if let i = VoiceNavigationAction.taskChoice(text,titles:choices.map(\.title)) { select(choices[i]) }
                else { restart(keep:true) }
                return
            }
            if continuous && text.filter({ $0.isLetter || $0.isNumber }) == "停止当前执行" {
                guard let room, store.section == .assistant, let run, run.stop, !run.group,
                      !store.isStopping(run,in:room) else {
                    pause()
                    notice = "当前没有可停止的执行"
                    return
                }
                paused = true
                confirmation = Confirmation(room:room,text:text,run:run,stop:true)
                notice = "确认停止当前执行？"
                return
            }
            let action: VoiceNavigationAction
            if let local = quick(text) { action = local }
            else if continuous {
                let bound = store.listeningRoom
                var brief: JSONValue?
                if chinese, let bound, bound == room {
                    let work = store.taskWorkspace.flatMap { $0.room == bound ? $0 : nil }
                    let location = store.speechFocus.flatMap { $0.room == bound ? $0.location : nil }
                    brief = store.matrix.rooms[bound]?.chineseSpeechContext(user:signed.account.userID,
                        task:work?.item.title ?? store.records.first { $0.room == bound }?.title,
                        focus:location ?? work?.kind.title ?? "")
                }
                let assistantChat = bound.map { id in
                    let parent = store.topicParent(id) ?? id
                    return store.conversations.contains { $0.id == parent && $0.assistant }
                } ?? false
                let intent = try await store.api.classifySpeech(text,running:run != nil,
                    fromComposer:bound != nil,assistantChat:assistantChat,context:brief,session:signed.account)
                guard !Task.isCancelled, store.navigationContext == context, store.selected == room,
                      store.listeningRoom == bound, store.session?.id == signed.account.id else { return }
                if bound != nil && intent.navigation != nil { restart(); return }
                if let navigation = intent.navigation { action = navigation }
                else {
                    if intent.action == "hold" { held = text; restart(keep:true); return }
                    guard let room,store.acceptsSpeech(room),intent.action != "ignore" else { restart(); return }
                    switch (intent.action,run) {
                    case ("send",nil),("supplement",.some),("queue",.some):
                        await deliver(room,brief == nil ? text : intent.correctedText ?? text,run,queue:intent.action == "queue")
                    default: paused = true; confirmation = Confirmation(room:room,text:text,run:run,stop:false); notice = "请核对后发送"
                    }
                    return
                }
            } else {
                action = try await store.api.resolveNavigation(text,session:signed.account,
                    page:context.page,hasCurrentTask:context.task != nil)
            }
            guard !Task.isCancelled, store.session?.id == signed.account.id else { return }
            guard store.navigationContext == context, store.selected == room else { dismiss(); return }
            let found = try store.navigationChoices(action)
            guard let first = found.first else { throw NavigationFailure.missing }
            if found.count == 1 { select(first) }
            else { choices = found; if continuous { held = ""; restart(keep:true) } }
        } catch {
            if !Task.isCancelled { notice = error.localizedDescription; paused = true }
        }
    }

    private func select(_ choice: MacChoice) {
        guard store.session?.id == signed.account.id else { dismiss(); return }
        do {
            let text = words.isEmpty ? choice.title : words
            try store.navigate(choice.destination)
            choices = []
            jump = text
            if continuous { restart() }
        } catch {
            choices = []
            paused = true
            notice = error.localizedDescription
        }
    }

    private func dismiss() {
        voice.cancel()
        presented = false
    }
}

// Keep the same edge position when the idle mic becomes the listening controls.
private struct VoicePlacement<Content:View>: View {
    @AppStorage("navigation.railPosition") private var position = 0.5
    @GestureState private var drag: CGFloat = 0
    @ViewBuilder let content: () -> Content

    var body: some View {
        GeometryReader { geo in
            let travel = max(0,geo.size.height - 104)
            let top = 8 + min(travel,max(0,position * travel + drag))
            content()
                .highPriorityGesture(DragGesture(minimumDistance:6,coordinateSpace:.global)
                    .updating($drag) { value,translation,_ in translation = value.translation.height }
                    .onEnded { value in
                        if travel > 0 { position = min(1,max(0,position + value.translation.height / travel)) }
                    })
                .frame(maxWidth:.infinity,alignment:.trailing)
                .offset(y:top)
        }
    }
}

struct DesktopVoiceDock: View {
    @AppStorage("navigation.toolsCollapsed") private var collapsed = false
    let start: (Bool) -> Void

    var body: some View {
        VoicePlacement {
            VStack(spacing:0) {
                if !collapsed {
                    Image(systemName:"mic")
                        .font(.system(size:17,weight:.medium))
                        .frame(width:40,height:42).contentShape(Rectangle())
                        .gesture(LongPressGesture(minimumDuration:0.55,maximumDistance:5)
                            .exclusively(before:TapGesture())
                            .onEnded { result in
                                switch result {
                                case .first: start(true)
                                case .second: start(false)
                                }
                            })
                        .contextMenu {
                            Button("持续语音 · 在助手会话中停顿一秒后自动发送") { start(true) }
                                .accessibilityIdentifier("navigation.continuous")
                        }
                        .help("点击语音导航，长按或右键开启持续语音。助手会话中停顿一秒后自动发送。")
                        .accessibilityIdentifier("navigation.voice")
                        .accessibilityLabel("语音导航").accessibilityAddTraits(.isButton)
                        .accessibilityAction { start(false) }
                        .accessibilityAction(named:"持续语音") { start(true) }
                    Divider().frame(width:22)
                }
                Button { collapsed.toggle() } label: {
                    Image(systemName:collapsed ? "chevron.left" : "chevron.right")
                        .font(.system(size:12,weight:.medium)).foregroundStyle(.secondary)
                        .frame(width:collapsed ? 24 : 40,height:collapsed ? 42 : 34).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("navigation.tools")
                    .accessibilityLabel(collapsed ? "展开右侧工具栏" : "收起右侧工具栏")
                    .help(collapsed ? "展开右侧工具栏" : "收起右侧工具栏，可上下拖动")
            }
            .background {
                let shape = UnevenRoundedRectangle(topLeadingRadius:20,bottomLeadingRadius:20,
                    bottomTrailingRadius:collapsed ? 0 : 20,topTrailingRadius:collapsed ? 0 : 20)
                shape.fill(.regularMaterial).overlay(shape.strokeBorder(Color.primary.opacity(0.1)))
                    .shadow(color:.black.opacity(0.1),radius:5,y:2)
            }.padding(.trailing,collapsed ? 0 : 4)
        }
    }
}
