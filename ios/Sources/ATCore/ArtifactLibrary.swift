import Foundation
import CryptoKit

// Private Matrix account data. Only references move, never the published task files.
package struct ArtifactLibrary: Codable, Equatable {
    package var folders: [String] = []
    package var locations: [String:String] = [:]
    package var uploads: [String] = []
    package var removed: Set<String>?
    package init() {}

    package func deleting(_ item: String) -> Self {
        var next = self
        if item.hasPrefix("folder:") {
            let folder = String(item.dropFirst(7))
            func inside(_ path: String) -> Bool { path == folder || path.hasPrefix(folder + "/") }
            next.folders.removeAll(where:inside)
            for (key,path) in locations where inside(path) { next = next.deleting(key) }
        } else {
            next.locations[item] = nil
            if item.hasPrefix("upload:") { next.uploads.removeAll { $0 == String(item.dropFirst(7)) } }
            else { next.removed = (removed ?? []).union([item]) }
        }
        return next
    }

    package static func digest(_ fields: [String]) -> String {
        SHA256.hash(data:Data(fields.joined(separator:"\0").utf8)).map { String(format:"%02x",$0) }.joined()
    }

    package static func child(_ parent: String, _ name: String) -> String {
        parent.isEmpty ? name : parent + "/" + name
    }

    package func adding(_ input: String, in parent: String) -> Self? {
        let name = input.trimmingCharacters(in:.whitespacesAndNewlines)
        let path = Self.child(parent,name)
        guard WorkspaceFile.safeName(name), name.utf8.count <= 150,
              name.rangeOfCharacter(from:.controlCharacters) == nil,
              !folders.contains(path) else { return nil }
        var next = self
        next.folders.append(path)
        return next
    }

    package func moving(_ key: String, to target: String) -> Self? {
        guard target.isEmpty || folders.contains(target) else { return nil }
        var next = self
        if key.hasPrefix("folder:") {
            let old = String(key.dropFirst(7))
            guard folders.contains(old), let name = old.split(separator:"/").last,
                  target != old, !target.hasPrefix(old + "/") else { return nil }
            let dest = Self.child(target,String(name))
            guard !folders.contains(dest) else { return nil }
            func replace(_ path: String) -> String {
                path == old || path.hasPrefix(old + "/") ? dest + path.dropFirst(old.count) : path
            }
            next.folders = folders.map(replace)
            next.locations = locations.mapValues(replace)
        } else {
            guard (locations[key] ?? "") != target else { return nil }
            next.locations[key] = target.isEmpty ? nil : target
        }
        return next
    }
}

extension APIClient {
    package func artifactLibrary(_ session: AccountSession, scope: String, save: ArtifactLibrary? = nil) async throws -> ArtifactLibrary {
        let path = ["user",session.userID,"account_data","org.agentteams.artifacts.v1." + scope]
        if let save {
            let body = try JSONDecoder().decode([String:JSONValue].self,from:JSONEncoder().encode(save))
            _ = try await matrix([String:JSONValue].self, session, path, method:"PUT",body:body)
            return save
        }
        do { return try await matrix(ArtifactLibrary.self,session,path) }
        catch APIError.http(404,_) { return ArtifactLibrary() }
    }
}
