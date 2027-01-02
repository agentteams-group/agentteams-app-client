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
    var live = LiveDictation()
    var preview: String {
        let parts = live.split(text)
        return parts.prefix + parts.tail
    }
    private(set) var id = UUID()

    private var requestedSend = false
    var shouldSend:Bool { requestedSend && phase == .ready && canInsert && VoiceDraftCommand.content(text) == nil }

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
    mutating func stop(send:Bool = false) {
        guard case .recording = phase else { return }
        requestedSend = send
        phase = .transcribing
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
        let content = VoiceDraftCommand.content(text) ?? preview
        guard !content.isEmpty else { cancel(); return }
        if !draft.text.isEmpty && !draft.text.hasSuffix("\n") { draft.text += "\n" }
        draft.text += content
        draft.transaction = UUID().uuidString
        cancel()
    }
}

@MainActor @Observable final class VoiceInput {
    private static weak var active: VoiceInput?
    private let engine = AVAudioEngine()
    private var recognition: SFSpeechRecognitionTask?
    private var finishInput: (() -> Void)?
    private var transcription: Task<Void,Never>?
    private var timeout: Task<Void,Never>?
    private var upload: (() async throws -> String)?
    private(set) var session = VoiceSession()
    private(set) var levels = Array(repeating:CGFloat(0),count:10)

    typealias Correction = @MainActor (String, @escaping @MainActor @Sendable (String) -> Void) async throws -> String
    private var correct: Correction?
    private var ticker: Task<Void,Never>?
    private var pending: Task<Void,Never>?
    private var deadline: Task<Void,Never>?
    private var partial: String?
    private var finishing = false

    private func resetCorrection() {
        ticker?.cancel(); ticker = nil
        pending?.cancel(); pending = nil
        deadline?.cancel(); deadline = nil
        partial = nil
        pendingRaw = nil
        finishing = false
        correct = nil
    }

    private func tick(_ key: UUID) {
        guard session.id == key, let correct, pending == nil else { return }
        let text = session.text
        let next = session.live.next(text)
        let raw = finishing ? session.live.split(text).tail : (next ?? "")
        guard !raw.isEmpty else {
            if finishing { commit(key) }
            return
        }
        let offset = text.count - session.live.split(text).tail.count
        if !DictationTerms.needsCorrection(raw) {
            session.live.accept(raw:raw,fixed:raw,current:text)
            if finishing { commit(key) }
            return
        }
        pendingPrefix = String(text.prefix(offset))
        pendingRaw = raw
        partial = nil
        pending = Task { [weak self] in
            let fixed = try? await correct(raw) { [weak self] value in
                guard let self, !Task.isCancelled, self.session.id == key else { return }
                self.partial = value
            }
            guard let self, !Task.isCancelled, self.session.id == key else { return }
            if !self.finishing { self.deadline?.cancel() }
            self.pending = nil
            let current = self.session.text
            if current.hasPrefix(self.pendingPrefix + raw) {
                self.session.live.accept(raw:raw,fixed:fixed ?? self.partial ?? raw,current:current)
            }
            self.partial = nil
            if self.finishing { self.tick(key) }
        }
        if !finishing {
            setDeadline(key,raw:raw)
        }
    }

    private func setDeadline(_ key:UUID,raw:String) {
        deadline?.cancel()
        deadline = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(max(1,(raw.count + 49)/50))) } catch { return }
            guard let self,self.session.id == key else { return }
            self.pending?.cancel()
            self.pending = nil
            if let segment = self.pendingRaw, self.session.text.hasPrefix(self.pendingPrefix + segment) {
                self.session.live.accept(raw:segment,fixed:self.partial ?? segment,current:self.session.text)
            }
            self.partial = nil
            if self.finishing { self.commit(key) }
        }
    }
    private var pendingRaw:String?
    private var pendingPrefix = ""

    private func commit(_ key:UUID) {
        guard key == session.id, finishing else { return }
        resetCorrection()
        session.result(key,text:session.text,final:true,failed:false)
    }

    func start(cloud:CoreSpeech?,language:SpeechLanguage,correction:Correction? = nil) async {
        guard !session.holdsSend else { return }
        resetCorrection()
        correct = language == .en ? nil : correction
        let key = session.begin(cloud:cloud != nil)
        if let active = Self.active, active !== self, active.session.holdsSend {
            session.fail(key,message:"请先结束当前语音输入。")
            return
        }
        Self.active = self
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
        levels = Array(repeating:0,count:10)
        engine.inputNode.installTap(onBus:0,bufferSize:2048,format:format) { [weak self] buffer,_ in
            append(buffer)
            guard let samples = buffer.floatChannelData?[0],buffer.frameLength > 0 else { return }
            var peak:Float = 0
            for i in stride(from:0,to:Int(buffer.frameLength),by:8) { peak = max(peak,abs(samples[i])) }
            let height = CGFloat(min(1,sqrt(peak) * 2))
            Task { @MainActor [weak self] in
                guard let self,self.session.id == key,case .recording = self.session.phase else { return }
                self.levels.removeFirst()
                self.levels.append(height)
            }
        }
        do { engine.prepare(); try engine.start() }
        catch { endAudio(); session.fail(key,message:error.localizedDescription); return false }
        session.record(key,at:Date())
        if correct != nil {
            ticker = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for:.seconds(3)) } catch { return }
                    guard let self, self.session.id == key, case .recording = self.session.phase else { return }
                    self.tick(key)
                }
            }
        }
        timeout = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(60)) } catch { return }
            guard self?.session.id == key else { return }
            self?.stop()
        }
        return true
    }

    private func receive(_ key:UUID,text:String?,final:Bool,failed:Bool) {
        guard session.id == key else { return }
        guard !finishing else { return }
        switch session.phase {
        case .recording,.transcribing: break
        default: return
        }
        if final, !failed, correct != nil, let text, !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
            ticker?.cancel()
            if case .recording = session.phase { session.stop() }
            session.result(key,text:text,final:false,failed:false)
            finishing = true
            let tail = session.live.split(session.text).tail
            setDeadline(key,raw:tail)
            tick(key)
        } else {
            if final || failed { resetCorrection() }
            session.result(key,text:text,final:final,failed:failed)
        }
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

    func stop(send:Bool = false) {
        guard case .recording = session.phase else { return }
        session.stop(send:send)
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
                    self.session.fail(key,message:CoreSpeech.failure(error))
                    self.transcription = nil
                }
            }
            return
        }
        timeout = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(15)) } catch { return }
            guard let self,self.session.id == key,self.session.phase == .transcribing else { return }
            self.resetCorrection()
            self.session.fail(key,message:"转写超时")
            self.cancelRecognition()
        }
    }
    func cancel() {
        resetCorrection()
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
    let levels:[CGFloat]
    let cancel: () -> Void
    let stop: () -> Void
    let send: () -> Void
    let insert: () -> Void

    var body: some View {
        HStack(spacing:8) {
            Button(action:cancel) { Image(systemName:"xmark").frame(width:22,height:24) }
                .buttonStyle(.plain).accessibilityLabel("取消语音输入")
            switch state.phase {
            case .idle: EmptyView()
            case .authorizing,.transcribing:
                ProgressView().controlSize(.small)
                Text(state.phase == .authorizing ? "准备录音…" : "正在转写…")
                Spacer()
            case .recording(let start):
                Text(state.text.isEmpty ? "正在聆听…" : state.preview).truncationMode(.head)
                    .foregroundStyle(state.text.isEmpty ? Color.muted : .primary)
                Spacer(minLength:0)
                Text(start,style:.timer).monospacedDigit().fixedSize().font(.caption)
                HStack(spacing:2) {
                    ForEach(levels.indices,id:\.self) { index in
                        Capsule().fill(Color.muted).frame(width:2,height:3 + levels[index] * 15)
                    }
                }.accessibilityHidden(true)
                Button(action:stop) { Image(systemName:"stop.fill").frame(width:22,height:24) }
                    .buttonStyle(.plain).help("停止录音并编辑").accessibilityLabel("停止录音并编辑")
                Button("发送",action:send).buttonStyle(Primary()).fixedSize()
            case .ready:
                Text(state.preview).lineLimit(1)
                Spacer()
                Button("插入草稿",action:insert)
            case .failed(let message):
                Text(message).foregroundStyle(Color.danger).help(message)
                Spacer()
                if state.canInsert { Button("保留部分文字",action:insert).fixedSize() }
            }
        }.lineLimit(1).font(.system(size:16)).frame(minHeight:28)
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
