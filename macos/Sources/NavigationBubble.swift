import SwiftUI
import ATCore

struct NavigationBubble: View {
    let store: Workspace
    let signed: LoginSession
    @Binding var presented: Bool
    @State private var voice = VoiceInput()
    @State private var choices: [MacChoice] = []
    @State private var notice: String?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ZStack {
            Color.clear.contentShape(Rectangle()).onTapGesture { dismiss() }
            VStack(spacing:14) {
                HStack(spacing:10) {
                    Image(systemName:"waveform")
                    Text(title).font(.headline)
                    Spacer()
                    Button(action:dismiss) { Image(systemName:"xmark") }
                        .keyboardShortcut(.cancelAction).accessibilityLabel("取消语音导航")
                }
                if !voice.session.text.isEmpty {
                    Text(voice.session.text).font(.title3).lineLimit(3).textSelection(.enabled)
                }
                if case .recording = voice.session.phase {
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
            .shadow(color:.black.opacity(0.2),radius:16,y:5)
        }
        .task {
            let key = "speech.\(signed.account.controller.base.absoluteString).\(signed.account.userID)"
            let settings = UserDefaults.standard
            let language = SpeechLanguage(rawValue:settings.string(forKey:key + ".language") ?? "") ?? .zh
            let cloud = settings.bool(forKey:key + ".dashscope")
            let service = DashboardSpeech(signed:signed,level:store.profile?.permissionLevel)
            await voice.start(cloud:cloud ? service : nil,language:language)
        }
        .task(id:voice.session.phase) {
            switch voice.session.phase {
            case .recording: await stopAfterSilence()
            case .failed(let reason): notice = reason
            case .ready: await resolve()
            default: break
            }
        }
        .task(id:notice) {
            guard notice != nil else { return }
            do { try await Task.sleep(for:.seconds(3)) } catch { return }
            dismiss()
        }
        .onChange(of:phase) { _, next in
            if next != .active && voice.session.phase != .authorizing { dismiss() }
        }
        .onDisappear { voice.cancel() }
    }

    private var title: String {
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
        for tick in 0..<120 {
            do { try await Task.sleep(for:.milliseconds(100)) } catch { return }
            if voice.levels.suffix(3).contains(where:{ $0 > 0.3 }) { lastSpeech = tick }
            if let lastSpeech, tick - lastSpeech >= 9 { break }
        }
        if !Task.isCancelled { voice.stop() }
    }

    private func resolve() async {
        let context = store.navigationContext
        let room = store.selected
        do {
            let action = try await store.api.resolveNavigation(voice.session.text,session:signed.account,
                page:context.page,hasCurrentTask:context.task != nil)
            guard !Task.isCancelled, store.session?.id == signed.account.id else { return }
            guard store.navigationContext == context, store.selected == room else { dismiss(); return }
            let found = try store.navigationChoices(action)
            guard let first = found.first else { throw NavigationFailure.missing }
            if found.count == 1 { select(first) }
            else { choices = found }
        } catch {
            if !Task.isCancelled { notice = error.localizedDescription }
        }
    }

    private func select(_ choice: MacChoice) {
        guard store.session?.id == signed.account.id else { dismiss(); return }
        do {
            try store.navigate(choice.destination)
            dismiss()
        } catch {
            choices = []
            notice = error.localizedDescription
        }
    }

    private func dismiss() {
        voice.cancel()
        presented = false
    }
}
