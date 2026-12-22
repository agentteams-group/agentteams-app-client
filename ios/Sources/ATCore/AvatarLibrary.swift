import Foundation

public struct AvatarCatalog: Decodable, Sendable {
    public struct Series: Decodable, Identifiable, Sendable {
        public let id, label: String
    }
    public struct Preset: Decodable, Identifiable, Sendable {
        public let id, label, series: String
        public var male: Bool {
            [4,5,6,9,11,12,14,17,18,21,23,24].contains { id == "open-peeps-\($0)" }
        }
    }
    public let series: [Series]
    public let presets: [Preset]
}

public enum AvatarSelection: Sendable {
    case preset(String)
    case image(Data, String)
}

// One instance per signed-in account. No cookies or private images in the shared URL cache.
public actor AvatarLibrary {
    private let api: APIClient
    private let session: AccountSession
    private let cookie: String?
    private let images = NSCache<NSString, NSData>()
    public private(set) var cached: AvatarCatalog?

    public init(api: APIClient, session: AccountSession, cookie: String? = nil) {
        self.api = api
        self.session = session
        self.cookie = cookie ?? session.dashboard?.cookie
        images.totalCostLimit = 16 << 20
    }

    private func request(_ route: [String], query: [String:String] = [:]) throws -> URLRequest {
        if session.unifiedGateway {
            return try api.dashboardURLRequest(session,route:["agentteams","avatars"] + route,query:query)
        }
        guard let cookie else { throw APIError.http(401,"Dashboard") }
        let url = session.controller.url(["dashboard","api","agentteams","avatars"] + route + [""],query:query)
        var req = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData)
        req.httpShouldHandleCookies = false
        req.setValue(cookie,forHTTPHeaderField:"Cookie")
        return req
    }

    private func send(_ req: URLRequest) async throws -> Data {
        let (data,response) = try await api.transport.data(for:req)
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        guard [200,204].contains(http.statusCode) else {
            let message = try? JSONDecoder().decode([String:String].self,from:data)["error"]
            throw APIError.http(http.statusCode,message ?? "Dashboard")
        }
        return data
    }

    public func refresh() async throws -> AvatarCatalog {
        let data = try await send(request(["presets"],query:["kind":"human"]))
        let catalog = try JSONDecoder().decode(AvatarCatalog.self,from:data)
        guard !catalog.series.isEmpty, !catalog.presets.isEmpty,
              Set(catalog.series.map(\.id)).count == catalog.series.count,
              Set(catalog.presets.map(\.id)).count == catalog.presets.count,
              catalog.presets.allSatisfy({ $0.id.range(of:"^[a-zA-Z0-9_-]+$",options:.regularExpression) != nil })
        else { throw APIError.invalidResponse }
        cached = catalog
        return catalog
    }

    public func image(_ id: String) async throws -> Data {
        guard cached?.presets.contains(where: { $0.id == id }) == true else { throw APIError.invalidResponse }
        if let data = images.object(forKey:id as NSString) { return data as Data }
        let path = ["dashboard","avatars"] + (id.hasPrefix("local-") ? ["local"] : []) + [id + ".png"]
        var req = session.unifiedGateway ? try request(["presets",id + ".png"]) : URLRequest(url:session.controller.url(path))
        req.httpShouldHandleCookies = false
        let data = try await send(req)
        guard data.starts(with:[137,80,78,71]), data.count <= 2 << 20 else { throw APIError.invalidResponse }
        images.setObject(data as NSData,forKey:id as NSString,cost:data.count)
        return data
    }

    public func save(_ choice: AvatarSelection, name: String) async throws -> Bool {
        guard TeamFile.valid(name) else { throw APIError.invalidAddress }
        var req = try request(["human",name])
        req.httpMethod = "PUT"
        if session.controller == session.matrix {
            req.setValue("Bearer " + session.accessToken,forHTTPHeaderField:"Authorization")
        }
        switch choice {
        case .preset(let id):
            guard cached?.presets.contains(where: { $0.id == id }) == true else { throw APIError.invalidResponse }
            req.httpBody = try JSONEncoder().encode(["preset":id])
            req.setValue("application/json",forHTTPHeaderField:"Content-Type")
        case .image(let data,let mime):
            guard !data.isEmpty, data.count <= 2 << 20, ["image/png","image/jpeg","image/webp","image/gif"].contains(mime)
            else { throw APIError.invalidResponse }
            req.httpBody = data
            req.setValue(mime,forHTTPHeaderField:"Content-Type")
        }
        let data = try await send(req)
        if data.isEmpty { return true }
        struct Result: Decodable { let matrixSynced: Bool }
        return try JSONDecoder().decode(Result.self,from:data).matrixSynced
    }
}
