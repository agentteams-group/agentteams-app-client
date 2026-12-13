import Foundation
import AVFoundation
import ATCore

enum SpeechLanguage:String {
    case zh, en, auto
}

struct DashboardSpeech {
    enum Access: Equatable {
        case available, denied, unconfigured, signIn, unavailable
        var hint:String {
            switch self {
            case .available: return "录音结束后上传至百炼，按量计费。"
            case .denied: return "当前账号无权使用百炼，请使用本地识别。"
            case .unconfigured: return "管理员尚未配置百炼，请使用本地识别。"
            case .signIn: return "使用百炼需要登录 Dashboard。本地识别仍可用。"
            case .unavailable: return "暂时无法连接语音服务，请稍后重试。"
            }
        }
    }

    let signed: LoginSession
    let level: Int?
    var transport: URLSession = Dashboard.transport

    private func request(_ audio:Data? = nil,language:SpeechLanguage = .zh) async throws -> Data {
        let url = signed.account.controller.url(["dashboard","api","agentteams","speech",""],
                                                 query:audio == nil ? [:] : ["language":language.rawValue])
        return try await Dashboard.fetch(url,token:signed.cookie == nil ? signed.account.accessToken : nil,
            cookie:signed.cookie,method:audio == nil ? "GET" : "POST",body:audio,type:"audio/wav",
            timeout:audio == nil ? 5 : 65,transport:transport).0
    }

    func access() async -> Access {
        // Controller levels 1 and 2 correspond to Dashboard admin and operator.
        guard let level else { return .unavailable }
        guard level == 1 || level == 2 else { return .denied }
        struct Config:Decodable { let dashscopeAvailable:Bool }
        do {
            let config = try JSONDecoder().decode(Config.self,from:try await request())
            return config.dashscopeAvailable ? .available : .unconfigured
        } catch APIError.http(401,_) { return .signIn }
        catch APIError.http(403,_) { return .denied }
        catch { return .unavailable }
    }

    func transcribe(_ audio:Data,language:SpeechLanguage) async throws -> String {
        struct Response:Decodable { let text:String }
        try Task.checkCancellation()
        let data = try await request(audio,language:language)
        let result = try JSONDecoder().decode(Response.self,from:data)
        return result.text.trimmingCharacters(in:.whitespacesAndNewlines)
    }

    static func failure(_ error:Error) -> String {
        switch error {
        case APIError.http(403,_): return Access.denied.hint
        case APIError.http(422,_): return "未识别到语音，请重试。"
        case APIError.http(429,_): return "百炼请求过多，请稍后再试。"
        case APIError.http(504,_),URLError.timedOut: return "百炼转写超时，请重试。"
        case APIError.http(401,_): return Access.signIn.hint
        case APIError.http(503,_): return Access.unavailable.hint
        case is SpeechWAV.Failure: return error.localizedDescription
        default: return "百炼转写失败，请重试或切换到本地识别。"
        }
    }
}

// Dashboard validates a fixed 44-byte WAV header, without optional Core Audio chunks.
final class SpeechWAV {
    enum Failure:LocalizedError {
        case silent, conversion
        var errorDescription:String? {
            self == .silent ? "未检测到语音，请靠近麦克风后重试。" : "录音转换失败，请重试。"
        }
    }
    private let converter: AVAudioConverter
    private let lock = NSLock()
    private var samples = Data()
    private var audible = false
    private var failed = false
    private let limit = 16000 * 2 * 60

    init?(format:AVAudioFormat) {
        guard let target = AVAudioFormat(commonFormat:.pcmFormatInt16,sampleRate:16000,channels:1,interleaved:true),
              let converter = AVAudioConverter(from:format,to:target) else { return nil }
        converter.primeMethod = .none
        self.converter = converter
    }

    func append(_ input:AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard samples.count < limit,!failed else { return }
        guard let buffer = converter.speechPCM(input),let channel = buffer.int16ChannelData?[0] else {
            failed = true; return
        }
        let count = min(Int(buffer.frameLength),(limit - samples.count)/2)
        let frames = UnsafeBufferPointer(start:channel,count:count)
        if !audible { audible = frames.contains { $0 > 32 || $0 < -32 } }
        samples.append(UnsafeRawBufferPointer(frames).bindMemory(to:UInt8.self))
    }

    func data() throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        guard !failed else { throw Failure.conversion }
        guard audible else { throw Failure.silent }
        var wav = Data("RIFF".utf8)
        func write<T:FixedWidthInteger>(_ value:T) {
            withUnsafeBytes(of:value.littleEndian) { wav.append(contentsOf:$0) }
        }
        write(UInt32(samples.count + 36))
        wav.append(contentsOf:"WAVEfmt ".utf8)
        write(UInt32(16)); write(UInt16(1)); write(UInt16(1))
        write(UInt32(16000)); write(UInt32(32000)); write(UInt16(2)); write(UInt16(16))
        wav.append(contentsOf:"data".utf8)
        write(UInt32(samples.count))
        wav.append(samples)
        return wav
    }
}
