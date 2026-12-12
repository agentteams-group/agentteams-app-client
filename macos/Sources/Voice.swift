import SwiftUI
import ATCore
import AVFoundation
import Speech

@MainActor @Observable final class VoiceInput {
    private let engine = AVAudioEngine()
    private var recognition: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var tap = false
    private var generation = UUID()
    var transcript = ""
    var started: Date?
    var preparing = false
    var failure: String?

    func start() async {
        cancel()
        preparing = true
        let key = generation
        let permission = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning:$0) }
        }
        guard generation == key else { return }
        let mic = permission == .authorized ? await AVCaptureDevice.requestAccess(for:.audio) : false
        guard generation == key else { return }
        preparing = false
        guard mic else { failure = "请在系统设置中允许麦克风和语音识别。"; return }
        guard let recognizer = SFSpeechRecognizer(locale:Locale(identifier:"zh-CN")),
              recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            failure = "当前设备暂不支持本地中文识别，可继续打字。"; return
        }
        let input = engine.inputNode
        let format = input.outputFormat(forBus:0)
        guard format.channelCount > 0 && format.sampleRate > 0 else { failure = "未找到可用麦克风。"; return }
        let audio = SFSpeechAudioBufferRecognitionRequest()
        audio.requiresOnDeviceRecognition = true
        audio.shouldReportPartialResults = true
        request = audio
        input.installTap(onBus:0,bufferSize:1024,format:format) { buffer,_ in audio.append(buffer) }
        tap = true
        do { engine.prepare(); try engine.start() }
        catch { cancel(); failure = error.localizedDescription; return }
        started = Date()
        recognition = recognizer.recognitionTask(with:audio) { [weak self] result,error in
            let text = result?.bestTranscription.formattedString
            let finished = result?.isFinal == true || error != nil
            Task { @MainActor in
                guard let self,self.generation == key else { return }
                if let text { self.transcript = text }
                if finished {
                    self.stop()
                    if self.transcript.isEmpty { self.failure = "未识别到语音，请重试。" }
                }
            }
        }
    }
    func stop() {
        if tap { engine.inputNode.removeTap(onBus:0); tap = false }
        if engine.isRunning { engine.stop() }
        request?.endAudio()
        request = nil
        started = nil
    }
    func cancel() {
        generation = UUID()
        stop()
        recognition?.cancel()
        recognition = nil
        transcript = ""; failure = nil; preparing = false
    }
}

struct ReminderSettings: View {
    let store: Workspace
    let roomID: String
    let scope: ReminderScope
    @State private var view: ReminderContext?
    @State private var minutes = ""
    @State private var enabled = false
    @State private var busy = false
    @State private var message = ""

    var changes: Object? {
        guard let value = Double(minutes) else { return nil }
        return view?.changes(enabled:enabled,minutes:value)
    }
    var body: some View {
        VStack(alignment:.leading,spacing:7) {
            if view != nil {
                Toggle("主动提醒",isOn:$enabled).toggleStyle(.switch).controlSize(.small)
                HStack {
                    TextField("分钟",text:$minutes).frame(width:78).disabled(!enabled)
                    Text("分钟")
                    Button("保存") { if let changes { Task { await update(changes) } } }
                        .disabled(changes == nil)
                }
                if changes == nil { Text("请输入 0.5 至 525600 分钟").font(.caption).foregroundStyle(.orange) }
            }
            if busy { ProgressView(view == nil ? "读取提醒设置…" : "保存中…").controlSize(.small) }
            if !message.isEmpty { Text(message).font(.caption) }
            Button("重新读取提醒设置") { Task { await update() } }
        }.disabled(busy).task { await update() }
    }

    func update(_ changes:Object? = nil) async {
        guard let s = store.session,!busy,store.reminderScope(roomID) == scope else { return }
        busy = true; message = ""
        if changes == nil { view = nil }
        defer { busy = false }
        do {
            let current = try await store.api.reminders(s,scope:scope,room:roomID,changes:changes)
            guard !Task.isCancelled,store.session?.id == s.id else { return }
            view = current
            minutes = current.seconds % 60 == 0 ? String(current.seconds / 60) : String(Double(current.seconds) / 60)
            enabled = current.enabled
            message = changes == nil ? "" : "已保存"
        } catch APIError.http(409,_) {
            view = nil; message = "其他端已更新提醒或助手已更换，请重新读取后再修改。"
        } catch APIError.http(403,_) {
            view = nil; message = "只有该会话的管理员可调整提醒。"
        } catch APIError.invalidResponse {
            view = nil; message = "会话或设置已变化，请重新读取。"
        } catch { if !Task.isCancelled { message = error.localizedDescription } }
    }
}
