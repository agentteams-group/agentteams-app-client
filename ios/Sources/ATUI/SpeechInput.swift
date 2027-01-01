import Foundation
import ATCore
import SwiftUI
import AVFoundation
import Accelerate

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

// Each recognition request owns a disjoint range of PCM frames. Text is
// provisional only within that request. Never infer boundaries from words.
struct DictationTranscript {
    private(set) var committed = ""
    private var current = ""
    var text: String {
        guard let a = committed.last, let b = current.first else { return committed + current }
        let space = a.isASCII && b.isASCII && !a.isWhitespace && !b.isPunctuation
        return committed + (space ? " " : "") + current
    }
    mutating func update(_ raw:String) {
        let value = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        if !value.isEmpty { current = value }
    }
    mutating func commit() {
        committed = text
        current = ""
    }
}

struct SpeechWindow {
    enum Action { case accumulate, start, seal, discardSilence }
    private var elapsed = 0.0
    private var quiet = 0.0
    private(set) var voiced = false

    mutating func ingest(rms:Float, seconds:Double) -> Action {
        elapsed += seconds
        let onset = !voiced && rms >= 0.004
        voiced = voiced || onset
        quiet = rms < 0.004 ? quiet + seconds : 0
        if !voiced && elapsed >= 1 { return .discardSilence }
        // Cut in a pause, before the recognizer can reset its own context.
        // Also bound uninterrupted audio below the recognition session limit.
        if voiced && (quiet >= 0.85 || (elapsed >= 35 && quiet >= 0.2) || elapsed >= 48) { return .seal }
        return onset ? .start : .accumulate
    }
}

// Keep recognition and correction separate. The recognizer can revise any
// earlier word. Reuse only consecutive segments that still match verbatim.
struct LiveDictation {
    private var segments: [(raw:String, fixed:String)] = []

    func split(_ text:String) -> (prefix:String, tail:String) {
        var rest = text[...]
        var prefix = ""
        for segment in segments {
            guard rest.hasPrefix(segment.raw) else { break }
            prefix += segment.fixed
            rest = rest.dropFirst(segment.raw.count)
        }
        return (prefix,String(rest))
    }

    mutating func next(_ text:String) -> String? {
        var rest = text[...]
        var count = 0
        for segment in segments {
            guard rest.hasPrefix(segment.raw) else { break }
            rest = rest.dropFirst(segment.raw.count)
            count += 1
        }
        segments.removeLast(segments.count - count)
        let ready = DictationTerms.readyPrefix(String(rest))
        // Keep a short, unfinished clause with its own context. If a term
        // is already complete, process it on this tick instead of deferring.
        if let end = ready.lastIndex(where:{ "。！？；，,.!?;\n".contains($0) }) {
            let after = ready.index(after:end)
            let rest = String(ready[after...])
            if rest.count < 6 && !DictationTerms.needsCorrection(rest) { return String(ready[...end]) }
        }
        return ready.isEmpty ? nil : ready
    }

    mutating func accept(raw:String, fixed:String, current:String) {
        guard !raw.isEmpty, split(current).tail.hasPrefix(raw) else { return }
        segments.append((raw,fixed))
    }
}

struct SpeechDraft {
    var live = LiveDictation()
    var preview: String {
        let parts = live.split(text)
        return parts.prefix + parts.tail
    }
    func preview(addingTo original:String) -> String {
        let words = preview
        guard !words.isEmpty else { return original }
        return original + (original.last?.isWhitespace == false ? " " : "") + words
    }
    enum Phase { case ready, requesting, recording, transcribing, editing }
    struct SendRequest {
        let route: SendRoute
        let transaction: String?
        var queue: Execution? = nil
    }
    var pendingSend: SendRequest?
    let id = UUID()
    var scope = ""
    var language: SpeechLanguage = .chinese
    var phase: Phase = .ready
    var text = ""
    var failure: String?
    var busy: Bool { phase != .ready }
    var showsRecordingBar: Bool { phase == .recording || phase == .transcribing }
    var accepted: String? {
        let trimmed = text.trimmingCharacters(in:.whitespacesAndNewlines)
        return phase == .editing && !trimmed.isEmpty ? trimmed : nil
    }

    func appending(to original: String) -> String? {
        guard let accepted else { return nil }
        return original + (original.last?.isWhitespace == false ? " " : "") + accepted
    }

    mutating func takeTranscript(for key: String, addingTo original: String, usePartial: Bool = false) -> String? {
        guard scope == key, failure == nil || usePartial, let result = appending(to:original) else { return nil }
        self = SpeechDraft()
        return result
    }

    mutating func finish(send: SendRequest? = nil) {
        guard phase == .recording else { return }
        pendingSend = send
        phase = .transcribing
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
        if value.isEmpty { fail(self.text.isEmpty ? "未识别到文字，可以重试。" : "未收到完整转写，已保留部分文字。") }
    }

    mutating func fail(_ reason: String) {
        pendingSend = nil
        failure = reason
        phase = text.isEmpty ? .ready : .editing
    }
}

// The timeout and the network response race for one draft. Only the winner
// may consume its send intent, including when correction returns no changes.
struct VoiceCorrection {
    static func waitLimit(for transcript:String) -> Duration {
        let count = transcript.trimmingCharacters(in:.whitespacesAndNewlines).count
        return .seconds(max(1,(count + 49) / 50))
    }

    private(set) var id: UUID?
    private(set) var scope = ""
    private(set) var transaction = ""
    private(set) var send: SpeechDraft.SendRequest?

    mutating func begin(scope:String, transaction:String, direct:SpeechDraft.SendRequest?) {
        self = VoiceCorrection(id:UUID(),scope:scope,transaction:transaction)
        if let direct { _ = enqueue(scope:scope,transaction:transaction,route:direct.route,queue:direct.queue) }
    }

    mutating func enqueue(scope:String, transaction:String, route:SendRoute, queue:Execution?) -> Bool {
        guard id != nil, self.scope == scope, self.transaction == transaction else { return false }
        if send == nil { send = .init(route:route,transaction:transaction,queue:queue) }
        return true
    }

    mutating func consume(_ token:UUID, scope:String, transaction:String) -> Bool {
        guard id == token, self.scope == scope, self.transaction == transaction else { return false }
        self = VoiceCorrection()
        return true
    }
}

@MainActor @Observable
final class SpeechWaveform {
    private(set) var speechTick = 0
    private(set) var heights = [CGFloat](repeating:2,count:40)
    @ObservationIgnored private var interval = 0.0
    @ObservationIgnored private var peak: Float = 0

    nonisolated static func rms(_ buffer: AVAudioPCMBuffer) -> Float {
        guard buffer.frameLength > 0, let channel = buffer.floatChannelData?[0] else { return 0 }
        var level: Float = 0
        vDSP_rmsqv(channel,vDSP_Stride(buffer.stride),&level,vDSP_Length(buffer.frameLength))
        return level
    }

    func receive(rms: Float, seconds: Double) {
        peak = max(peak,rms)
        interval += seconds
        guard interval >= 0.05 else { return }
        interval.formTruncatingRemainder(dividingBy:0.05)
        // Match Dashboard's 50 ms columns, silence floor and 2–22 pt range.
        if peak > 0.016 { speechTick &+= 1 }
        heights.removeFirst()
        heights.append(2 + 20 * CGFloat(sqrt(min(1,max(0,peak - 0.004) * 8))))
        peak = 0
    }
}

// Render provisional speech in the editor slot. The persisted draft stays
// untouched until recognition finishes, so cancellation is lossless.
struct DictationField: View {
    let text: String
    @State private var height: CGFloat = 44
    @ScaledMetric(relativeTo:.body) private var limit: CGFloat = 118

    var body: some View {
        ScrollView {
            Text(text.isEmpty ? "输入消息…" : text)
                .font(.chatBody)
                .foregroundStyle(text.isEmpty ? Color.muted : Color.ink)
                .frame(maxWidth:.infinity,alignment:.leading)
                .padding(.vertical,9)
                .onGeometryChange(for:CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .defaultScrollAnchor(.bottom)
        .scrollBounceBehavior(.basedOnSize)
        .frame(height:min(limit,max(44,height)))
        .accessibilityIdentifier("chat.composer")
    }
}

struct RecordingControls: View {
    let wave: SpeechWaveform
    let started: Date?
    let local: Bool
    let cancel, stop: () -> Void

    var body: some View {
        HStack(spacing:0) {
            Button(action:cancel) {
                Image(systemName:"xmark").font(.system(size:14))
                    .frame(width:44,height:44).contentShape(Rectangle())
            }.accessibilityLabel("取消语音输入")
            Spacer(minLength:0)
            if let started {
                Text(started,style:.timer).font(.meta).monospacedDigit().fixedSize()
                    .foregroundStyle(Color.muted).accessibilityLabel(local ? "本地录音中" : "录音中")
                let heights = wave.heights.suffix(18)
                Canvas { context, size in
                    let pitch = size.width / CGFloat(heights.count)
                    let width = min(2,pitch * 0.55)
                    for (i,height) in heights.enumerated() {
                        let rect = CGRect(x:(CGFloat(i) + 0.5) * pitch - width / 2,
                                          y:(size.height - height) / 2,width:width,height:height)
                        context.fill(Path(roundedRect:rect,cornerRadius:width / 2),with:.color(Color.muted.opacity(0.55)))
                    }
                }.frame(maxWidth:64).frame(height:24).padding(.leading,8).accessibilityHidden(true)
                Button(action:stop) {
                    Image(systemName:"stop.fill").font(.system(size:12)).foregroundStyle(Color.black)
                        .frame(width:32,height:32).background(Color.rgb(0xDADADD),in:Circle())
                        .frame(width:44,height:44).contentShape(Rectangle())
                }.accessibilityLabel("完成录音").accessibilityHint("停止录音并转写")
            } else {
                ProgressView().controlSize(.small).frame(width:44,height:44).accessibilityLabel("正在转写")
            }
        }.buttonStyle(.plain).foregroundStyle(Color.ink)
    }
}

#if os(iOS)
import Speech

// Append and close under the same lock so a buffer can never land in
// both requests or in the gap between them. A pending request buffers
// speech while the previous one is still delivering its final result.
private final class SpeechFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var target: SFSpeechAudioBufferRecognitionRequest?
    private var window = SpeechWindow()
    private var pending: [SFSpeechAudioBufferRecognitionRequest] = []
    private var notify: (@Sendable () -> Void)?
    private var local = false

    func start(_ request:SFSpeechAudioBufferRecognitionRequest, notify:(@Sendable () -> Void)? = nil) {
        lock.lock()
        defer { lock.unlock() }
        target = request
        local = request.requiresOnDeviceRecognition
        self.notify = notify
    }

    func append(_ buffer:AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard let target else { return }
        target.append(buffer)
        guard let notify else { return }
        let seconds = Double(buffer.frameLength) / buffer.format.sampleRate
        switch window.ingest(rms:SpeechWaveform.rms(buffer),seconds:seconds) {
        case .start:
            pending.append(target)
            notify()
        case .seal, .discardSilence:
            target.endAudio()
            rotate()
        case .accumulate: break
        }
    }

    private func rotate() {
        let next = SFSpeechAudioBufferRecognitionRequest()
        next.requiresOnDeviceRecognition = local
        next.shouldReportPartialResults = true
        target = next
        window = SpeechWindow()
    }

    func take() -> SFSpeechAudioBufferRecognitionRequest? {
        lock.lock()
        defer { lock.unlock() }
        return pending.isEmpty ? nil : pending.removeFirst()
    }

    func didFinish(_ request:SFSpeechAudioBufferRecognitionRequest) {
        lock.lock()
        defer { lock.unlock() }
        if request === target { rotate() }
    }

    func finish() {
        lock.lock()
        defer { lock.unlock() }
        target?.endAudio()
        target = nil
        notify = nil
    }
}

@MainActor @Observable
final class SpeechInput {
    var draft = SpeechDraft()
    var presented = false
    var started: Date?
    var waveform = SpeechWaveform()
    private var engine: AVAudioEngine?
    private var recording: SpeechWAV?
    private var recognizer: SFSpeechRecognizer?
    private var job: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var feed = SpeechFeed()
    private var rolling = false
    private var transcript = DictationTranscript()
    private var generation = UUID()
    private var incomplete = false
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

    func prepare(_ language: SpeechLanguage, scope: String) {
        guard draft.phase == .ready else { return }
        draft = SpeechDraft(scope:scope,language:language)
        recognizer = nil
        showSettings = false
        if AVAudioApplication.shared.recordPermission == .denied { denied("使用麦克风"); return }
        if SFSpeechRecognizer.authorizationStatus() == .denied { denied("语音识别"); return }
        recognizer = SFSpeechRecognizer(locale:language.locale)
    }

    func start(localOnly: Bool, prompt: UUID, dictating:Bool = false) async {
        guard draft.phase == .ready, draft.id == prompt, !Task.isCancelled else { return }
        draft = SpeechDraft(scope:draft.scope,language:draft.language)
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
        rolling = dictating
        transcript = DictationTranscript()
        incomplete = false
        capture(recognizer,localOnly:localOnly)
    }

    func startCloud(_ language:SpeechLanguage,scope:String) async {
        guard draft.phase == .ready, !Task.isCancelled else { return }
        draft = SpeechDraft(scope:scope,language:language,phase:.requesting)
        let id = draft.id
        let allowed = await AVAudioApplication.requestRecordPermission()
        guard draft.id == id, !Task.isCancelled else { return }
        guard allowed else { denied("使用麦克风"); return }
        rolling = false
        capture(nil,localOnly:false)
    }

    func transcribeCloud(api:APIClient,session:AccountSession) async {
        guard let recording, draft.phase == .transcribing else { return }
        let id = draft.id
        let language = draft.language == .system ? "auto" : draft.language == .chinese ? "zh" : "en"
        do {
            let text = try await api.transcribeSpeech(recording.data(),language:language,session:session)
            guard id == draft.id, !Task.isCancelled else { return }
            draft.receive(id:id,text:text,final:true)
        } catch {
            guard id == draft.id, !Task.isCancelled else { return }
            draft.fail("百炼转写失败，未发送。请检查 工作区登录、权限和语音配置。")
        }
        self.recording = nil
    }

    private func capture(_ recognizer:SFSpeechRecognizer?,localOnly:Bool) {
        do {
            let audio = AVAudioSession.sharedInstance()
            PreviewAudioSession.beginRecording(self)
            try audio.setCategory(.record,mode:.measurement)
            try audio.setActive(true)
            active = true
            let engine = AVAudioEngine()
            let input = engine.inputNode
            let format = input.outputFormat(forBus:0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw URLError(.resourceUnavailable) }
            let request = recognizer.map { _ in SFSpeechAudioBufferRecognitionRequest() }
            request?.requiresOnDeviceRecognition = localOnly || recognizer?.supportsOnDeviceRecognition == true
            request?.shouldReportPartialResults = true
            let wav = recognizer == nil ? SpeechWAV(format:format) : nil
            guard request != nil || wav != nil else { throw SpeechWAV.Failure.conversion }
            recording = wav
            let feed = SpeechFeed()
            self.feed = feed
            if let request, let recognizer { begin(request,using:recognizer) }
            let wave = SpeechWaveform()
            waveform = wave
            input.installTap(onBus:0,bufferSize:1024,format:format) { buffer, _ in
                feed.append(buffer)
                wav?.append(buffer)
                let level = SpeechWaveform.rms(buffer)
                let seconds = Double(buffer.frameLength) / buffer.format.sampleRate
                Task { @MainActor in wave.receive(rms:level,seconds:seconds) }
            }
            self.engine = engine
            try engine.start()
            if request == nil { started = Date(); draft.phase = .recording }
        } catch { draft.fail("无法开始录音，请检查麦克风。"); release() }
    }

    private func begin(_ initial:SFSpeechAudioBufferRecognitionRequest, using recognizer:SFSpeechRecognizer) {
        self.recognizer = recognizer
        started = Date()
        presented = false
        draft.phase = .recording
        if rolling {
            let id = draft.id
            feed.start(initial) { [weak self] in
                Task { @MainActor in
                    guard let self, self.draft.id == id else { return }
                    self.drain()
                }
            }
        } else {
            feed.start(initial)
            recognize(initial,using:recognizer)
        }
    }

    private func drain() {
        guard job == nil, let recognizer, draft.phase == .recording || draft.phase == .transcribing else { return }
        if let next = feed.take() {
            recognize(next,using:recognizer)
        } else if draft.phase == .transcribing {
            if incomplete { draft.fail("识别曾中断，已保留转写，请核对。") }
            else { draft.receive(id:draft.id,text:transcript.text,final:true) }
            release()
        }
    }

    private func recognize(_ request:SFSpeechAudioBufferRecognitionRequest, using recognizer:SFSpeechRecognizer) {
        self.request = request
        let id = draft.id
        let token = UUID()
        generation = token
        if rolling {
            request.taskHint = .dictation
            request.contextualStrings = ["AgentTeams","Leader","Worker","MCP","QA","Docker","GitHub","PR","架构师","Controller","Harness","Matrix"]
            request.addsPunctuation = true
        }
        job = recognizer.recognitionTask(with:request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString ?? ""
            let final = result?.isFinal == true
            let failed = error != nil
            Task { @MainActor in
                guard let self, self.draft.id == id, self.generation == token,
                      self.draft.phase == .recording || self.draft.phase == .transcribing else { return }
                if self.rolling {
                    self.transcript.update(text)
                    self.draft.receive(id:id,text:self.transcript.text,final:false)
                    guard final || failed, let active = self.request else { return }
                    self.generation = UUID()
                    self.feed.didFinish(active)
                    self.request = nil
                    self.job = nil
                    if !final || text.isEmpty { self.incomplete = true }
                    self.transcript.commit()
                    self.drain()
                    return
                }
                self.draft.receive(id:id,text:text,final:final)
                if failed && !final { self.draft.fail("转写中断，请检查识别结果或重试。") }
                if failed || final { self.release() }
            }
        }
    }

    // Finishing capture must leave recognition alive to deliver the final transcript.
    func stop(send: SpeechDraft.SendRequest? = nil) {
        guard draft.phase == .recording else { return }
        draft.finish(send:send)
        endAudio()
        if rolling { drain() }
    }

    private func endAudio() {
        if PreviewAudioSession.recording === self { PreviewAudioSession.recording = nil }
        engine?.stop()
        engine?.inputNode.removeTap(onBus:0)
        engine = nil
        feed.finish()
        if active {
            try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
            active = false
        }
        started = nil
    }

    private func release() {
        generation = UUID()
        endAudio()
        request = nil
        feed = SpeechFeed()
        recording = nil
        transcript = DictationTranscript()
        job?.cancel(); job = nil
    }

    func interrupt() {
        guard draft.phase == .recording else { return }
        draft.interrupt()
        release()
    }

    func reset() { draft = SpeechDraft(); release(); recognizer = nil; showSettings = false; presented = false }

    func timeout() {
        guard draft.phase == .transcribing else { return }
        draft.fail("转写超时，请检查识别结果或重试。")
        release()
    }
}

struct DictationPreference: View {
    @AppStorage private var enabled: Bool

    static func key(_ session: AccountSession) -> String {
        "speech.\(session.controller.base.absoluteString).\(session.userID).dictation.autoCorrect"
    }

    init(session: AccountSession) {
        _enabled = AppStorage(wrappedValue:true,Self.key(session))
    }

    var body: some View {
        Toggle("中文语音输入自动纠偏",isOn:$enabled)
    }
}

struct VoiceStatus: View {
    let voice: SpeechInput
    let scope, original: String
    let store: AppStore
    let room: String
    @State private var source = ""
    @State private var spoken = ""
    @Binding var correction: VoiceCorrection
    private struct Pending {
        let recording: UUID
        let raw: String
        let offset: Int
        let task: Task<String?, Never>
    }
    @State private var pending: Pending?
    @State private var partial: (id:UUID, text:String)?
    private var requested: UUID? { correction.scope == scope ? correction.id : nil }
    private var automatic: Bool {
        guard let session = store.session else { return false }
        return UserDefaults.standard.object(forKey:DictationPreference.key(session)) as? Bool ?? true
    }
    let apply: (String, SpeechDraft.SendRequest?) -> Void
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        VStack(alignment:.leading,spacing:2) {
            if !voice.presented && voice.draft.scope == scope, let failure = voice.draft.failure {
                if size.isAccessibilitySize {
                    Text(failure).font(.meta).foregroundStyle(Color.waiting).fixedSize(horizontal:false,vertical:true)
                }
                HStack(spacing:6) {
                    if !size.isAccessibilitySize { Text(failure).foregroundStyle(Color.waiting) }
                    Spacer(minLength:0)
                    if voice.draft.accepted != nil {
                        Button("采用片段") { append(usePartial:true) }.buttonStyle(ActionStyle(primary:false))
                    }
                    Button { voice.reset() } label: {
                        Text(voice.draft.busy ? "取消" : "关闭")
                            .frame(minWidth:44,minHeight:44).contentShape(Rectangle())
                    }.accessibilityLabel(voice.draft.busy ? "取消语音输入" : "关闭语音提示")
                }
                if !voice.draft.text.isEmpty {
                    Text(voice.draft.text).lineLimit(size.isAccessibilitySize ? 1 : 2).truncationMode(.head).foregroundStyle(Color.muted)
                }
            }
        }
        .frame(maxWidth:.infinity,alignment:.leading).font(.copy)
        .onDisappear { clearCorrection() }
        .onChange(of:original) { _, text in
            if text != source || text.isEmpty { clearCorrection() }
        }
        .task(id:voice.draft.phase == .recording ? voice.draft.id : nil) {
            guard voice.draft.scope == scope, voice.draft.phase == .recording,
                  voice.draft.language.locale.language.languageCode == .chinese else { return }
            let id = voice.draft.id
            let clock = ContinuousClock()
            while !Task.isCancelled {
                do { try await clock.sleep(for:.seconds(3)) } catch { return }
                guard voice.draft.id == id, voice.draft.phase == .recording,
                      voice.draft.scope == scope, automatic, let session = store.session,
                      let conversation = store.matrix.rooms[room], !conversation.encrypted else { return }
                guard pending == nil else { continue }
                let text = voice.draft.text
                guard let raw = voice.draft.live.next(text) else { continue }
                if !DictationTerms.needsCorrection(raw) {
                    voice.draft.live.accept(raw:raw,fixed:raw,current:text)
                    continue
                }
                let context = conversation.chineseSpeechContext(user:session.userID,
                    task:store.tasks.first { $0.roomID == room }?.title)
                let offset = text.count - voice.draft.live.split(text).tail.count
                let task = Task { @MainActor in
                    try? await store.api.correctDictation(raw,context:context,session:session,progress:{ _ in })
                }
                pending = Pending(recording:id,raw:raw,offset:offset,task:task)
                Task { @MainActor in
                    let fixed = await task.value
                    guard pending?.task == task, voice.draft.id == id,
                          voice.draft.showsRecordingBar, voice.draft.scope == scope else { return }
                    pending = nil
                    guard let fixed, automatic, session.id == store.session?.id,
                          store.matrix.rooms[room]?.encrypted == false else { return }
                    let current = voice.draft.text
                    guard current.count - voice.draft.live.split(current).tail.count == offset else { return }
                    voice.draft.live.accept(raw:raw,fixed:fixed,current:current)
                }
            }
        }
        .task(id:requested) {
            guard let id = requested, let session = store.session else { return }
            do { try await Task.sleep(for:VoiceCorrection.waitLimit(for:spoken)) } catch { return }
            complete(id,session:session,result:nil)
        }
        .task(id:requested) {
            guard let id = requested, automatic, let session = store.session, !store.sending(in:room),
                  let entry = store.drafts[scope], entry.text == source,
                  let conversation = store.matrix.rooms[room], !conversation.encrypted else { return }
            let context = conversation.chineseSpeechContext(user:session.userID,
                task:store.tasks.first { $0.roomID == room }?.title)
            // Reuse a matching in-flight request. Only the words beyond
            // that request need new work, under the same overall deadline.
            let work = pending
            let tail = String(spoken.dropFirst(work?.raw.count ?? 0))
            let prefix = await work?.task.value ?? work?.raw ?? ""
            guard !Task.isCancelled, requested == id, session.id == store.session?.id,
                  store.matrix.rooms[room]?.encrypted == false else { return }
            partial = (id,prefix + tail)
            guard DictationTerms.needsCorrection(tail) else {
                complete(id,session:session,result:prefix + tail)
                return
            }
            let result = try? await store.api.correctDictation(tail,context:context,session:session) { text in
                guard !Task.isCancelled, requested == id else { return }
                partial = (id,prefix + text)
            }
            complete(id,session:session,result:result.map { prefix + $0 })
        }
        .onChange(of:voice.draft.phase) { _, phase in
            if phase == .recording || (phase == .ready && requested == nil) { clearCorrection() }
            if phase == .editing && voice.draft.failure == nil { append(usePartial:false) }
        }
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
            guard voice.draft.scope == scope else { return }
            do {
                switch voice.draft.phase {
                case .recording: try await Task.sleep(for:.seconds(600)); voice.stop()
                case .transcribing: try await Task.sleep(for:.seconds(15)); voice.timeout()
                default: break
                }
            } catch {}
        }
    }

    private func complete(_ id:UUID, session:AccountSession, result:String?) {
        guard !Task.isCancelled, requested == id else { return }
        let send = correction.send
        guard session.id == store.session?.id, !voice.draft.busy, automatic,
              !store.sending(in:room), store.matrix.rooms[room]?.encrypted == false,
              let entry = store.drafts[scope], entry.text == source, source.hasSuffix(spoken),
              correction.consume(id,scope:scope,transaction:entry.transaction) else {
            clearCorrection()
            return
        }
        let candidate = result ?? (partial?.id == id ? partial?.text : nil)
        defer { clearCorrection() }
        guard let corrected = candidate, !corrected.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty, corrected != spoken else {
            if let send { apply(source,send) }
            return
        }
        apply(String(source.dropLast(spoken.count)) + corrected,send)
    }

    private func clearCorrection() {
        partial = nil
        if correction.scope == scope { correction = VoiceCorrection() }
        source = ""
        spoken = ""
        pending?.task.cancel()
        pending = nil
    }

    private func append(usePartial: Bool) {
        let content = VoiceDraftCommand.content(voice.draft.text)
        let send = content == nil ? voice.draft.pendingSend : nil
        let words = content ?? voice.draft.accepted ?? ""
        let chinese = voice.draft.language.locale.language.languageCode == .chinese
        let recording = voice.draft.id
        let preview = voice.draft.live.split(words)
        guard let text = voice.draft.takeTranscript(for:scope,addingTo:original,usePartial:usePartial) else { return }
        guard !words.isEmpty else { return }
        let full = content == nil ? text : original + (original.isEmpty ? "" : " ") + words
        guard chinese, automatic, store.matrix.rooms[room]?.encrypted == false else {
            apply(full,send)
            return
        }
        let direct = send?.transaction == store.drafts[scope]?.transaction ? send : nil
        let visible = String(full.dropLast(words.count)) + preview.prefix + preview.tail
        if let work = pending, work.recording != recording || work.offset != words.count - preview.tail.count ||
            !preview.tail.hasPrefix(work.raw) {
            work.task.cancel()
            pending = nil
        }
        guard pending != nil || DictationTerms.needsCorrection(preview.tail) else {
            apply(visible,direct)
            return
        }
        apply(visible,nil)
        guard let entry = store.drafts[scope], entry.text == visible else { clearCorrection(); return }
        source = visible
        spoken = preview.tail
        correction.begin(scope:scope,transaction:entry.transaction,direct:direct)
    }
}

extension EnvironmentValues {
    @Entry var startComposerVoice: (() -> Void)? = nil
    @Entry var composerVoiceAllowed = false
}

struct VoiceButton: View {
    @Environment(\.startComposerVoice) private var startContinuous
    @Environment(\.composerVoiceAllowed) private var allowed
    @AppStorage("speech.language") private var language = SpeechLanguage.chinese
    @Bindable var voice: SpeechInput
    let scope: String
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

    private func record() {
        voice.prepare(language,scope:scope)
        if voice.authorized && voice.local {
            let prompt = voice.draft.id
            Task { await voice.start(localOnly:true,prompt:prompt,dictating:true) }
        } else { voice.presented = true }
    }

    private var microphone: some View {
        Image(systemName:"mic").dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .composerToolTarget(width:36,accessibilityWidth:44)
            .contentShape(Rectangle())
    }

    var body: some View {
        Group {
            if allowed, let startContinuous {
                microphone.gesture(LongPressGesture(minimumDuration:0.55).exclusively(before:TapGesture()).onEnded { result in
                    switch result {
                    case .first: startContinuous()
                    case .second: record()
                    }
                })
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { record() }
                .accessibilityAction(named:"持续语音") { startContinuous() }
                .accessibilityHint("长按开启持续语音，明确指令自动发送")
            } else {
                Button(action:record) { microphone }
                    .contextMenu { if !voice.draft.busy { languages } }
                    .accessibilityHint("长按选择识别语言")
            }
        }
        .accessibilityLabel("语音输入")
        .accessibilityValue(voice.authorized ? "已授权" : "未授权")
        .disabled(voice.draft.busy)
        .sheet(isPresented:$voice.presented) {
            VStack(alignment:.leading,spacing:10) {
                HStack {
                    Text("语音输入").font(.bar)
                    Spacer()
                    Button { voice.reset() } label: {
                        Text("取消").frame(minWidth:48,minHeight:48).contentShape(Rectangle())
                    }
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
                            .onChange(of:language) { _, selected in voice.prepare(selected,scope:scope) }
                        let local = voice.local
                        let prompt = voice.draft.id
                        Text(local ? "在设备上转写。首次录音需允许麦克风和语音识别。" : "当前语言无法在本机转写，系统识别可能会将音频发送至 Apple。")
                        Text("最长录音 10 分钟，转写后可编辑。").font(.meta).foregroundStyle(Color.muted)
                        Button(local ? "开始录音" : "使用系统识别录音") {
                            Task { await voice.start(localOnly:local,prompt:prompt,dictating:true) }
                        }.buttonStyle(ActionStyle())
                    }
                case .requesting:
                    ProgressView("正在确认录音权限…")
                default: EmptyView()
                }
                Spacer(minLength:0)
            }.font(.copy).padding(.horizontal,16).presentationDetents(heights)
            .presentationBackground(Color.surface)
            .interactiveDismissDisabled(voice.draft.phase == .requesting)
        }
        .onDisappear { voice.reset() }
        .onChange(of:scene) { _, state in
            if state == .active && voice.presented && voice.showSettings {
                voice.prepare(language,scope:scope)
            } else if state == .background {
                voice.draft.pendingSend = nil
                if voice.draft.phase == .requesting { voice.reset() }
                else { voice.stop() }
            }
        }
    }
}
#endif
