import Foundation
import SwiftUI
import UniformTypeIdentifiers
import ATCore
import AVFoundation

#if compiler(>=6.2)
@available(macOS 26.0,*)
@MainActor func checkLocalSpeech(_ path:String) async throws {
    let file = try AVAudioFile(forReading:URL(filePath:path))
    guard let speech = await LocalSpeech(format:file.processingFormat) else {
        fatalError("Install Simplified Chinese speech recognition before running AT_TEST_SPEECH")
    }
    var voice = VoiceSession()
    var draft = Draft(text:"已有草稿")
    let key = voice.begin()
    voice.record(key,at:Date())
    var partials = 0
    let task = Task {
        try await speech.transcribe { text in
            voice.result(key,text:text,final:false,failed:false)
            if !text.isEmpty { partials += 1 }
        }
    }
    while file.framePosition < file.length {
        let buffer = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:1024)!
        try file.read(into:buffer)
        speech.append(buffer)
        try await Task.sleep(for:.milliseconds(10))
    }
    voice.stop()
    speech.finish()
    let final = try await task.value
    voice.result(key,text:final,final:true,failed:false)
    precondition(partials > 0 && voice.phase == .ready && draft.text == "已有草稿")
    for word in ["知识库","验收报告"] { precondition(final.components(separatedBy:word).count == 2) }
    voice.insert(into:&draft)
    precondition(draft.text == "已有草稿\n" + final && voice.phase == .idle)
    print("PASS · on-device Mandarin audio, \(partials) progressive results, corrected final inserted once")
    let empty = await LocalSpeech(format:file.processingFormat)!
    empty.finish()
    let silent = try await empty.transcribe { _ in preconditionFailure("Unexpected audio") }
    precondition(silent.isEmpty)

    let cancelled = await LocalSpeech(format:file.processingFormat)!
    let next = Task { try await cancelled.transcribe { _ in } }
    try await Task.sleep(for:.milliseconds(100))
    next.cancel()
    cancelled.finish()
    if case .success = await next.result { preconditionFailure("Cancelled recording produced a final") }
    print("PASS · on-device dictation handles immediate stop and cancellation without a microphone")
}
// Optional Mandarin audio fixture saying “打开任务看板”. Feed PCM at
// playback speed, then measure from the final input buffer to navigation.
@available(macOS 26.0,*)
@MainActor func checkNavigationAudio(_ path:String) async throws {
    let store = Workspace(restore:false)
    let file = try AVAudioFile(forReading:URL(filePath:path))
    guard let speech = await LocalSpeech(format:file.processingFormat) else {
        preconditionFailure("Missing Mandarin speech assets")
    }
    var partial = ""
    let recognition = Task {
        try await speech.transcribe { partial = $0 }
    }
    while file.framePosition < file.length {
        let buffer = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:1024)!
        try file.read(into:buffer)
        speech.append(buffer)
        try await Task.sleep(for:.seconds(Double(buffer.frameLength)/buffer.format.sampleRate))
    }
    let end = ContinuousClock.now
    try await Task.sleep(for:.milliseconds(600))
    if VoiceNavigationAction.quickNavigation(partial,titles:[],assistants:[]) == nil {
        try await Task.sleep(for:.milliseconds(400))
    }
    speech.finish()
    let words = try await recognition.value
    guard let action = VoiceNavigationAction.quickNavigation(words,titles:[],assistants:[]) else {
        preconditionFailure("Speech fixture did not resolve to a local destination")
    }
    let choices = try store.navigationChoices(action)
    precondition(choices.count == 1)
    try store.navigate(choices[0].destination)
    precondition(store.section == .work && store.work.page == .tasks)
    print("PASS · Mandarin recording to task board state, from end of audio: \(end.duration(to:.now))")
}
#endif

@MainActor func checkComposerReturn() {
    _ = NSApplication.shared
    func height(_ expanded:Bool,_ lines:Int) -> CGFloat {
        let panel = ComposerLayout(expanded:expanded) {
            Color.clear.frame(width:88,height:26)
            TextField("",text:.constant(Array(repeating:"消息",count:lines).joined(separator:"\n")),axis:.vertical)
                .font(.system(size:14)).lineLimit(1...(expanded ? 6 : 1)).textFieldStyle(.plain)
            Color.clear.frame(width:100,height:28)
        }
        return NSHostingController(rootView:panel).sizeThatFits(in:CGSize(width:320,height:500)).height
    }
    let compact = height(false,1), expanded = height(true,1), full = height(true,6)
    precondition(compact == 28 && height(false,8) == compact && expanded > compact)
    precondition(full > expanded && height(true,8) == full)
    print("PASS · composer collapses, expands and caps at six lines: \(compact), \(expanded), \(full)")
    let editor = NSTextView(frame:NSRect(x:0,y:0,width:350,height:90))
    editor.isRichText = false
    editor.isFieldEditor = true
    var sent:[String] = []
    func press(_ modifiers:EventModifiers) -> KeyPress.Result {
        Composer.handleReturn(in:editor,modifiers:modifiers) { sent.append(editor.string) }
    }
    editor.string = "第一行 👋待替换第二行"
    let start = "第一行 👋".utf16.count
    editor.setSelectedRange(NSRange(location:start,length:3))
    guard case .handled = press(.shift) else { preconditionFailure("Shift Return was passed to AppKit") }
    precondition(sent.isEmpty && editor.string == "第一行 👋\n第二行")
    precondition(editor.selectedRange() == NSRange(location:start+1,length:0))
    editor.setMarkedText("ni",selectedRange:NSRange(location:2,length:0),replacementRange:editor.selectedRange())
    precondition(editor.hasMarkedText())
    for modifiers:EventModifiers in [[],.shift] {
        guard case .ignored = press(modifiers) else { preconditionFailure("composition interrupted") }
    }
    precondition(sent.isEmpty && editor.hasMarkedText())
    editor.insertText("你",replacementRange:editor.markedRange())
    guard case .handled = press([]) else { preconditionFailure("Return not submitted") }
    precondition(sent == ["第一行 👋\n你第二行"])
    print("PASS · Shift Return replaces only the selection, marked text stays with the input method, committed text sends once")
}

func checkVoiceDrafts() {
    var voice = VoiceSession()
    var draft = Draft(file:Attachment(name:"a.txt",bytes:Data([1])),text:"已有草稿",target:"@bot:s",thread:"$root")
    let originalID = draft.transaction
    let cancelled = voice.begin()
    precondition(voice.phase == .authorizing && voice.holdsSend)
    voice.cancel()
    voice.record(cancelled,at:Date())
    precondition(voice.phase == .idle && !voice.holdsSend)
    let key = voice.begin()
    let start = Date()
    voice.record(key,at:start)
    voice.result(cancelled,text:"过期内容",final:true,failed:false)
    precondition(voice.phase == .recording(start) && voice.text.isEmpty)
    voice.result(key,text:"正在整理",final:false,failed:false)
    voice.stop()
    voice.insert(into:&draft)
    precondition(voice.phase == .transcribing && voice.holdsSend && draft.transaction == originalID)
    voice.result(key,text:"  正在整理清单\n",final:true,failed:false)
    voice.result(key,text:"旧的部分识别",final:false,failed:false)
    precondition(voice.phase == .ready && voice.text == "正在整理清单")
    voice.insert(into:&draft)
    voice.insert(into:&draft)
    precondition(draft.text == "已有草稿\n正在整理清单" && draft.transaction != originalID)
    precondition(draft.thread == "$root" && draft.target == "@bot:s" && draft.file?.name == "a.txt")
    precondition(voice.phase == .idle && !voice.holdsSend)
    print("PASS · voice cancellation, late callbacks, recording timer, final text and explicit draft insertion")

    for send in [false,true] {
        var input = VoiceSession()
        let token = input.begin()
        input.record(token,at:Date())
        input.stop(send:send)
        input.stop(send:!send)
        precondition(!input.shouldSend)
        input.result(token,text:"补充",final:true,failed:false)
        precondition(input.shouldSend == send)
        var scratch = Draft()
        input.insert(into:&scratch)
        precondition(!input.shouldSend)
    }
    var fill = VoiceSession()
    let fillID = fill.begin()
    fill.record(fillID,at:Date())
    fill.stop(send:true)
    fill.result(fillID,text:"填入：打开首页",final:true,failed:false)
    precondition(!fill.shouldSend)
    var existing = Draft(text:"已有内容")
    fill.insert(into:&existing)
    precondition(existing.text == "已有内容\n打开首页")
    var corrected = VoiceSession()
    let correctionID = corrected.begin()
    corrected.record(correctionID,at:Date())
    corrected.result(correctionID,text:"提交皮啊",final:false,failed:false)
    corrected.live.accept(raw:"提交皮啊",fixed:"提交PR",current:corrected.text)
    precondition(corrected.preview == "提交PR")
    corrected.result(correctionID,text:"提交文档",final:false,failed:false)
    precondition(corrected.preview == "提交文档")
    corrected.stop(send:true)
    corrected.result(correctionID,text:"提交皮啊后验收",final:true,failed:false)
    precondition(corrected.shouldSend)
    var correctedDraft = Draft(text:"")
    corrected.insert(into:&correctedDraft)
    precondition(correctedDraft.text == "提交PR后验收")
    print("PASS · live corrections follow the raw transcript and insert once")
    var interrupted = VoiceSession()
    let token = interrupted.begin()
    interrupted.record(token,at:Date())
    interrupted.stop(send:true)
    interrupted.result(token,text:"不完整",final:false,failed:true)
    precondition(!interrupted.shouldSend)
    print("PASS · only explicit voice send with a final result can dispatch once")
    let denied = voice.begin()
    voice.fail(denied,message:"未授权")
    precondition(voice.phase == .failed("未授权") && !voice.holdsSend)
    let noSpeech = voice.begin()
    voice.record(noSpeech,at:start)
    voice.stop()
    voice.result(noSpeech,text:"  \n",final:true,failed:false)
    precondition(!voice.holdsSend && !voice.canInsert)
    let partial = voice.begin()
    voice.record(partial,at:start)
    voice.result(partial,text:"临时结果",final:false,failed:false)
    voice.stop()
    voice.fail(partial,message:"超时")
    precondition(voice.phase == .failed("超时") && voice.canInsert)
    voice.cancel()
    voice.result(partial,text:"迟到的最终结果",final:true,failed:false)
    voice.insert(into:&draft)
    precondition(draft.text == "已有草稿\n正在整理清单")
    print("PASS · denied and silent dictation, interrupted transcription, draft preservation")
    for interrupted in [false,true] {
        let key = voice.begin()
        voice.record(key,at:start)
        voice.result(key,text:"  已识别的半句话  ",final:false,failed:false)
        voice.stop()
        voice.result(key,text:" \n",final:true,failed:interrupted)
        guard case .failed = voice.phase else { preconditionFailure("empty final must not certify an interim transcript") }
        precondition(voice.canInsert && voice.holdsSend && voice.text == "已识别的半句话")
        voice.result(key,text:"迟到的结果",final:true,failed:false)
        var copy = draft
        voice.insert(into:&copy)
        precondition(copy.text == draft.text + "\n已识别的半句话")
        precondition(copy.target == draft.target && copy.thread == draft.thread && copy.file?.name == draft.file?.name)
    }
    print("PASS · blank final or interrupted speech keeps the last nonempty partial for explicit insertion")
}

// Two simple colour frames, no user files are touched by media tests.
let samplePhoto = Data(base64Encoded:"R0lGODlhAgACAIAAAExpccjpSiH/C05FVFNDQVBFMi4wAwEAAAAh+QQFDQAAACwAAAAAAgACAAACAoxTACH5BAUXAAAALAAAAAACAAIAgExpcT1Q3gICjFMAOw==")!

private final class MediaService: URLProtocol {
    static var thumbnails = 0
    static var uploads = 0
    static var messages: [URL] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        precondition(url.host == "example.invalid" && request.value(forHTTPHeaderField:"Authorization") == "Bearer temporary")
        var status = 200, json = ""
        if url.path.hasPrefix("/dev/_matrix/client/v1/media/thumbnail/s/") {
            precondition(request.httpMethod == "GET" && url.query?.contains("method=scale") == true)
            Self.thumbnails += 1
            let code = url.lastPathComponent == "denied" ? 403 : 200
            client?.urlProtocol(self,didReceive:HTTPURLResponse(url:url,statusCode:code,httpVersion:nil,headerFields:nil)!,cacheStoragePolicy:.notAllowed)
            client?.urlProtocol(self,didLoad:url.lastPathComponent == "invalid" ? Data("bad".utf8) : samplePhoto)
            client?.urlProtocolDidFinishLoading(self)
            return
        } else if url.path == "/dev/_matrix/media/v3/upload" {
            precondition(request.httpMethod == "POST" && request.value(forHTTPHeaderField:"Content-Type") == "image/gif")
            precondition(URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.first?.value == "图片.gif")
            Self.uploads += 1
            if Self.uploads == 1 { status = 503; json = #"{"error":"unavailable"}"# }
            else { json = #"{"content_uri":"mxc://s/resource"}"# }
        } else {
            precondition(request.httpMethod == "PUT" && url.path.contains("/send/m.room.message/"))
            Self.messages.append(url)
            if Self.messages.count == 1 { client?.urlProtocol(self,didFailWithError:URLError(.timedOut)); return }
            json = #"{"event_id":"$sent"}"#
        }
        client?.urlProtocol(self,didReceive:HTTPURLResponse(url:url,statusCode:status,httpVersion:nil,headerFields:nil)!,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor func checkMediaDrafts() async throws {
    let provider = NSItemProvider(item:samplePhoto as NSData,typeIdentifier:UTType.gif.identifier)
    let attachment = try await Attachment.pasted(provider)
    precondition(attachment.type == "image/gif" && attachment.name == "图片.gif" && attachment.bytes == samplePhoto)
    precondition(attachment.detail.contains("GIF") && attachment.detail.contains(String(samplePhoto.count)))
    do { _ = try Attachment.image(Data("broken".utf8)); preconditionFailure() } catch {}
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MediaService.self]
    let transport = URLSession(configuration:config)
    let store = Workspace(restore:false,api:APIClient(transport:transport),mediaTransport:transport)
    let server = try ServerAddress("https://example.invalid/dev")
    let s = AccountSession(matrix:server,controller:server,accessToken:"temporary",userID:"@me:s")
    store.signed = LoginSession(account:s)
    let id = "!r:s"
    store.matrix.rooms[id] = ChatRoom(id:id)
    store.drafts[id] = Draft(file:attachment,text:"配文",thread:"$thread")
    let token = store.drafts[id]!.transaction
    await store.send(id)
    precondition(MediaService.uploads == 1 && MediaService.messages.isEmpty && store.uploads.isEmpty)
    precondition(store.drafts[id]?.attempt != nil && store.drafts[id]?.transaction == token && store.drafts[id]?.file?.uri == nil && store.drafts[id]?.file?.bytes == samplePhoto)
    await store.send(id)
    precondition(store.drafts[id]?.file?.uri == "mxc://s/resource" && store.drafts[id]?.text == "配文")
    precondition(store.drafts[id]?.attempt != nil && store.drafts[id]?.transaction == token && MediaService.messages.count == 1)
    store.switchThread(in:id,to:nil)
    precondition(store.drafts[id]?.file == nil && store.drafts[id]?.text == "" && store.drafts[id]?.attempt == nil)
    let main = Draft(text:"主会话原稿",target:"@bot:s")
    store.drafts[id] = main
    store.switchThread(in:id,to:"$another")
    precondition(store.drafts[id]?.text == "" && store.drafts[id]?.target == "")
    store.drafts[id]?.text = "另一条话题"
    let run = Execution(id:"r",agent:"@bot:s",group:false,capabilities:["steer","stop"])
    store.enqueue(id,run:run)
    precondition(store.queues[id]?.first?.draft.thread == "$another" && store.drafts[id]?.thread == "$another")
    precondition(store.drafts[id]?.text == "")
    let location = ExpiredLocation(store,account:s)
    store.switchThread(in:id,to:nil)
    store.drafts[id] = Draft(text:"临时草稿")
    location.restore(store)
    store.switchThread(in:id,to:"$thread")
    precondition(store.drafts[id]?.transaction == token && store.drafts[id]?.attempt != nil)
    precondition(store.drafts[id]?.file?.uri == "mxc://s/resource" && store.drafts[id]?.text == "配文")
    await store.send(id)
    precondition(MediaService.uploads == 2 && MediaService.messages.count == 2 && MediaService.messages[0] == MediaService.messages[1])
    precondition(store.drafts[id]?.attempt == nil && store.drafts[id]?.file == nil && store.drafts[id]?.thread == "$thread")
    precondition(store.uploads.isEmpty && store.sending.isEmpty)
    store.switchThread(in:id,to:nil)
    precondition(store.drafts[id]?.transaction == main.transaction && store.drafts[id]?.text == main.text && store.drafts[id]?.target == main.target)
    print("PASS · room and thread drafts retain independent retry, attachment and mention state across recovery and queueing")
    print("PASS · clipboard image type and size, failed upload, retry after lost send response and no repeat media upload")
    var room = ChatRoom(id:id)
    for (i,resource) in ["resource","denied","invalid","file"].enumerated() {
        var content = attachment.content(uri:"mxc://s/" + resource,caption:"保留第一行\n还有第二行")
        if resource == "file" { content["msgtype"] = .string("m.file") }
        room.ingestMac([try sampleEvent("$\(i)",i,content,from:"@me:s")])
    }
    let rows = RoomFeed(room,agents:[]).bubbles
    precondition(rows.count == 4 && rows[0].text == "保留第一行\n还有第二行")
    let photo = rows[0].message.media!
    precondition(photo.name == "图片.gif" && photo.imageMessage && !rows[3].message.media!.imageMessage)
    for _ in 0..<2 {
        let image = await store.thumbnail(photo)
        precondition(image?.width == 2 && image?.height == 2)
    }
    precondition(MediaService.thumbnails == 1)
    for row in rows.dropFirst() {
        let image = await store.thumbnail(row.message.media!)
        precondition(image == nil)
    }
    precondition(MediaService.thumbnails == 3)
    store.signed = LoginSession(account:AccountSession(matrix:server,controller:server,accessToken:"temporary",userID:"@other:s"))
    _ = await store.thumbnail(photo)
    precondition(MediaService.thumbnails == 4)
    print("PASS · inline Matrix image, multiline caption, session cache isolation, forbidden and malformed thumbnails")
}
