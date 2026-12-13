import Foundation

/// Keep the file alive while previewing or sharing it. Each instance owns a private temporary directory.
public final class FileDownload: Sendable {
    package static let previewDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("AgentTeamsFilePreviews",isDirectory:true)
    public let url: URL
    public let size: Int64

    fileprivate convenience init(temporary: URL, name: String) throws {
        let manager = FileManager.default
        let size = try (manager.attributesOfItem(atPath:temporary.path)[.size] as? NSNumber)?.int64Value ?? 0
        try self.init(name:name,size:size) { try manager.moveItem(at:temporary,to:$0) }
    }

    package convenience init(previewing data: Data, name: String) throws {
        try self.init(name:name,size:Int64(data.count)) { try data.write(to:$0) }
    }

    private init(name: String, size: Int64, write: (URL) throws -> Void) throws {
        guard WorkspaceFile.safeName(name) else { throw APIError.invalidAddress }
        self.size = size
        let manager = FileManager.default
        let folder = Self.previewDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        url = folder.appendingPathComponent(name)
        try manager.createDirectory(at:folder,withIntermediateDirectories:true)
        do { try write(url) }
        catch { try? manager.removeItem(at:folder); throw error }
    }

    deinit { try? FileManager.default.removeItem(at:url.deletingLastPathComponent()) }
}

extension APIClient {
    private func downloadFile(_ request: URLRequest, name: String) async throws -> FileDownload {
        guard WorkspaceFile.safeName(name) else { throw APIError.invalidAddress }
        let (temporary,response) = try await transport.download(for:request)
        defer { try? FileManager.default.removeItem(at:temporary) }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        // This GET requests the complete original. A partial response must never be shared as one.
        guard http.statusCode == 200 else {
            throw APIError.http(http.statusCode,HTTPURLResponse.localizedString(forStatusCode:http.statusCode))
        }
        return try FileDownload(temporary:temporary,name:name)
    }

    public func localFile(_ session: AccountSession, file: WorkspaceFile) async throws -> FileDownload {
        guard let name = file.localName else { throw APIError.invalidAddress }
        if case let .matrix(mxc) = file.source {
            return try await media(mxc:mxc,operation:"download") { path in
                try await downloadFile(fileRequest(session,path:path,query:[:],matrix:true),name:name)
            }
        }
        return try await downloadFile(fileRequest(session,path:file.path,query:file.query,matrix:false),name:name)
    }

    public func localFile(_ session: AccountSession, file: TeamFile) async throws -> FileDownload {
        guard !file.directory, !file.components.isEmpty, file.components.allSatisfy(TeamFile.valid) else {
            throw APIError.invalidAddress
        }
        let request = try dashboardURLRequest(session,route:["agentteams","collaboration-files"],
                                              query:["team":file.team,"key":file.key])
        return try await downloadFile(request,name:file.name)
    }
}
