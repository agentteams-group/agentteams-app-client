import Foundation

enum SpeechLanguage: String, CaseIterable {
    case chinese = "中文", english = "English", system = "系统语言"

    var locale: Locale {
        switch self {
        case .chinese: Locale(identifier:"zh-CN")
        case .english: Locale(identifier:"en-US")
        case .system: .current
        }
    }
}

struct SpeechDraft {
    enum Phase { case ready, requesting, recording, transcribing, editing }
    let id = UUID()
    var language: SpeechLanguage = .chinese
    var phase: Phase = .ready
    var text = ""
    var failure: String?
    var accepted: String? {
        let trimmed = text.trimmingCharacters(in:.whitespacesAndNewlines)
        return phase == .editing && !trimmed.isEmpty ? trimmed : nil
    }

    func appending(to original: String) -> String? {
        guard let accepted else { return nil }
        return original + (original.last?.isWhitespace == false ? " " : "") + accepted
    }

    mutating func interrupt() {
        guard phase == .recording else { return }
        fail(text.isEmpty ? "录音已中断，请重试。" : "录音已中断，已保留部分转写文字。")
    }

    mutating func receive(id: UUID, text: String, final: Bool) {
        guard id == self.id, phase == .recording || phase == .transcribing else { return }
        let value = text.trimmingCharacters(in:.whitespacesAndNewlines)
        if !value.isEmpty {
            self.text = language.locale.language.languageCode == .chinese
                ? value.applyingTransform(StringTransform("Traditional-Simplified"),reverse:false) ?? value : value
        }
        guard final else { return }
        phase = .editing
        if self.text.isEmpty { fail("未识别到文字，可以重试。") }
    }

    mutating func fail(_ reason: String) {
        failure = reason
        phase = text.isEmpty ? .ready : .editing
    }
}

#if os(iOS)
import SwiftUI
import Speech
import AVFoundation

@MainActor @Observable
final class SpeechInput {
    var draft = SpeechDraft()
    var started: Date?
    private var engine: AVAudioEngine?
    private var recognizer: SFSpeechRecognizer?
    private var job: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var active = false
    var local: Bool { recognizer?.supportsOnDeviceRecognition == true }
    private(set) var showSettings = false
    var authorized: Bool {
        SFSpeechRecognizer.authorizationStatus() == .authorized && AVAudioApplication.shared.recordPermission == .granted
    }

    private func denied(_ permission: String) {
        showSettings = true
        draft.fail("请在系统设置中允许" + permission + "。")
    }

    func prepare(_ language: SpeechLanguage) {
        guard draft.phase == .ready else { return }
        draft = SpeechDraft(language:language)
        showSettings = false
        if AVAudioApplication.shared.recordPermission == .denied { denied("使用麦克风"); return }
        if SFSpeechRecognizer.authorizationStatus() == .denied { denied("语音识别"); return }
        recognizer = SFSpeechRecognizer(locale:language.locale)
    }

    func start(localOnly: Bool, prompt: UUID) async {
        guard draft.phase == .ready, draft.id == prompt, !Task.isCancelled else { return }
        draft = SpeechDraft(language:draft.language)
        guard let recognizer else { draft.fail("当前语言不支持语音识别，请切换语言。"); return }
        draft.phase = .requesting
        let id = draft.id
        let permission = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning:$0) }
        }
        guard draft.id == id, !Task.isCancelled else { return }
        guard permission != .restricted else { draft.fail("此设备已限制语音识别，可继续输入文字。"); return }
        guard permission == .authorized else { denied("语音识别"); return }
        let microphone = await AVAudioApplication.requestRecordPermission()
        guard draft.id == id, !Task.isCancelled else { return }
        guard microphone else { denied("使用麦克风"); return }
        guard recognizer.isAvailable else { draft.fail("语音识别暂不可用，请重试或输入文字。"); return }
        // Permission dialogs may outlive on-device availability. Never silently switch to network recognition.
        guard !localOnly || recognizer.supportsOnDeviceRecognition else {
            draft.fail("本地转写暂不可用，未开始录音。")
            return
        }
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.record,mode:.measurement)
            try audio.setActive(true)
            active = true
            let engine = AVAudioEngine()
            self.engine = engine
            let input = engine.inputNode
            let format = input.outputFormat(forBus:0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw URLError(.resourceUnavailable) }
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = localOnly || recognizer.supportsOnDeviceRecognition
            request.shouldReportPartialResults = true
            self.request = request
            input.installTap(onBus:0,bufferSize:1024,format:format) { buffer, _ in request.append(buffer) }
            try engine.start()
            started = Date()
            draft.phase = .recording
            job = recognizer.recognitionTask(with:request) { [weak self] result, error in
                let text = result?.bestTranscription.formattedString ?? ""
                let final = result?.isFinal == true
                let failed = error != nil
                Task { @MainActor in
                    guard let self, self.draft.id == id,
                          self.draft.phase == .recording || self.draft.phase == .transcribing else { return }
                    self.draft.receive(id:id,text:text,final:final)
                    if failed && !final { self.draft.fail("转写中断，请检查识别结果或重试。") }
                    if failed || final { self.release() }
                }
            }
        } catch { draft.fail("无法开始录音，请检查麦克风。"); release() }
    }

    // Finishing capture must leave recognition alive to deliver the final transcript.
    func stop() {
        guard draft.phase == .recording else { return }
        draft.phase = .transcribing
        endAudio()
    }

    private func endAudio() {
        if let request {
            engine?.stop()
            engine?.inputNode.removeTap(onBus:0)
            request.endAudio()
            self.request = nil
        }
        engine = nil
        if active {
            try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
            active = false
        }
        started = nil
    }

    private func release() {
        endAudio()
        job?.cancel(); job = nil
    }

    func interrupt() {
        guard draft.phase == .recording else { return }
        draft.interrupt()
        release()
    }

    func reset() { draft = SpeechDraft(); release(); recognizer = nil; showSettings = false }

    func timeout() {
        guard draft.phase == .transcribing else { return }
        draft.fail("转写超时，请检查识别结果或重试。")
        release()
    }
}

struct VoiceButton: View {
    @AppStorage("speech.language") private var language = SpeechLanguage.chinese
    @State private var voice = SpeechInput()
    @State private var presented = false
    @Binding var draft: String
    @Environment(\.scenePhase) private var scene
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo:.caption) private var promptHeight: CGFloat = 192

    private var heights: Set<PresentationDetent> {
        guard !textSize.isAccessibilitySize else { return [.large] }
        if voice.showSettings { return [.height(promptHeight * 0.85),.large] }
        if voice.draft.phase == .ready && voice.draft.failure == nil {
            return [.height(promptHeight),.large]
        }
        return [.medium,.large]
    }

    private var languages: some View {
        Picker("识别语言",selection:$language) {
            ForEach(SpeechLanguage.allCases,id:\.self) { Text($0.rawValue).tag($0) }
        }
    }

    var body: some View {
        Button { voice.prepare(language); presented = true } label: {
            Image(systemName:"mic").frame(width:44,height:44)
        }.accessibilityLabel("语音输入")
        .accessibilityValue(voice.authorized ? "已授权" : "未授权")
        .accessibilityHint("长按选择识别语言")
        .contextMenu { languages }
        .sheet(isPresented:$presented,onDismiss:voice.reset) {
            VStack(alignment:.leading,spacing:10) {
                HStack {
                    Text("语音输入").font(.bar)
                    Spacer()
                    Button("取消") { voice.reset(); presented = false }.frame(minWidth:44,minHeight:44)
                }
                if let failure = voice.draft.failure {
                    ErrorBanner(text:failure)
                }
                switch voice.draft.phase {
                case .ready:
                    if voice.showSettings, let url = URL(string:UIApplication.openSettingsURLString) {
                        Link("前往设置",destination:url).buttonStyle(ActionStyle())
                    } else {
                        languages.pickerStyle(.segmented)
                            .onChange(of:language) { _, selected in voice.prepare(selected) }
                        let local = voice.local
                        let prompt = voice.draft.id
                        Text(local ? "在设备上转写。首次录音需允许麦克风和语音识别。" : "当前语言无法在本机转写，系统识别可能会将音频发送至 Apple。")
                        Text("最长录音 60 秒，转写后可编辑。").font(.meta).foregroundStyle(Color.muted)
                        Button(local ? "开始录音" : "使用系统识别录音") {
                            Task { await voice.start(localOnly:local,prompt:prompt) }
                        }.buttonStyle(ActionStyle())
                    }
                case .requesting:
                    ProgressView("正在确认录音权限…")
                case .recording, .transcribing:
                    if let start = voice.started {
                        HStack {
                            Image(systemName:"waveform").foregroundStyle(Color.running)
                            Text(voice.local ? "本地录音中" : "录音中")
                            Text(start,style:.timer).monospacedDigit()
                        }
                    } else { ProgressView("正在转写…") }
                    ScrollView { Text(voice.draft.text).frame(maxWidth:.infinity,alignment:.leading) }
                    if voice.draft.phase == .recording {
                        Button("完成录音") { voice.stop() }.buttonStyle(ActionStyle())
                    }
                case .editing:
                    TextField("编辑转写结果",text:$voice.draft.text,axis:.vertical)
                        .lineLimit(2...8).textFieldStyle(.roundedBorder)
                    Button("加入草稿") {
                        guard let text = voice.draft.appending(to:draft) else { return }
                        draft = text
                        presented = false
                    }.disabled(voice.draft.accepted == nil).buttonStyle(ActionStyle())
                }
                Spacer(minLength:0)
            }.font(.copy).padding(.horizontal,16).presentationDetents(heights)
            .presentationBackground(Color.surface)
            .task { if voice.authorized && voice.local { await voice.start(localOnly:true,prompt:voice.draft.id) } }
            .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.interruptionNotification)) { note in
                if note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue {
                    voice.interrupt()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.routeChangeNotification)) { note in
                if note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                    voice.interrupt()
                }
            }
            .task(id:voice.draft.phase) {
                do {
                    switch voice.draft.phase {
                    case .recording: try await Task.sleep(for:.seconds(60)); voice.stop()
                    case .transcribing: try await Task.sleep(for:.seconds(15)); voice.timeout()
                    default: break
                    }
                } catch {}
            }
        }
        .onDisappear { voice.reset() }
        .onChange(of:scene) { _, state in
            if state == .active && presented && voice.showSettings {
                voice.prepare(language)
            } else if state == .background {
                if voice.draft.phase == .requesting { voice.reset(); presented = false }
                else { voice.stop() }
            }
        }
    }
}
#endif
