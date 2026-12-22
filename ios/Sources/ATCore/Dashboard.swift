import Foundation

// Only the explicitly linked account carries a Dashboard cookie. It stays in the session vault.
struct DashboardAccess: Codable, Sendable {
    let id: UUID
    let cookie: String
    let matrixToken: String
}

public struct TeamFile: Identifiable, Hashable, Sendable {
    public let team, root: String
    public let components: [String]
    public let directory: Bool
    public let size: Int64?
    public var name: String { components.last ?? "" }
    public var displayName: String {
        directory ? name : (SaveDirectory.displayName(for:components) ?? name)
    }
    public var key: String { components.joined(separator: "/") }
    public var id: String { root + key + (directory ? "/" : "") }

    static func valid(_ name: String) -> Bool {
        WorkspaceFile.safeName(name) && !name.unicodeScalars.contains { $0.value < 32 || $0.value == 127 }
    }
}

extension APIClient {
    func dashboardURLRequest(_ session: AccountSession, route: [String], query: [String:String]) throws -> URLRequest {
        guard route.allSatisfy(TeamFile.valid) else { throw APIError.invalidAddress }
        if session.unifiedGateway && route.starts(with:["agentteams","avatars"]) {
            let url = session.controller.url(["api","v1"] + route.dropFirst(),query:query)
            var request = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData)
            request.httpShouldHandleCookies = false
            request.setValue("Bearer " + session.accessToken,forHTTPHeaderField:"Authorization")
            return request
        }
        let url = session.controller.url(["dashboard","api"] + route + [""], query: query)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpShouldHandleCookies = false
        if session.unifiedGateway && route.first == "agentteams" {
            request.setValue("Bearer " + session.accessToken, forHTTPHeaderField: "Authorization")
        } else if route != ["auth","login"] {
            guard let access = session.dashboard else { throw APIError.http(401,"Dashboard") }
            request.setValue(access.cookie, forHTTPHeaderField: "Cookie")
        }
        return request
    }

    func dashboardRequest(_ session: AccountSession, route: [String], query: [String:String] = [:],
                                  data: Data? = nil, mime: String = "application/json") async throws -> (Data, HTTPURLResponse) {
        var request = try dashboardURLRequest(session,route:route,query:query)
        if let data {
            request.httpMethod = "POST"
            request.httpBody = data
            request.setValue(mime, forHTTPHeaderField: "Content-Type")
        }
        let (bytes, response) = try await transport.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let detail = try? JSONDecoder().decode([String:JSONValue].self, from: bytes)
            throw APIError.http(http.statusCode, detail?["error"]?.string ?? "Dashboard")
        }
        return (bytes, http)
    }

    public func connectDashboard(_ session: AccountSession, password: String) async throws -> AccountSession {
        let login = try JSONEncoder().encode(["username":session.userID, "password":password])
        let (data, http) = try await dashboardRequest(session, route:["auth","login"], data:login)
        let result = try JSONDecoder().decode([String: JSONValue].self, from:data)
        guard let url = http.url, let raw = http.value(forHTTPHeaderField:"Set-Cookie"),
              let cookie = HTTPCookie.cookies(withResponseHeaderFields:["Set-Cookie":raw], for:url)
                .first(where: { $0.name == "at_dash_sess" && !$0.value.isEmpty }),
              !cookie.isSecure || url.scheme == "https" else { throw APIError.invalidResponse }
        let identity = result["matrix"]?.object
        let sameAccount = identity?["userId"] == .string(session.userID) && result["mode"] == .string("matrix")
        let token = sameAccount ? identity?["accessToken"]?.string ?? "" : ""
        var linked = session
        linked.dashboard = DashboardAccess(id: UUID(), cookie: cookie.name + "=" + cookie.value, matrixToken: token)
        do {
            guard result["success"] == .bool(true), sameAccount, !token.isEmpty, token != session.accessToken else {
                throw APIError.invalidResponse
            }
            let profile = try await me(session)
            guard result["user"]?.object?["username"] == .string(profile.name) else { throw APIError.invalidResponse }
            return linked
        } catch {
            await logoutDashboard(linked)
            throw error
        }
    }

    public func logoutDashboard(_ session: AccountSession) async {
        guard let access = session.dashboard else { return }
        _ = try? await dashboardRequest(session, route:["auth","logout"], data:Data("{}".utf8))
        guard !access.matrixToken.isEmpty, access.matrixToken != session.accessToken else { return }
        _ = try? await request([String:JSONValue].self, server: session.matrix, path:["_matrix","client","v3","logout"],
                               token:access.matrixToken, method:"POST", body:[:])
    }

    public func dashboardAvatar(_ session: AccountSession, name: String, agent: Bool) async throws -> Data {
        try await dashboardRequest(session, route:["agentteams","avatars",agent ? "agent" : "human",name]).0
    }

    public func teamFiles(_ session: AccountSession, team: Team, folder: [String], includeMarkers: Bool = false) async throws -> [TeamFile] {
        struct Listing: Decodable {
            struct Item: Decodable {
                let key: String
                let size: Int64?
                let isPrefix: Bool
            }
            let root: String
            let objects: [Item]
        }
        guard folder.allSatisfy(TeamFile.valid), TeamFile.valid(team.name), TeamFile.valid(team.title) else {
            throw APIError.invalidAddress
        }
        let (bytes, _) = try await dashboardRequest(session, route:["agentteams","collaboration-files"],
                                                    query:["team":team.name, "prefix":folder.joined(separator:"/")])
        let list = try JSONDecoder().decode(Listing.self, from: bytes)
        guard list.root == "teams/\(team.title)/shared/" else { throw APIError.invalidResponse }
        return list.objects.compactMap { item in
            var path = item.key.components(separatedBy:"/")
            if item.isPrefix && path.last == "" { path.removeLast() }
            if !includeMarkers && !item.isPrefix && item.size == 0 && (path.last == ".keep" || path.last == ".agentteams-keep") { return nil }
            guard path.count == folder.count + 1,
                  path.starts(with:folder), path.allSatisfy(TeamFile.valid) else { return nil }
            return TeamFile(team:team.name, root:list.root, components:path, directory:item.isPrefix, size:item.size)
        }
    }

    public func teamData(_ session: AccountSession, file: TeamFile) async throws -> Data {
        guard !file.directory, !file.components.isEmpty, file.components.allSatisfy(TeamFile.valid) else {
            throw APIError.invalidAddress
        }
        return try await dashboardRequest(session, route:["agentteams","collaboration-files"],
                                          query:["team":file.team,"key":file.key]).0
    }
}

public enum SaveDirectory: String, Sendable {
    case chat = "聊天附件"
    case task = "任务文件"

    public static func displayName(for path: [String]) -> String? {
        guard path.count == 2, SaveDirectory(rawValue:path[0]) != nil else { return nil }
        return storedName(path[1])
    }

    // A saved file keeps its collision-resistant storage key when moved.
    package static func storedName(_ name: String) -> String? {
        guard name.count > 37, name.dropFirst(36).first == "-", UUID(uuidString:String(name.prefix(36))) != nil else { return nil }
        return String(name.dropFirst(37))
    }
}

extension APIClient {
    public func saveToPersonal(_ session: AccountSession, human: String, directory: SaveDirectory,
                               name: String, data: Data, mime: String, verifyReceipt: Bool = false) async throws -> WorkspaceFile {
        guard TeamFile.valid(human), TeamFile.valid(name) else { throw APIError.invalidAddress }
        // Controller putFile does not enforce If-None-Match on every deployment.
        let saved = WorkspaceFile(name:"\(UUID().uuidString)-\(name)",
                                  source:.personal(owner:human, folder:[directory.rawValue]), size:Int64(data.count))
        let response = try await bytes(session, path:saved.path, data:data, mime:mime, createOnly:true)
        if verifyReceipt {
            struct Receipt: Decodable { let path: String; let size: Int }
            guard let receipt = try? JSONDecoder().decode(Receipt.self,from:response),
                  receipt.path == saved.path.suffix(3).joined(separator:"/"),
                  receipt.size == data.count else { throw APIError.invalidResponse }
        }
        return saved
    }

    public func saveToTeam(_ session: AccountSession, team: Team, human: String, directory: SaveDirectory,
                           name: String, data: Data, mime: String) async throws -> TeamFile {
        guard team.includes(human:human) else { throw APIError.http(403,"没有此团队的写入权限") }
        guard TeamFile.valid(team.name), TeamFile.valid(team.title), TeamFile.valid(name),
              !name.contains("\""), !mime.contains("\r"), !mime.contains("\n") else { throw APIError.invalidAddress }
        let boundary = UUID().uuidString
        var body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(name)\"\r\nContent-Type: \(mime)\r\n\r\n".utf8)
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        let (response, _) = try await dashboardRequest(session, route:["agentteams","collaboration-files"],
            query:["team":team.name,"prefix":directory.rawValue + "/"], data:body, mime:"multipart/form-data; boundary=\(boundary)")
        let result = try JSONDecoder().decode([String:String].self,from:response)
        guard let parts = result["key"]?.components(separatedBy:"/"), parts.count == 2,
              parts.first == directory.rawValue, parts.allSatisfy(TeamFile.valid) else { throw APIError.invalidResponse }
        return TeamFile(team:team.name, root:"teams/\(team.title)/shared/", components:parts, directory:false, size:Int64(data.count))
    }
}
