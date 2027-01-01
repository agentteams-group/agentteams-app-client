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

// Partial hypotheses normally revise the same audio. A timestamp jump or a
// recognizer reset starts a fresh span; never replace already committed spans.
struct DictationTranscript {
    var committed = ""
    var current = ""
    private var end: TimeInterval = 0
    private var start: TimeInterval = 0
    var text: String { Self.join(committed,current) }

    static func join(_ a:String,_ b:String) -> String {
        guard let left = a.last, let right = b.first else { return a + b }
        return a + (left.isASCII && right.isASCII && !left.isWhitespace && !right.isPunctuation ? " " : "") + b
    }

    mutating func commit() {
        committed = text
        current = ""
        end = 0
        start = 0
    }

    mutating func update(_ raw:String, first:TimeInterval, last:TimeInterval) {
        let value = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        // Some recognizers publish a sliding suffix after a pause. Keep the
        // prefix and replace the overlapping words only once.
        let nextSpan = end > 0 && first >= end - 0.06 && last > end
        let moved = first > start + 0.4 && last >= end && end > 0
        let reset = current.count >= 6 && value.count * 2 < current.count &&
            !value.hasPrefix(String(current.prefix(2))) && !current.hasPrefix(value)
        if !current.isEmpty && !value.hasPrefix(current) && (nextSpan || moved || reset) {
            if !nextSpan {
                for count in stride(from:min(current.count,value.count),through:2,by:-1) {
                    if current.suffix(count) == value.prefix(count) {
                        current.removeLast(count)
                        break
                    }
                }
            }
            commit()
            current = value
        } else { current = value }
        start = first
        end = last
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
        // Prefer a phrase boundary. Without one, leave the newest words
        // for the next hypothesis and avoid cutting Latin identifiers.
        let punctuation = "。！？；，,.!?;\n"
        if let end = rest.lastIndex(where:{ punctuation.contains($0) }),
           rest[...end].count >= 6 { return String(rest[...end]) }
        var stable = rest.dropLast(5)
        while let last = stable.last, last.isASCII && !last.isWhitespace { stable = stable.dropLast() }
        return stable.count >= 8 ? String(stable) : nil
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

struct RecordingControls: View {
    let wave: SpeechWaveform
    let started: Date?
    let local: Bool
    let transcript: String
    let cancel, stop: () -> Void

    var body: some View {
        HStack(spacing:0) {
            Button(action:cancel) {
                Image(systemName:"xmark").font(.system(size:14))
                    .frame(width:44,height:44).contentShape(Rectangle())
            }.accessibilityLabel("取消语音输入")
            Text(transcript).font(.chatBody).lineLimit(1).truncationMode(.head)
                .frame(maxWidth:.infinity,alignment:.leading).padding(.trailing,6)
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

// The tap keeps recording during recognition handoff. Swap the destination
// before closing a request, so each PCM buffer belongs to exactly one segment.
private final class SpeechFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var target: SFSpeechAudioBufferRecognitionRequest?
    func append(_ buffer:AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        target?.append(buffer)
    }
    func swap(_ next:SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock()
        let old = target
        target = next
        lock.unlock()
        old?.endAudio()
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
    private var nextRequest: SFSpeechAudioBufferRecognitionRequest?
    private var rotation: Task<Void,Never>?
    private var consecutiveErrors = 0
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
        consecutiveErrors = 0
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
            feed.swap(request)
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
            if let request, let recognizer { recognize(request,using:recognizer) }
            else { started = Date(); draft.phase = .recording }
        } catch { draft.fail("无法开始录音，请检查麦克风。"); release() }
    }

    private func recognize(_ request: SFSpeechAudioBufferRecognitionRequest, using recognizer: SFSpeechRecognizer) {
        self.request = request
        self.recognizer = recognizer
        let id = draft.id
        let token = UUID()
        generation = token
        if started == nil && draft.phase == .requesting {
            started = Date()
            presented = false
            draft.phase = .recording
        }
        if rolling {
            request.taskHint = .dictation
            request.contextualStrings = ["AgentTeams","Leader","Worker","MCP","QA","Docker","GitHub","PR","架构师","Controller","Harness","Matrix"]
            request.addsPunctuation = true
        }
        job = recognizer.recognitionTask(with:request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString ?? ""
            let segments = result?.bestTranscription.segments
            let first = segments?.first?.timestamp ?? 0
            let last = segments?.last.map { $0.timestamp + $0.duration } ?? 0
            let final = result?.isFinal == true
            let failed = error != nil
            Task { @MainActor in
                guard let self, self.draft.id == id, self.generation == token,
                      self.draft.phase == .recording || self.draft.phase == .transcribing else { return }
                var value = text
                if self.rolling {
                    self.transcript.update(text,first:first,last:last)
                    value = self.transcript.text
                    if !text.isEmpty { self.consecutiveErrors = 0 }
                    if (final || failed) && (self.draft.phase == .recording || self.nextRequest != nil) {
                        self.draft.receive(id:id,text:value,final:false)
                        if failed && !final && self.nextRequest == nil {
                            self.incomplete = true
                            self.consecutiveErrors += 1
                            if self.consecutiveErrors > 2 {
                                self.draft.fail("识别中断，已保留转写。")
                                self.release()
                                return
                            }
                        }
                        self.advance()
                        return
                    }
                }
                self.draft.receive(id:id,text:value,final:final)
                if final && self.rolling && self.incomplete { self.draft.fail("识别曾中断，已保留转写，请核对。") }
                if failed && !final { self.draft.fail("转写中断，请检查识别结果或重试。") }
                if failed || final { self.release() }
            }
        }
        guard rolling, draft.phase == .recording else { return }
        rotation = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for:.seconds(38))
                for _ in 0..<12 {
                    let tick = self?.waveform.speechTick
                    try await Task.sleep(for:.milliseconds(500))
                    if self?.waveform.speechTick == tick { break }
                }
                guard let self, self.generation == token, self.draft.phase == .recording else { return }
                self.stageNext()
                try await Task.sleep(for:.seconds(2))
                if self.generation == token { self.advance() }
            } catch {}
        }
    }

    private func stageNext() {
        guard let request, nextRequest == nil else { return }
        let next = SFSpeechAudioBufferRecognitionRequest()
        next.requiresOnDeviceRecognition = request.requiresOnDeviceRecognition
        next.shouldReportPartialResults = true
        nextRequest = next
        feed.swap(next)
    }

    private func advance() {
        guard let recognizer else { return }
        stageNext()
        guard let next = nextRequest else { return }
        nextRequest = nil
        transcript.commit()
        generation = UUID()
        rotation?.cancel()
        job?.cancel()
        recognize(next,using:recognizer)
    }

    // Finishing capture must leave recognition alive to deliver the final transcript.
    func stop(send: SpeechDraft.SendRequest? = nil) {
        guard draft.phase == .recording else { return }
        draft.finish(send:send)
        endAudio()
    }

    private func endAudio() {
        engine?.stop()
        engine?.inputNode.removeTap(onBus:0)
        engine = nil
        feed.swap(nil)
        request = nil
        if active {
            try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
            active = false
        }
        started = nil
    }

    private func release() {
        generation = UUID()
        rotation?.cancel()
        rotation = nil
        nextRequest = nil
        endAudio()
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
    @State private var replacement = ""
    @State private var status = ""
    @Binding var correction: VoiceCorrection
    @State private var tick = 0
    @State private var prepared = ""
    @State private var preparedRawCount = 0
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
            if !source.isEmpty, !voice.draft.busy, requested != nil || !status.isEmpty {
                HStack {
                    if requested != nil {
                        ProgressView().controlSize(.small)
                        Text(correction.send == nil ? "正在纠偏…" : "纠偏后发送…")
                        Spacer()
                        Button("取消") { clearCorrection() }
                    } else {
                        Text(status).lineLimit(1)
                        Spacer()
                        if !replacement.isEmpty && original == replacement {
                            Button("恢复原文") {
                                guard store.drafts[scope]?.text == replacement, !store.sending(in:room) else { return }
                                apply(source,nil)
                                clearCorrection()
                            }
                        }
                        Button { clearCorrection() } label: { Image(systemName:"xmark").frame(width:32,height:32) }
                            .accessibilityLabel("关闭纠偏提示")
                    }
                }.buttonStyle(.plain).foregroundStyle(Color.accentColor).padding(.horizontal,10)
            }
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
            if (text != source && text != replacement) || text.isEmpty { clearCorrection() }
        }
        .task(id:voice.draft.phase == .recording ? voice.draft.id : nil) {
            guard voice.draft.scope == scope, voice.draft.phase == .recording,
                  voice.draft.language.locale.language.languageCode == .chinese else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for:.seconds(5)) } catch { return }
                tick += 1
            }
        }
        .task(id:voice.draft.phase == .recording ? tick : nil) {
            guard tick > 0, voice.draft.phase == .recording, voice.draft.scope == scope,
                  voice.draft.language.locale.language.languageCode == .chinese,
                  automatic, let session = store.session,
                  let conversation = store.matrix.rooms[room], !conversation.encrypted else { return }
            let id = voice.draft.id
            let text = voice.draft.text
            guard let raw = voice.draft.live.next(text) else { return }
            let context = conversation.chineseSpeechContext(user:session.userID,
                task:store.tasks.first { $0.roomID == room }?.title)
            guard let fixed = try? await store.api.correctDictation(raw,context:context,session:session,progress:{ _ in }),
                  !Task.isCancelled, automatic, session.id == store.session?.id, voice.draft.id == id,
                  voice.draft.phase == .recording, voice.draft.scope == scope,
                  store.matrix.rooms[room]?.encrypted == false else { return }
            let current = voice.draft.text
            voice.draft.live.accept(raw:raw,fixed:fixed,current:current)
        }
        .task(id:requested) {
            guard let id = requested, let session = store.session else { return }
            do { try await Task.sleep(for:VoiceCorrection.waitLimit(for:String(spoken.dropFirst(preparedRawCount)))) } catch { return }
            complete(id,session:session,result:nil)
        }
        .task(id:requested) {
            guard let id = requested, automatic, let session = store.session, !store.sending(in:room),
                  let entry = store.drafts[scope], entry.text == source,
                  let conversation = store.matrix.rooms[room], !conversation.encrypted else { return }
            let context = conversation.chineseSpeechContext(user:session.userID,
                task:store.tasks.first { $0.roomID == room }?.title)
            let tail = String(spoken.dropFirst(preparedRawCount))
            let result = try? await store.api.correctDictation(tail,context:context,session:session) { text in
                guard !Task.isCancelled, requested == id else { return }
                partial = (id,text)
            }
            complete(id,session:session,result:result)
        }
        .onChange(of:voice.draft.phase) { _, phase in
            if phase == .recording { clearCorrection() }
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
        let tail = result ?? (partial?.id == id ? partial?.text : nil)
        let candidate = tail != nil || preparedRawCount > 0
            ? prepared + (tail ?? String(spoken.dropFirst(preparedRawCount))) : nil
        partial = nil
        guard let corrected = candidate, !corrected.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty, corrected != spoken else {
            if let send { apply(source,send) }
            if result == nil && send == nil { status = "纠偏未完成，保留原文" }
            else { clearCorrection() }
            return
        }
        replacement = String(source.dropLast(spoken.count)) + corrected
        status = result == nil ? "部分已纠偏" : "已纠偏"
        apply(replacement,send)
    }

    private func clearCorrection() {
        partial = nil
        if correction.scope == scope { correction = VoiceCorrection() }
        source = ""
        spoken = ""
        prepared = ""
        preparedRawCount = 0
        replacement = ""
        status = ""
    }

    private func append(usePartial: Bool) {
        let content = VoiceDraftCommand.content(voice.draft.text)
        let send = content == nil ? voice.draft.pendingSend : nil
        let words = content ?? voice.draft.accepted ?? ""
        let chinese = voice.draft.language.locale.language.languageCode == .chinese
        let preview = voice.draft.live.split(words)
        guard let text = voice.draft.takeTranscript(for:scope,addingTo:original,usePartial:usePartial) else { return }
        guard !words.isEmpty else { return }
        let full = content == nil ? text : original + (original.isEmpty ? "" : " ") + words
        guard chinese, automatic, store.matrix.rooms[room]?.encrypted == false else {
            apply(full,send)
            return
        }
        let direct = send?.transaction == store.drafts[scope]?.transaction ? send : nil
        apply(full,nil)
        guard let entry = store.drafts[scope], entry.text == full else { return }
        source = full
        spoken = words
        prepared = preview.prefix
        preparedRawCount = words.count - preview.tail.count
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
