import Foundation

struct SpeechDraft {
    enum Phase { case ready, requesting, recording, transcribing, editing }
    let id = UUID()
    var phase: Phase = .ready
    var text = ""
    var failure: String?
    var accepted: String? {
        guard phase == .editing, !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }

    mutating func receive(id: UUID, text: String, final: Bool) {
        guard id == self.id, phase == .recording || phase == .transcribing else { return }
        if !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { self.text = text }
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
    private let engine = AVAudioEngine()
    private let recognizer = SFSpeechRecognizer(locale:.current)
    private var job: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var active = false
    var local: Bool { recognizer?.supportsOnDeviceRecognition == true }
    var canStartImmediately: Bool {
        local && SFSpeechRecognizer.authorizationStatus() == .authorized && AVAudioApplication.shared.recordPermission == .granted
    }

    func start() async {
        guard draft.phase == .ready else { return }
        draft = SpeechDraft()
        draft.phase = .requesting
        let id = draft.id
        let permission = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning:$0) }
        }
        guard draft.id == id else { return }
        guard permission == .authorized else { draft.fail("请在系统设置中允许语音识别。"); return }
        let microphone = await AVAudioApplication.requestRecordPermission()
        guard draft.id == id else { return }
        guard microphone else { draft.fail("请在系统设置中允许使用麦克风。"); return }
        guard let recognizer, recognizer.isAvailable else { draft.fail("语音识别暂不可用，请重试或输入文字。"); return }
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.record,mode:.measurement)
            try audio.setActive(true)
            active = true
            let input = engine.inputNode
            let format = input.outputFormat(forBus:0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw URLError(.resourceUnavailable) }
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = local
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
            engine.stop()
            engine.inputNode.removeTap(onBus:0)
            request.endAudio()
            self.request = nil
        }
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

    func reset() { draft = SpeechDraft(); release() }

    func timeout() {
        guard draft.phase == .transcribing else { return }
        draft.fail("转写超时，请检查识别结果或重试。")
        release()
    }
}

struct VoiceButton: View {
    @State private var voice = SpeechInput()
    @State private var presented = false
    @Binding var draft: String
    @Environment(\.scenePhase) private var scene
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo:.caption) private var promptHeight: CGFloat = 184

    private var heights: Set<PresentationDetent> {
        guard !textSize.isAccessibilitySize else { return [.large] }
        if voice.draft.phase == .ready && voice.draft.failure == nil {
            return [.height(promptHeight),.large]
        }
        return [.medium,.large]
    }

    var body: some View {
        Button { presented = true } label: {
            Image(systemName:"mic").frame(width:44,height:44)
        }.accessibilityLabel("语音输入")
        .sheet(isPresented:$presented,onDismiss:voice.reset) {
            VStack(alignment:.leading,spacing:10) {
                HStack {
                    Text("语音输入").font(.bar)
                    Spacer()
                    Button("取消") { voice.reset(); presented = false }.frame(minWidth:44,minHeight:44)
                }
                if let failure = voice.draft.failure { ErrorBanner(text:failure) }
                switch voice.draft.phase {
                case .ready:
                    Text(voice.local ? "在设备上转写。首次录音需允许麦克风和语音识别。" : "当前语言无法在本机转写，系统识别可能会将音频发送至 Apple。")
                    Text("最长录音 60 秒，转写后可编辑。").font(.meta).foregroundStyle(Color.muted)
                    Button(voice.local ? "开始录音" : "使用系统识别录音") { Task { await voice.start() } }.buttonStyle(ActionStyle())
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
                        guard let text = voice.draft.accepted else { return }
                        draft += text
                        presented = false
                    }.disabled(voice.draft.accepted == nil).buttonStyle(ActionStyle())
                }
                Spacer(minLength:0)
            }.font(.copy).padding(.horizontal,16).presentationDetents(heights)
            .presentationBackground(Color.surface)
            .task { if voice.canStartImmediately { await voice.start() } }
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
            if state == .background {
                if voice.draft.phase == .requesting { voice.reset(); presented = false }
                else { voice.stop() }
            }
        }
    }
}
#endif
