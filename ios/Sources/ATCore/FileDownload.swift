import Foundation
import CryptoKit

/// Keep the file alive while previewing or sharing it. Each instance owns a private temporary directory.
public final class FileDownload: Sendable {
    package static let previewDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("AgentTeamsFilePreviews",isDirectory:true)
    public let url: URL
    public let size: Int64

    package convenience init(temporary: URL, name: String) throws {
        let manager = FileManager.default
        let size = try (manager.attributesOfItem(atPath:temporary.path)[.size] as? NSNumber)?.int64Value ?? 0
        try self.init(name:name,size:size) { try manager.moveItem(at:temporary,to:$0) }
    }

    package convenience init(previewing data: Data, name: String) throws {
        try self.init(name:name,size:Int64(data.count)) { try data.write(to:$0) }
    }

    fileprivate init(name: String, size: Int64, write: (URL) throws -> Void) throws {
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
            return try await mediaCache.original(session,mxc:mxc,name:name) {
                try await self.media(mxc:mxc,operation:"download") { path in
                    let request = try self.fileRequest(session,path:path,query:[:],matrix:true)
                    // Only retry reads of immutable Matrix media. Never cache a partial original.
                    for attempt in 0...2 {
                        try Task.checkCancellation()
                        do {
                            let result = try await self.downloadFile(request,name:name)
                            if let expected = file.size, expected > 0, result.size != expected {
                                throw URLError(.badServerResponse)
                            }
                            return result
                        } catch let error as URLError where attempt < 2 &&
                            (error.code == .networkConnectionLost || error.code == .timedOut) {
                            try await Task.sleep(for:.milliseconds(attempt == 0 ? 300 : 900))
                        }
                    }
                    throw APIError.invalidResponse
                }
            }
        }
        let request = try fileRequest(session,path:file.path,query:file.query,matrix:false)
        if !file.sensitive, WorkspaceFile.audioExtensions.contains((name as NSString).pathExtension.lowercased()) {
            if let digest = file.publishedDigest, case let .artifact(task,team,id?,_) = file.source {
                // The artifact endpoint may send a whole 200 even for a matching ETag.
                // Check current read access with the small task catalog instead.
                return try await mediaCache.validated(session,request:request,name:name,confirm:{ copy in
                    let query = team.flatMap { $0.isEmpty ? nil : ["team":$0] } ?? [:]
                    let (data, response) = try await self.serviceRequest(session,route:file.path,query:query)
                    let list = try JSONDecoder().decode(ArtifactList.self,from:data)
                    guard response.statusCode == 200, list.taskId == task else { throw APIError.invalidResponse }
                    guard let item = list.files?.first(where:{ $0.artifactId == id }) else {
                        // Older versions may still be readable by ID, never reuse without a match.
                        return false
                    }
                    guard item.sensitive != true, item.kind == "output", item.name == file.name,
                          (item.taskId ?? task) == task, item.version == digest, item.size == copy.size else {
                        return false
                    }
                    return try await copy.contentDigest() == digest
                },download:{ try await self.transport.download(for:$0) })
            }
            return try await mediaCache.validated(session,request:request,name:name,download:{ try await self.transport.download(for:$0) })
        }
        return try await downloadFile(request,name:name)
    }

    public func localFile(_ session: AccountSession, file: TeamFile) async throws -> FileDownload {
        guard !file.directory, !file.components.isEmpty, file.components.allSatisfy(TeamFile.valid) else {
            throw APIError.invalidAddress
        }
        let request = try serviceURLRequest(session,route:["collaboration-files"],
                                              query:["team":file.team,"key":file.key])
        if WorkspaceFile.audioExtensions.contains((file.name as NSString).pathExtension.lowercased()) {
            return try await mediaCache.validated(session,request:request,name:file.name,download:{ try await self.transport.download(for:$0) })
        }
        return try await downloadFile(request,name:file.name)
    }
}

extension WorkspaceFile {
    package static let audioExtensions: Set<String> = ["mp3","wav","m4a","aac","flac","ogg"]
}

/// Only Matrix originals can be reused offline. Preview owners get separate
/// files so exporting, deleting or editing a preview cannot mutate the cache.
package actor ChatMediaCache {
    package static let shared = ChatMediaCache(directory:URL.cachesDirectory.appendingPathComponent("org.agentteams.chat-originals"))
    private let root: URL
    private let budget: Int64
    private let manager = FileManager.default
    private var generation = 0

    package init(directory:URL,budget:Int64 = 512 * 1024 * 1024) {
        root = directory
        self.budget = budget
    }

    package func clear(_ account:UUID) {
        generation += 1
        try? manager.removeItem(at:root.appendingPathComponent(account.uuidString))
    }

    package func clearAll() throws {
        generation += 1
        if manager.fileExists(atPath:root.path) { try manager.removeItem(at:root) }
    }

    package func original(_ session:AccountSession,mxc:String,name:String,limit:Int? = nil,
                          load:@Sendable () async throws -> FileDownload) async throws -> FileDownload {
        try Task.checkCancellation()
        let key = [session.matrix.base.absoluteString,session.userID,mxc].joined(separator:"\0")
        let digest = SHA256.hash(data:Data(key.utf8)).map { String(format:"%02x",$0) }.joined()
        let folder = root.appendingPathComponent(session.id.uuidString)
        let entry = folder.appendingPathComponent(digest)
        let saved = entry.appendingPathComponent("data")
        let length = entry.appendingPathComponent("size")
        if let value = try? String(contentsOf:length,encoding:.utf8),let size = Int64(value),size > 0,
           let attrs = try? manager.attributesOfItem(atPath:saved.path),
           (attrs[.size] as? NSNumber)?.int64Value == size {
            if let limit,size > limit { throw CocoaError(.fileReadTooLarge) }
            if let hit = try? FileDownload(name:name,size:size,write:{ try manager.copyItem(at:saved,to:$0) }) {
                try? manager.setAttributes([.modificationDate:Date()],ofItemAtPath:entry.path)
                return hit
            }
        }
        let stamp = generation
        let file = try await load()
        try Task.checkCancellation()
        guard stamp == generation,file.size > 0,file.size <= budget else { return file }
        store(file,at:entry,etag:nil)
        return file
    }

    /// Mutable files need a current authorization check, even on a cache hit.
    package func validated(_ session:AccountSession,request:URLRequest,name:String,
                           confirm:(@Sendable (FileDownload) async throws -> Bool)? = nil,
                           download:@Sendable (URLRequest) async throws -> (URL,URLResponse)) async throws -> FileDownload {
        guard let url = request.url, WorkspaceFile.safeName(name) else { throw APIError.invalidAddress }
        try Task.checkCancellation()
        let key = ["controller-audio",session.userID,url.absoluteString].joined(separator:"\0")
        let digest = SHA256.hash(data:Data(key.utf8)).map { String(format:"%02x",$0) }.joined()
        let entry = root.appendingPathComponent(session.id.uuidString).appendingPathComponent(digest)
        let saved = entry.appendingPathComponent("data")
        let stamp = generation
        var read = request
        read.cachePolicy = .reloadIgnoringLocalCacheData
        // Pin the validated bytes before suspension. A concurrent refresh or eviction
        // must never substitute another version for the ETag on this request.
        var hit: FileDownload?
        if let tag = try? String(contentsOf:entry.appendingPathComponent("etag"),encoding:.utf8),
           let value = try? String(contentsOf:entry.appendingPathComponent("size"),encoding:.utf8),
           let size = Int64(value), size > 0, !tag.isEmpty,
           let attrs = try? manager.attributesOfItem(atPath:saved.path),
           (attrs[.size] as? NSNumber)?.int64Value == size {
            hit = try? FileDownload(name:name,size:size,write:{ try manager.copyItem(at:saved,to:$0) })
            if hit != nil { read.setValue(tag,forHTTPHeaderField:"If-None-Match") }
        }
        if let copy = hit, let confirm {
            do {
                let valid = try await confirm(copy)
                try Task.checkCancellation()
                guard stamp == generation else { throw CancellationError() }
                if valid {
                    try? manager.setAttributes([.modificationDate:Date()],ofItemAtPath:entry.path)
                    return copy
                }
                // A damaged or unconfirmed copy must not be revived by a 304.
                hit = nil
                read.setValue(nil,forHTTPHeaderField:"If-None-Match")
                try? manager.removeItem(at:entry)
            } catch APIError.http(let code, let detail) where [401,403,404,410].contains(code) {
                if stamp == generation { try? manager.removeItem(at:entry) }
                throw APIError.http(code,detail)
            }
        }
        let (temporary,response) = try await download(read)
        defer { try? manager.removeItem(at:temporary) }
        try Task.checkCancellation()
        guard stamp == generation else { throw CancellationError() }
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        let noStore = http.value(forHTTPHeaderField:"Cache-Control")?.lowercased().contains("no-store") == true
        if noStore || [401,403,404,410].contains(http.statusCode) { try? manager.removeItem(at:entry) }
        if http.statusCode == 304, let hit {
            try? manager.setAttributes([.modificationDate:Date()],ofItemAtPath:entry.path)
            return hit
        }
        guard http.statusCode == 200 else {
            throw APIError.http(http.statusCode,HTTPURLResponse.localizedString(forStatusCode:http.statusCode))
        }
        let file = try FileDownload(temporary:temporary,name:name)
        if http.value(forHTTPHeaderField:"Content-Encoding") == nil,
           http.expectedContentLength >= 0, http.expectedContentLength != file.size { throw APIError.invalidResponse }
        if !noStore, let tag = http.value(forHTTPHeaderField:"ETag"), !tag.isEmpty,
           file.size > 0, file.size <= budget {
            store(file,at:entry,etag:tag)
        } else { try? manager.removeItem(at:entry) }
        return file
    }

    private func store(_ file: FileDownload, at entry: URL, etag: String?) {
        let folder = entry.deletingLastPathComponent()
        let stage = folder.appendingPathComponent(UUID().uuidString)
        do {
            try manager.createDirectory(at:stage,withIntermediateDirectories:true)
            try manager.copyItem(at:file.url,to:stage.appendingPathComponent("data"))
            try String(file.size).write(to:stage.appendingPathComponent("size"),atomically:false,encoding:.utf8)
            if let etag {
                try etag.write(to:stage.appendingPathComponent("etag"),atomically:false,encoding:.utf8)
            }
            try? manager.removeItem(at:entry)
            try manager.moveItem(at:stage,to:entry)
            trim()
        } catch { try? manager.removeItem(at:stage) }
    }

    private func trim() {
        var items:[(URL,Date,Int64)] = []
        for folder in (try? manager.contentsOfDirectory(at:root,includingPropertiesForKeys:nil)) ?? [] {
            for entry in (try? manager.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.contentModificationDateKey])) ?? [] {
                let date = try? entry.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate
                let attrs = try? manager.attributesOfItem(atPath:entry.appendingPathComponent("data").path)
                items.append((entry,date ?? .distantPast,(attrs?[.size] as? NSNumber)?.int64Value ?? 0))
            }
        }
        var remaining = budget
        for (index,item) in items.sorted(by:{ $0.1 > $1.1 }).enumerated() {
            if index >= 512 || item.2 == 0 || item.2 > remaining { try? manager.removeItem(at:item.0) }
            else { remaining -= item.2 }
        }
    }
}
