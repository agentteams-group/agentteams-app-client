import Foundation
import CryptoKit
import ATCore

// One serial writer orders replacements, removal on leave and manual clearing.
final class MessageCache: Sendable {
    private let directory: URL
    private let queue = DispatchQueue(label:"AgentTeams.messageCache",qos:.utility)

    init(directory:URL = URL.cachesDirectory.appendingPathComponent("RoomMessages")) {
        self.directory = directory
    }

    private func file(_ room:String, account:UUID) -> URL {
        let key = SHA256.hash(data:Data(room.utf8)).map { String(format:"%02x",$0) }.joined()
        return directory.appendingPathComponent(account.uuidString).appendingPathComponent(key)
    }

    func save(_ room:ChatRoom, account:UUID, requiresDirectory:Bool = false) {
        guard room.pendingHistory == nil || room.encrypted else { return }
        queue.async { [self] in
            let url = file(room.id,account:account)
            guard var history = room.cachedHistory() else { try? FileManager.default.removeItem(at:url); return }
            if requiresDirectory { history.requiresDirectory = true }
            do {
                try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true,
                                                        attributes:[.posixPermissions:0o700])
                #if os(iOS)
                let options: Data.WritingOptions = [.atomic,.completeFileProtection]
                #else
                let options: Data.WritingOptions = .atomic
                #endif
                try JSONEncoder().encode(history).write(to:url,options:options)
            } catch { try? FileManager.default.removeItem(at:url) }
        }
    }

    func read(account:UUID, joined:Set<String>) async -> [String:CachedHistory] {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                var values = [String:CachedHistory]()
                let folder = directory.appendingPathComponent(account.uuidString)
                for url in (try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil)) ?? [] {
                    guard let data = try? Data(contentsOf:url),
                          let history = try? JSONDecoder().decode(CachedHistory.self,from:data),
                          joined.contains(history.roomID), file(history.roomID,account:account).lastPathComponent == url.lastPathComponent else {
                        try? FileManager.default.removeItem(at:url)
                        continue
                    }
                    values[history.roomID] = history
                }
                continuation.resume(returning:values)
            }
        }
    }

    func remove(_ room:String, account:UUID) {
        queue.async { [self] in try? FileManager.default.removeItem(at:file(room,account:account)) }
    }

    func removeAccount(_ account:UUID) {
        queue.async { [directory] in try? FileManager.default.removeItem(at:directory.appendingPathComponent(account.uuidString)) }
    }

    func clear() async throws {
        try await withCheckedThrowingContinuation { (continuation:CheckedContinuation<Void,Error>) in
            queue.async { [directory] in
                do {
                    if FileManager.default.fileExists(atPath:directory.path) { try FileManager.default.removeItem(at:directory) }
                    continuation.resume()
                } catch { continuation.resume(throwing:error) }
            }
        }
    }
}
