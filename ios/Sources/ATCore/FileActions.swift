import Foundation
import CryptoKit

package struct FileArea: Sendable {
    package let owner: String
    package let team: Team?
    package init(owner: String, team: Team?) {
        self.owner = owner
        self.team = team
    }

    package static func validName(_ name: String) -> Bool {
        TeamFile.valid(name) && name != ".keep" && name != ".agentteams-keep" &&
            name.utf8.count <= 255 && !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
    }

    package static func destination(_ source: [String], in folder: [String], copying: Bool) -> [String]? {
        guard let name = source.last, !folder.starts(with:source),
              source.allSatisfy(validName), folder.allSatisfy(validName) else { return nil }
        if folder == Array(source.dropLast()) {
            return copying ? folder + ["副本-" + name] : nil
        }
        return folder + [name]
    }
}

extension APIClient {
    // Read shared files through the existing permission-filtered Dashboard route.
    package func fileRequest(_ session: AccountSession, area: FileArea, path: [String],
                             method: String = "GET", data: Data? = nil, digest: String? = nil) async throws -> Data {
        guard !path.isEmpty, path.allSatisfy(TeamFile.valid), TeamFile.valid(area.owner),
              ["GET","PUT","DELETE"].contains(method) else { throw APIError.invalidAddress }
        let root: [String]
        if let team = area.team {
            guard TeamFile.valid(team.name) else { throw APIError.invalidAddress }
            if method == "GET" {
                return try await dashboardRequest(session,route:["agentteams","collaboration-files"],
                    query:["team":team.name,"key":path.joined(separator:"/")]).0
            }
            root = ["teams",team.name,"shared-files"]
        } else { root = ["humans",area.owner,"files"] }
        var request = URLRequest(url:session.controller.url(["api","v1"] + root + path,query:[:]),
                                 cachePolicy:.reloadIgnoringLocalCacheData)
        request.httpShouldHandleCookies = false
        request.httpMethod = method
        request.setValue("Bearer " + session.accessToken, forHTTPHeaderField:"Authorization")
        if method == "PUT" {
            guard let data, data.count <= 64 * 1024 * 1024 else { throw APIError.http(413,"") }
            request.httpBody = data
            request.setValue("*",forHTTPHeaderField:"If-None-Match")
            request.setValue("application/octet-stream",forHTTPHeaderField:"Content-Type")
        } else if method == "DELETE" {
            guard let digest, !digest.isEmpty else { throw APIError.invalidResponse }
            request.setValue(digest,forHTTPHeaderField:"X-File-SHA256")
        }
        let (bytes,response) = try await transport.data(for:request)
        guard let http = response as? HTTPURLResponse, http.url == request.url else { throw APIError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.http(http.statusCode,http.statusCode == 412 ? "存在同名文件或原件已变化，请刷新。" : "无法操作该文件")
        }
        return bytes
    }

    package static func fileDigest(_ data: Data) -> String {
        SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
    }

    package func createFile(_ session: AccountSession, area: FileArea, path: [String], data: Data) async throws {
        _ = try await fileRequest(session,area:area,path:path,method:"PUT",data:data)
        let saved = try await fileRequest(session,area:area,path:path)
        guard saved == data else { throw APIError.http(409,"写入校验失败，已保留原件。") }
    }
}
