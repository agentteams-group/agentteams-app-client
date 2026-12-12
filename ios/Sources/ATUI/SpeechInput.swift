#if os(iOS)
import SwiftUI
import Speech
import AVFoundation

@MainActor @Observable
final class SpeechInput {
    var text = ""
    var started: Date?
    var failure: String?
    var busy = false
    private let engine = AVAudioEngine()
    private var job: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var generation = UUID()

    func start() async {
        guard !busy else { return }
        busy = true
        failure = nil
        let id = generation
        let permission = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard id == generation else { return }
        guard permission == .authorized, await AVAudioApplication.requestRecordPermission() else {
            failure = "请在系统设置中允许麦克风与语音识别。"; busy = false; return
        }
        guard id == generation else { return }
        guard let recognizer = SFSpeechRecognizer(locale: .current), recognizer.isAvailable else {
            failure = "语音识别暂不可用，请重试或输入文字。"; busy = false; return
        }
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.record, mode: .measurement)
            try audio.setActive(true)
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw URLError(.resourceUnavailable) }
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
            request.shouldReportPartialResults = true
            self.request = request
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
            try engine.start()
            started = Date()
            job = recognizer.recognitionTask(with: request) { [weak self] result, error in
                Task { @MainActor in
                    guard let self, self.generation == id else { return }
                    if let result { self.text = result.bestTranscription.formattedString }
                    if error != nil || result?.isFinal == true {
                        if self.text.isEmpty { self.failure = "未识别到文字，可以重试。" }
                        self.finish()
                    }
                }
            }
        } catch { failure = error.localizedDescription; finish() }
    }

    func finish() {
        generation = UUID()
        if let request {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            request.endAudio()
            self.request = nil
        }
        job?.cancel(); job = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        busy = false; started = nil
    }
}

struct VoiceButton: View {
    @State private var voice = SpeechInput()
    @Binding var draft: String
    @Environment(\.scenePhase) private var scene
    var body: some View {
        Button { Task { await voice.start() } } label: {
            Image(systemName: "mic").frame(width: 44, height: 44)
        }.accessibilityLabel("语音输入")
        .sheet(isPresented: Binding(get: { voice.busy || !voice.text.isEmpty || voice.failure != nil }, set: {
            if !$0 { reset() }
        })) {
            VStack(alignment: .leading, spacing: 12) {
                if let start = voice.started { HStack { Text("录音中"); Text(start, style: .timer) } }
                if let failure = voice.failure { ErrorBanner(text: failure) }
                ScrollView { Text(voice.text).frame(maxWidth: .infinity, alignment: .leading) }
                HStack {
                    Button("取消") { reset() }.buttonStyle(ActionStyle(primary: false))
                    Spacer()
                    Button("加入草稿") { draft += voice.text; reset() }.disabled(voice.text.isEmpty).buttonStyle(ActionStyle())
                }
            }.padding().presentationDetents([.medium])
        }
        .onDisappear { if voice.busy { reset() } }
        .onChange(of: scene) { _, state in if state == .background && voice.busy { voice.finish() } }
    }
    private func reset() { voice.finish(); voice.text = ""; voice.failure = nil }
}
#endif
