import Foundation
import ImageIO
import ATCore

struct LoginSession: Codable {
    let account: AccountSession
    let cookie: String?
}

private class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let progress: Progress?
    init(progress:Progress? = nil) { self.progress = progress }
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        LocalServerTrust.handle(challenge,completion:completionHandler)
    }

    func urlSession(_ session: URLSession,task: URLSessionTask,didSendBodyData bytesSent:Int64,
                    totalBytesSent:Int64,totalBytesExpectedToSend:Int64) {
        progress?.completedUnitCount = totalBytesSent
    }
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

// The session serializes delegate callbacks. Reject large responses before buffering their bodies.
private final class PreviewRead: NoRedirect, URLSessionDataDelegate, @unchecked Sendable {
    private let limit:Int
    private var bytes = Data()
    private var failure:Error?
    private let output = AsyncThrowingStream<Data,Error>.makeStream()

    init(limit:Int) { self.limit = limit; super.init() }

    func read(_ request:URLRequest) async throws -> Data {
        let session = URLSession(configuration:Dashboard.transport.configuration,delegate:self,delegateQueue:nil)
        defer { session.invalidateAndCancel() }
        try Task.checkCancellation()
        session.dataTask(with:request).resume()
        for try await result in output.stream { return result }
        throw CancellationError()
    }

    func urlSession(_ session:URLSession,dataTask:URLSessionDataTask,didReceive response:URLResponse,
                    completionHandler:@escaping (URLSession.ResponseDisposition)->Void) {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status != 200 {
            failure = APIError.http(status,HTTPURLResponse.localizedString(forStatusCode:status))
        } else if response.expectedContentLength > limit {
            failure = CocoaError(.fileReadTooLarge)
        }
        completionHandler(failure == nil ? .allow : .cancel)
    }

    func urlSession(_ session:URLSession,dataTask:URLSessionDataTask,didReceive data:Data) {
        if data.count > limit - bytes.count {
            failure = CocoaError(.fileReadTooLarge)
            dataTask.cancel()
        } else { bytes.append(data) }
    }

    func urlSession(_ session:URLSession,task:URLSessionTask,didCompleteWithError error:Error?) {
        if let reason = failure ?? error { output.continuation.finish(throwing:reason) }
        else {
            output.continuation.yield(bytes)
            output.continuation.finish()
        }
    }
}

enum Dashboard {
    static func preview(_ request:URLRequest,limit:Int) async throws -> Data {
        try await PreviewRead(limit:limit).read(request)
    }

    static let transport: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 15
        return URLSession(configuration:config,delegate:NoRedirect(),delegateQueue:nil)
    }()

    static func fetch(_ url: URL, token: String? = nil, cookie: String? = nil, method: String = "GET",
                      body: Data? = nil, type: String = "application/json",progress:Progress? = nil,
                      timeout:TimeInterval? = nil,transport:URLSession = Dashboard.transport) async throws -> (Data,HTTPURLResponse) {
        var request = URLRequest(url:url)
        if let timeout { request.timeoutInterval = timeout }
        request.httpMethod = method
        if body != nil { request.setValue(type,forHTTPHeaderField:"Content-Type") }
        if let token { request.setValue("Bearer \(token)",forHTTPHeaderField:"Authorization") }
        if let cookie { request.setValue(cookie,forHTTPHeaderField:"Cookie") }
        let (data,response): (Data, URLResponse)
        if let progress,let body {
            (data,response) = try await transport.upload(for:request,from:body,delegate:NoRedirect(progress:progress))
        } else {
            request.httpBody = body
            (data,response) = try await transport.data(for:request)
        }
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.http(http.statusCode,HTTPURLResponse.localizedString(forStatusCode:http.statusCode))
        }
        return (data,http)
    }

    static func download(_ request: URLRequest) async throws -> URL {
        let (url,response) = try await transport.download(for:request)
        guard let http = response as? HTTPURLResponse,http.statusCode == 200 else {
            try? FileManager.default.removeItem(at:url)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw APIError.http(code,HTTPURLResponse.localizedString(forStatusCode:code))
        }
        return url
    }

    static func login(_ server: ServerAddress,user: String,password: String) async throws -> LoginSession {
        let url = server.url(["dashboard","api","auth","login",""])
        let body = try JSONEncoder().encode(["username":user,"password":password])
        let (data,http) = try await fetch(url,method:"POST",body:body)
        let result = try JSONDecoder().decode(Object.self,from:data)
        guard let auth = result["matrix"]?.object, !auth.text("accessToken").isEmpty,
              !auth.text("userId").isEmpty else { throw APIError.invalidResponse }
        let cookies = HTTPCookie.cookies(withResponseHeaderFields:http.allHeaderFields as? [String:String] ?? [:],for:url)
        let cookie = cookies.first { $0.name == "at_dash_sess" && (!$0.isSecure || url.scheme == "https") }
        let account = AccountSession(matrix:server,controller:server,accessToken:auth.text("accessToken"),userID:auth.text("userId"))
        return LoginSession(account:account,cookie:cookie.map { "\($0.name)=\($0.value)" })
    }

    static func logout(_ signed: LoginSession) async {
        if let cookie = signed.cookie {
            _ = try? await fetch(signed.account.controller.url(["dashboard","api","auth","logout",""]),cookie:cookie,method:"POST")
        }
        try? await APIClient().logout(signed.account)
    }

    static func avatar(_ portrait: Portrait,session: AccountSession,cookie: String?) async throws -> Data {
        guard let kind = portrait.kind,!portrait.name.isEmpty,![".",".."].contains(portrait.name) else { throw APIError.invalidResponse }
        if session.unifiedGateway {
            let url = session.controller.url(["api","v1","avatars",kind,portrait.name])
            return try await fetch(url,token:session.accessToken).0
        }
        let url = session.controller.url(["dashboard","api","agentteams","avatars",kind,portrait.name,""])
        return try await fetch(url,token:cookie == nil ? session.accessToken : nil,cookie:cookie).0
    }
}

struct PortraitImage {
    let frames: [CGImage]
    let ends: [TimeInterval]
    let loops: Int
    let start = Date()

    func index(at elapsed:TimeInterval) -> Int {
        guard frames.count > 1,let duration = ends.last else { return 0 }
        if loops > 0 && elapsed >= duration * Double(loops) { return frames.count - 1 }
        let offset = elapsed.truncatingRemainder(dividingBy:duration)
        return ends.firstIndex { $0 > offset } ?? 0
    }
}

struct Portrait: Hashable {
    let kind: String?
    let name: String
    var mxc: String? = nil
    var useOwnProfile = false

    // Same mapping as Dashboard src/lib/avatars.ts for users without a saved image.
    var preset: String {
        if kind == "agent", name == "default" { return "agentteams" }
        let hash = name.unicodeScalars.reduce(UInt32(2166136261)) { ($0 ^ $1.value) &* 16777619 }
        return kind == "agent" ? "animal-\(hash % 16 + 1)" : "open-peeps-\(hash % 6 + 1)"
    }

    static func member(_ id: String,in room: ChatRoom,agents: [Object],user: String,account: String) -> Portrait {
        let member = room.events.values.filter { $0.type == "m.room.member" && $0.state_key == id }
            .max { $0.timestamp < $1.timestamp }
        let mxc = member?.content["avatar_url"]?.string
        if let agent = agents.first(where: { $0.text("matrixUserID") == id }) {
            return Portrait(kind:"agent",name:agent.text("name"),mxc:mxc)
        }
        let parts = id.split(separator:":",maxSplits:1)
        let local = parts.count == 2 && parts.last == user.split(separator:":",maxSplits:1).last
        let name = id == user && !account.isEmpty ? account : String(id.dropFirst().prefix { $0 != ":" })
        return Portrait(kind:local ? "human" : nil,name:name,mxc:mxc)
    }

    static func media(_ raw: String?) -> [String]? {
        guard let raw,raw.hasPrefix("mxc://") else { return nil }
        let parts = raw.dropFirst(6).split(separator:"/",omittingEmptySubsequences:false).map(String.init)
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty && ![".",".."].contains($0) }),
              parts[0].range(of:#"^[A-Za-z0-9.\-:\[\]]+$"#,options:.regularExpression) != nil,
              parts[1].range(of:#"^[A-Za-z0-9._~-]+$"#,options:.regularExpression) != nil else { return nil }
        return parts
    }

    static func thumbnail(_ data: Data) -> PortraitImage? {
        guard data.count <= 4 * 1024 * 1024,let source = CGImageSourceCreateWithData(data as CFData,nil) else { return nil }
        let options: CFDictionary = [
            kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceCreateThumbnailWithTransform:true,
            kCGImageSourceThumbnailMaxPixelSize:96
        ] as CFDictionary
        guard let first = CGImageSourceCreateThumbnailAtIndex(source,0,options) else { return nil }
        let still = PortraitImage(frames:[first],ends:[],loops:0)
        let count = CGImageSourceGetCount(source)
        guard (2...120).contains(count),let props = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,let height = props[kCGImagePropertyPixelHeight] as? Int,
              width > 0,height > 0,width <= 16_000_000 / count / height else { return still }
        let webp = props[kCGImagePropertyWebPDictionary] != nil
        let key = webp ? kCGImagePropertyWebPDictionary : kCGImagePropertyGIFDictionary
        let delay = webp ? kCGImagePropertyWebPUnclampedDelayTime : kCGImagePropertyGIFUnclampedDelayTime
        let container = CGImageSourceCopyProperties(source,nil) as? [CFString:Any]
        let settings = container?[key] as? [CFString:Any]
        let loops = settings?[webp ? kCGImagePropertyWebPLoopCount : kCGImagePropertyGIFLoopCount] as? Int ?? 0
        var frames = [first],ends:[TimeInterval] = []
        for i in 0..<count {
            guard let metadata = CGImageSourceCopyPropertiesAtIndex(source,i,nil) as? [CFString:Any],
                  let info = metadata[key] as? [CFString:Any] else { return still }
            if i > 0 {
                guard let image = CGImageSourceCreateThumbnailAtIndex(source,i,options) else { return still }
                frames.append(image)
            }
            ends.append((ends.last ?? 0) + max(0.02,info[delay] as? Double ?? 0.1))
        }
        return PortraitImage(frames:frames,ends:ends,loops:loops)
    }

    func load(_ login: LoginSession) async -> PortraitImage? {
        let s = login.account
        if let data = try? await Dashboard.avatar(self,session:s,cookie:login.cookie),let image = Self.thumbnail(data) {
            return image
        }
        var media = mxc
        if useOwnProfile {
            let profile = try? await APIClient(transport:Dashboard.transport).matrixJSON(s,["profile",s.userID,"avatar_url"])
            media = profile?["avatar_url"]?.string
        }
        if let mxc = media,let parts = Self.media(mxc) {
            let url = s.matrix.url(["_matrix","client","v1","media","thumbnail"] + parts,
                                   query:["width":"96","height":"96","method":"crop"])
            do {
                let (data,_) = try await Dashboard.fetch(url,token:s.accessToken)
                if let image = Self.thumbnail(data) { return image }
            } catch APIError.http(404,_) {
                // A homeserver may have the media but no thumbnail for this size.
                let original = WorkFile(source:.media(mxc),path:"avatar",size:0)
                if let data = try? await original.read(login,limit:4*1024*1024),let image = Self.thumbnail(data) { return image }
            } catch {}
        }
        guard kind != nil, !name.isEmpty else { return nil }
        let url = s.controller.url((s.unifiedGateway ? ["api","v1","avatars","presets"] : ["dashboard","avatars"]) + [preset + ".png"])
        guard let data = try? await Dashboard.fetch(url,token:s.unifiedGateway ? s.accessToken : nil).0 else { return nil }
        return Self.thumbnail(data)
    }
}
