import Foundation
import CryptoKit

package struct ArtifactLocations {
    package var personal: [WorkspaceFile] = []
    package var shared: [TeamFile] = []
    package var incomplete: [String] = []
    package var count: Int { personal.count + shared.count }
}

extension FileDownload {
    // Keep the temporary file alive while hashing the original, never a preview.
    package func contentDigest() async throws -> String {
        let handle = try FileHandle(forReadingFrom:url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount:128 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data:chunk)
        }
        return hash.finalize().map { String(format:"%02x",$0) }.joined()
    }
}

extension WorkspaceFile {
    // Only immutable published artifacts use the content digest as their version.
    package var publishedDigest: String? {
        guard case let .artifact(_,_,id?,version?) = source,
              [id,version].allSatisfy({ $0.utf8.count == 64 && $0.utf8.allSatisfy {
                  (48...57).contains($0) || (97...102).contains($0)
              } }) else { return nil }
        return version
    }

    func isSourcePath(_ parts: [String], in team: Team) -> Bool {
        guard case let .artifact(task,scope,_,_) = source,
              scope == team.name || scope == team.title else { return false }
        if let declared = query["path"] { return declared == "shared/" + parts.joined(separator:"/") }
        let key = parts.joined(separator:"/")
        return key == "tasks/\(task)/workspace/\(name)" || key == "tasks/\(task)/\(name)"
    }
}

extension APIClient {
    package func artifactLocations(_ session: AccountSession, file: WorkspaceFile,
                                   owner: String, teams: [Team]) async throws -> ArtifactLocations {
        guard case .artifact = file.source else { throw APIError.invalidResponse }
        let locations = try await artifactLocations(session,files:[file],owner:owner,teams:teams)
        return locations[file] ?? ArtifactLocations()
    }

    package func artifactLocations(_ session: AccountSession, files: [WorkspaceFile],
                                   owner: String, teams: [Team]) async throws -> [WorkspaceFile:ArtifactLocations] {
        var results: [WorkspaceFile:ArtifactLocations] = [:]
        for file in files {
            if case .artifact = file.source { results[file] = ArtifactLocations() }
        }
        guard !results.isEmpty else { return [:] }
        let sources = Array(results.keys)
        var digests: [WorkspaceFile:String] = [:]
        var failed = Set<WorkspaceFile>()
        var sizes: [WorkspaceFile:Int64] = [:]
        // Resolve missing sizes once instead of downloading every workspace file.
        for file in sources where file.size == nil {
            do {
                let original = try await localFile(session,file:file)
                sizes[file] = original.size
                digests[file] = try await original.contentDigest()
            } catch { try Task.checkCancellation(); failed.insert(file) }
        }
        func candidates(_ bytes: Int64?) -> [WorkspaceFile] {
            sources.filter { !failed.contains($0) && (bytes == nil || bytes == ($0.size ?? sizes[$0])) }
        }
        func matching(_ candidates: [WorkspaceFile], _ copy: FileDownload) async throws -> [WorkspaceFile] {
            let digest = try await copy.contentDigest()
            for file in candidates where digests[file] == nil && !failed.contains(file) {
                do {
                    if let published = file.publishedDigest { digests[file] = published }
                    else {
                        let original = try await localFile(session,file:file)
                        digests[file] = try await original.contentDigest()
                    }
                } catch { try Task.checkCancellation(); failed.insert(file) }
            }
            return candidates.filter { digests[$0] == digest }
        }
        var incomplete: [String] = []
        var cursor: String?
        var cursors = Set<String>()
        var partial = false
        do {
            repeat {
                try Task.checkCancellation()
                var query = ["recursive":"1", "limit":"1000"]
                query["cursor"] = cursor
                let page = try await request(FilePage.self,server:session.controller,
                    path:["api","v1","humans",owner,"files"],token:session.accessToken,query:query)
                for entry in page.entries {
                    let eligible = candidates(entry.size)
                    if eligible.isEmpty { continue }
                    try Task.checkCancellation()
                    guard let item = entry.file(owner:owner) else { partial = true; continue }
                    do {
                        let copy = try await localFile(session,file:item)
                        for file in try await matching(eligible,copy) { results[file]?.personal.append(item) }
                    } catch { try Task.checkCancellation(); partial = true }
                }
                cursor = page.nextKey
                if let cursor, !cursors.insert(cursor).inserted { throw APIError.invalidResponse }
            } while cursor?.isEmpty == false
        } catch { try Task.checkCancellation(); partial = true }
        if partial { incomplete.append("个人文件") }

        for team in teams {
            partial = false
            var folders: [[String]] = [[]]
            while let folder = folders.popLast() {
                try Task.checkCancellation()
                do {
                    let items = try await teamFiles(session,team:team,folder:folder)
                    for item in items {
                        try Task.checkCancellation()
                        let parts = item.components
                        // Immutable task blobs are the source, not user-saved files.
                        if parts.count == 3 && parts[0] == "tasks" && parts[2] == "artifacts" && item.directory { continue }
                        if item.directory { folders.append(parts); continue }
                        let eligible = candidates(item.size).filter { !$0.isSourcePath(parts,in:team) }
                        if eligible.isEmpty { continue }
                        do {
                            let copy = try await localFile(session,file:item)
                            for file in try await matching(eligible,copy) { results[file]?.shared.append(item) }
                        } catch { try Task.checkCancellation(); partial = true }
                    }
                } catch { try Task.checkCancellation(); partial = true }
            }
            if partial { incomplete.append(team.title) }
        }
        try Task.checkCancellation()
        for file in sources {
            results[file]?.incomplete = incomplete + (failed.contains(file) ? ["原始产物"] : [])
        }
        return results
    }
}
