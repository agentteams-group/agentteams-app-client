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
            case .available: return "录音上传至百炼，按量计费。长按后逐段上传，离开会话时暂停。"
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
