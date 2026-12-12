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
    @Bindable var store: Workspace
    let roomID: String
    @State private var view: Object?
    @State private var minutes = 180.0
    @State private var enabled = false
    @State private var busy = false
    @State private var message = ""
    var scope: [String:String] {
        if let team = store.teams.first(where:{ $0.text("leaderDMRoomID") == roomID }) {
            return ["team":team.text("name")]
        }
        return ["manager":store.managers.first(where:{ $0.text("roomID") == roomID })?["name"]?.string ?? "default"]
    }
    var body: some View {
        VStack(alignment:.leading) {
            if view != nil {
                Toggle("主动提醒",isOn:$enabled)
                HStack {
                    TextField("分钟",value:$minutes,format:.number).frame(width:78)
                    Text("分钟")
                    Button("保存") { Task { await update(write:true) } }
                        .disabled(busy || !(0.5...525600).contains(minutes))
                }
            }
            if !message.isEmpty { Text(message).font(.caption) }
            Button("重新读取提醒设置") { Task { await update(write:false) } }.disabled(busy)
        }.task { await update(write:false) }
    }
    func update(write: Bool) async {
        guard let s = store.session,!busy else { return }
        busy = true
        defer { busy = false }
        do {
            var body: Object?
            if write,let view {
                body = ["owner":.string(view.text("owner")),"revision":.string(view.text("revision")),
                        "enabled":.bool(enabled),"everySeconds":.number((minutes * 60).rounded())]
            }
            let info = try await store.api.controllerJSON(s,["assistant","context"],query:scope,method:write ? "PUT" : "GET",body:body)
            guard info.text("roomId") == roomID,let context = info["context"]?.object else {
                view = nil; message = "当前会话暂不支持提醒设置"; return
            }
            view = info
            minutes = Double(context["everySeconds"]?.bytes ?? 0) / 60
            enabled = context["enabled"] == .bool(true)
            message = write ? "已保存" : ""
        } catch APIError.http(409,_) { message = "设置已在其他端更新，请重新读取。" }
        catch { message = error.localizedDescription }
    }
}
