import Foundation
import ATCore
import AVFoundation

private final class SpeechStub: URLProtocol {
    static var available = false
    static var status = 200
    static var calls:[String] = []
    override class func canInit(with request:URLRequest) -> Bool { true }
    override class func canonicalRequest(for request:URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        precondition(url.path == "/dev/dashboard/api/agentteams/speech")
        precondition(request.value(forHTTPHeaderField:"Cookie") == "at_dash_sess=test")
        precondition(request.value(forHTTPHeaderField:"Authorization") == nil)
        Self.calls.append(request.httpMethod!)
        if request.httpMethod == "POST" {
            precondition(url.query == "language=auto" && request.value(forHTTPHeaderField:"Content-Type") == "audio/wav")
        }
        let json = request.httpMethod == "GET" ? "{\"dashscopeAvailable\":\(Self.available)}" : #"{"text":"  语音草稿  "}"#
        client?.urlProtocol(self,didReceive:HTTPURLResponse(url:url,statusCode:Self.status,httpVersion:nil,headerFields:nil)!,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor func checkDashboardSpeech() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [SpeechStub.self]
    let transport = URLSession(configuration:config)
    defer { transport.invalidateAndCancel() }
    let server = try ServerAddress("https://example.invalid/dev")
    let account = AccountSession(matrix:server,controller:server,accessToken:"unused",userID:"@me:s")
    let signed = LoginSession(account:account,cookie:"at_dash_sess=test")
    let observer = DashboardSpeech(signed:signed,level:3,transport:transport)
    let denied = await observer.access()
    precondition(denied == .denied && SpeechStub.calls.isEmpty)
    let cloud = DashboardSpeech(signed:signed,level:2,transport:transport)
    let voice = VoiceInput()
    await voice.start(cloud:cloud,language:.auto)
    precondition(voice.session.phase == .failed(DashboardSpeech.Access.unconfigured.hint))
    voice.cancel()
    precondition(voice.session.phase == .idle && !voice.session.holdsSend)
    SpeechStub.available = true
    let enabled = await cloud.access()
    precondition(enabled == .available && SpeechStub.calls == ["GET","GET"])
    print("PASS · Dashboard speech gates, operator access and no upload on selection")

    let format = AVAudioFormat(standardFormatWithSampleRate:48000,channels:2)!
    let input = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:4800)!
    input.frameLength = 4800
    let recording = SpeechWAV(format:format)!
    for channel in 0..<2 { input.floatChannelData![channel].initialize(repeating:0,count:4800) }
    recording.append(input)
    precondition((try? recording.data()) == nil)
    for channel in 0..<2 { input.floatChannelData![channel].initialize(repeating:0.25,count:4800) }
    for _ in 0..<601 { recording.append(input) }
    let wav = try recording.data()
    precondition(wav.count == 1920044 && wav.prefix(4) == Data("RIFF".utf8))
    precondition(wav[8..<16] == Data("WAVEfmt ".utf8) && wav[36..<40] == Data("data".utf8))
    precondition(Array(wav[20..<36]) == [1,0,1,0,128,62,0,0,0,125,0,0,2,0,16,0])
    print("PASS · silence rejected, stereo converted to 16 kHz mono PCM WAV, capped at 60 seconds")
    let text = try await cloud.transcribe(wav,language:.auto)
    precondition(text == "语音草稿" && SpeechStub.calls.last == "POST")
    for code in [403,422,429,503] {
        SpeechStub.status = code
        do { _ = try await cloud.transcribe(wav,language:.auto); preconditionFailure() }
        catch APIError.http(let status,_) { precondition(status == code) }
    }
    precondition(SpeechStub.calls.count == 7)
    SpeechStub.status = 401
    let expired = await cloud.access()
    precondition(expired.hint.contains("Dashboard"),"401 must prompt for Dashboard sign-in, not a connectivity failure")
    precondition(DashboardSpeech.failure(APIError.http(401,"")) == expired.hint)
    print("PASS · expired Dashboard login is distinct from unavailable, unconfigured or denied")
    print("PASS · authenticated speech POST, auto language, no retry on denied, silent, throttled or unavailable")
}

@MainActor func checkSpeechRecovery(server:ServerAddress,user:String,password:String) async throws {
    let store = Workspace(restore:false)
    let initial = try await store.api.macLogin(matrix:server,controller:server,user:user,password:password)
    store.signed = LoginSession(account:initial,cookie:nil)
    do {
        store.profile = try await store.api.me(initial)
        let room = "!draft:example.invalid"
        store.drafts[room] = Draft(text:"未发送",thread:"$topic")
        let before = await DashboardSpeech(signed:store.signed!,level:store.profile?.permissionLevel).access()
        guard before == .signIn else { throw APIError.invalidResponse }
        try await store.reconnectDashboard(for:initial.id,password:password)
        let after = await DashboardSpeech(signed:store.signed!,level:store.profile?.permissionLevel).access()
        guard after == .available,store.session?.userID == initial.userID,store.signed?.cookie != nil,
              store.drafts[room]?.text == "未发送",store.drafts[room]?.thread == "$topic" else { throw APIError.invalidResponse }
        print("PASS · Matrix-only session → Dashboard sign-in → Bailian available, same user and draft, no audio sent")
    } catch { await store.logout(); throw error }
    await store.logout()
    let address = server.base.absoluteString
    await store.login(matrix:address,controller:address,user:user,password:password)
    guard let signed = store.signed else { throw APIError.invalidResponse }
    do {
        let me = try await store.api.me(signed.account)
        let access = await DashboardSpeech(signed:signed,level:me.permissionLevel).access()
        guard access == .available else { throw APIError.invalidResponse }
        print("PASS · fresh workspace login enables Bailian without a separate sign-in")
    } catch { await store.logout(); throw error }
    await store.logout()
}
