import SwiftUI
import ATCore
import AVFoundation
import Speech

struct VoiceSession {
    enum Phase: Equatable {
        case idle, authorizing, recording(Date), transcribing, ready, failed(String)
    }
    private(set) var cloud = false
    private(set) var phase = Phase.idle
    private(set) var text = ""
    private(set) var id = UUID()

    var canInsert: Bool {
        switch phase {
        case .ready,.failed: return !text.isEmpty
        default: return false
        }
    }
    var holdsSend: Bool {
        switch phase {
        case .idle: return false
        case .failed: return canInsert
        default: return true
        }
    }
    mutating func begin(cloud:Bool = false) -> UUID {
        self = VoiceSession()
        self.cloud = cloud
        phase = .authorizing
        return id
    }
    mutating func record(_ key:UUID,at start:Date) {
        guard id == key,phase == .authorizing else { return }
        phase = .recording(start)
    }
    mutating func stop() {
        if case .recording = phase { phase = .transcribing }
    }
    mutating func result(_ key:UUID,text:String?,final:Bool,failed:Bool) {
        guard key == id else { return }
        switch phase {
        case .recording,.transcribing: break
        default: return
        }
        let cleaned = text?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        if !cleaned.isEmpty { self.text = cleaned }
        if failed {
            fail(key,message:"转写中断")
        } else if final {
            if !cleaned.isEmpty { phase = .ready }
            else { phase = .failed(self.text.isEmpty ? "未识别到语音，请重试。" : "未收到完整转写") }
        }
    }
    mutating func fail(_ key:UUID,message:String) {
        guard id == key else { return }
        phase = .failed(message)
    }
    mutating func cancel() { self = VoiceSession() }
    mutating func insert(into draft:inout Draft) {
        guard canInsert else { return }
        if !draft.text.isEmpty && !draft.text.hasSuffix("\n") { draft.text += "\n" }
        draft.text += text
        draft.transaction = UUID().uuidString
        cancel()
    }
}

@MainActor @Observable final class VoiceInput {
    private let engine = AVAudioEngine()
    private var recognition: SFSpeechRecognitionTask?
    private var finishInput: (() -> Void)?
    private var transcription: Task<Void,Never>?
    private var timeout: Task<Void,Never>?
    private var upload: (() async throws -> String)?
    private(set) var session = VoiceSession()

    func start(cloud:DashboardSpeech?,language:SpeechLanguage) async {
        guard !session.holdsSend else { return }
        let key = session.begin(cloud:cloud != nil)
        if let cloud {
            let access = await cloud.access()
            guard session.id == key else { return }
            guard access == .available else { session.fail(key,message:access.hint); return }
        }
        let mic = await AVCaptureDevice.requestAccess(for:.audio)
        guard session.id == key else { return }
        guard mic else { session.fail(key,message:"请在系统设置中允许麦克风访问。"); return }
        let input = engine.inputNode
        let format = input.outputFormat(forBus:0)
        guard format.channelCount > 0 && format.sampleRate > 0 else {
            session.fail(key,message:"未找到可用麦克风。"); return
        }
        if let cloud {
            guard let wav = SpeechWAV(format:format) else {
                session.fail(key,message:"无法转换麦克风音频。"); return
            }
            guard record(key,format:format,append:wav.append,finish:{}) else { return }
            upload = { try await cloud.transcribe(wav.data(),language:language) }
            return
        }
        #if compiler(>=6.2)
        if #available(macOS 26.0,*),let local = await LocalSpeech(format:format,language:language) {
            guard session.id == key,record(key,format:format,append:local.append,finish:local.finish) else { return }
            transcription = Task { [weak self] in
                do {
                    let text = try await local.transcribe { [weak self] partial in
                        self?.session.result(key,text:partial,final:false,failed:false)
                    }
                    self?.receive(key,text:text,final:true,failed:false)
                } catch {
                    self?.receive(key,text:nil,final:false,failed:true)
                }
            }
            return
        }
        #endif
        guard session.id == key else { return }
        let permission = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning:$0) }
        }
        guard session.id == key else { return }
        guard permission == .authorized else { session.fail(key,message:"请在系统设置中允许语音识别。"); return }
        guard let recognizer = SFSpeechRecognizer(locale:Locale(identifier:language == .en ? "en-US" : "zh-CN")),
              recognizer.isAvailable,recognizer.supportsOnDeviceRecognition else {
            session.fail(key,message:"此语言的本地识别不可用，请切换语言或继续打字。"); return
        }
        let audio = SFSpeechAudioBufferRecognitionRequest()
        audio.requiresOnDeviceRecognition = true
        audio.shouldReportPartialResults = true
        guard record(key,format:format,append:audio.append,finish:audio.endAudio) else { return }
        recognition = recognizer.recognitionTask(with:audio) { [weak self] result,error in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal == true
            Task { @MainActor in
                self?.receive(key,text:text,final:final,failed:error != nil)
            }
        }
    }

    private func record(_ key:UUID,format:AVAudioFormat,append:@escaping (AVAudioPCMBuffer)->Void,finish:@escaping ()->Void) -> Bool {
        guard engine.inputNode.outputFormat(forBus:0) == format else {
            session.fail(key,message:"麦克风已切换，请重新录音。"); return false
        }
        finishInput = finish
        engine.inputNode.installTap(onBus:0,bufferSize:1024,format:format) { buffer,_ in append(buffer) }
        do { engine.prepare(); try engine.start() }
        catch { endAudio(); session.fail(key,message:error.localizedDescription); return false }
        session.record(key,at:Date())
        timeout = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(60)) } catch { return }
            guard self?.session.id == key else { return }
            self?.stop()
        }
        return true
    }

    private func receive(_ key:UUID,text:String?,final:Bool,failed:Bool) {
        guard session.id == key else { return }
        session.result(key,text:text,final:final,failed:failed)
        if final || failed {
            endAudio()
            timeout?.cancel()
            recognition = nil
            transcription = nil
        }
    }

    private func endAudio() {
        guard let finishInput else { return }
        engine.inputNode.removeTap(onBus:0)
        if engine.isRunning { engine.stop() }
        finishInput()
        self.finishInput = nil
    }

    func stop() {
        guard case .recording = session.phase else { return }
        session.stop()
        timeout?.cancel()
        endAudio()
        let key = session.id
        // Only an explicit stop or the recording limit can submit audio. Cancel never calls upload.
        if let upload {
            self.upload = nil
            transcription = Task { [weak self] in
                do {
                    let text = try await upload()
                    self?.receive(key,text:text,final:true,failed:false)
                } catch {
                    guard let self,self.session.id == key else { return }
                    self.session.fail(key,message:DashboardSpeech.failure(error))
                    self.transcription = nil
                }
            }
            return
        }
        timeout = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(15)) } catch { return }
            guard let self,self.session.id == key,self.session.phase == .transcribing else { return }
            self.session.fail(key,message:"转写超时")
            self.cancelRecognition()
        }
    }
    func cancel() {
        session.cancel()
        upload = nil
        timeout?.cancel()
        endAudio()
        cancelRecognition()
    }
    private func cancelRecognition() {
        transcription?.cancel()
        transcription = nil
        recognition?.cancel()
        recognition = nil
    }
    func insert(into draft:inout Draft) {
        session.insert(into:&draft)
    }
}

struct VoicePanel: View {
    let state: VoiceSession
    let cancel: () -> Void
    let stop: () -> Void
    let insert: () -> Void

    var body: some View {
        if state.phase != .idle {
            VStack(alignment:.leading,spacing:4) {
                HStack(spacing:8) {
                    switch state.phase {
                    case .idle: EmptyView()
                    case .authorizing:
                        ProgressView()
                        Text("等待授权…")
                    case .recording(let start):
                        Label(state.cloud ? "百炼录音" : "本地录音",systemImage:"waveform").foregroundStyle(Color.danger)
                        Text(start,style:.timer).monospacedDigit().fixedSize()
                        Text("/ 1:00").foregroundStyle(.secondary)
                    case .transcribing:
                        ProgressView()
                        Text(state.cloud ? "正在通过百炼转写…" : "正在本地转写…")
                    case .ready: Text("转写完成").foregroundStyle(.secondary)
                    case .failed(let message): Text(message).foregroundStyle(Color.danger)
                    }
                    Spacer(minLength:0)
                    Button(state.holdsSend ? "取消" : "关闭",action:cancel)
                    if case .recording = state.phase { Button("结束录音",action:stop) }
                    if state.canInsert {
                        Button(state.phase == .ready ? "插入草稿" : "保留部分文字",action:insert)
                            .buttonStyle(Primary()).fixedSize()
                    }
                }
                if !state.text.isEmpty { Text(state.text).lineLimit(3).textSelection(.enabled) }
            }.font(.system(size:13)).controlSize(.small)
        }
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
                if changes == nil { Text("请输入 0.5 至 525600 分钟").font(.caption).foregroundStyle(Color.danger) }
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
