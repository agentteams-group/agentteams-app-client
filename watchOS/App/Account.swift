import Foundation
import Security
import SwiftUI
import UserNotifications
import WatchKit

enum Vault {
    static var key: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "AgentTeamsWatch",
            kSecAttrAccount as String: "session",
        ]
    }
    static func read() -> AccountSession? {
        var query = key
        query[kSecReturnData as String] = true
        var data: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &data) == errSecSuccess, let raw = data as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(AccountSession.self, from: raw)
    }
    static func save(_ session: AccountSession) throws {
        var item = key
        item[kSecValueData as String] = try JSONEncoder().encode(session)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw WatchError.credentials }
    }
    static func clear() throws {
        let status = SecItemDelete(key as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw WatchError.credentials }
    }
}

@MainActor final class WatchStore: ObservableObject {
    let api = APIClient()
    @Published var session: AccountSession?
    @Published var board = Board()
    @Published var busy = false
    @Published var notice: String?
    @Published var path: [Screen] = []
    @Published var chosen: Destination?
    @Published var failure: String?
    private var submitted = Set<String>()
    private(set) var demo = false
    var assistant: Destination? { chosen ?? board.destinations.first }

    init() {
        #if DEBUG
            if let index = CommandLine.arguments.firstIndex(of: "-demo") {
                demo = true
                board = .sample
                switch CommandLine.arguments.dropFirst(index + 1).first {
                case "review":
                    board.cards[0] = Board.sampleReview
                    path = [.detail(board.cards[0].id)]
                case "settings": path = [.settings]
                case "pending": path = [.pending]
                case "approval": path = [.detail(board.pending[0].id)]
                case "question": path = [.detail(board.pending[1].id)]
                case "talk": path = [.talk]
                case "control": path = [.detail(board.active[0].id)]
                case "recent": path = [.recent]
                default: break
                }
                return
            }
        #endif
        session = Vault.read()
    }

    @Published var trustPrompt: LocalTrustPrompt?

    func login(_ address: String, _ user: String, _ password: String) async {
        guard !busy, session == nil else { return }
        busy = true
        defer { busy = false }
        do {
            let host = try ServerAddress(address)
            if let prompt = try await LocalServerTrust.check(host.base, expectedFingerprint: nil) {
                trustPrompt = prompt
                return
            }
            let account = try await api.login(matrix: host, controller: host, username: user, password: password)
            do { try Vault.save(account) } catch {
                try? await api.logout(account)
                throw error
            }
            session = account
        } catch { notice = error.localizedDescription }
    }

    func logout() async {
        guard !busy, let old = session else { return }
        do { try Vault.clear() } catch {
            notice = error.localizedDescription
            return
        }
        busy = true
        defer { busy = false }
        session = nil
        path = []
        chosen = nil
        board = Board()
        submitted = []
        failure = nil
        #if WATCH_PUSH
            UserDefaults.standard.removeObject(forKey: "notifications." + old.id.uuidString)
            WKApplication.shared().unregisterForRemoteNotifications()
        #endif
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        do { try await api.logout(old) } catch { notice = "已清除本机登录，服务端注销未确认。" }
    }

    private func update(_ fresh: Board) {
        board = fresh
        if let chosen, !fresh.destinations.contains(chosen) { self.chosen = nil }
        board.cards.removeAll { submitted.contains($0.id) }
        failure = nil
    }

    func refresh() async {
        guard !busy, let session else { return }
        busy = true
        defer { busy = false }
        do { update(try await WatchService(api: api, session: session).load()) } catch {
            if (error as? APIError)?.isUnauthorized == true {
                board = Board()
                chosen = nil
                path = []
            }
            if !Task.isCancelled { failure = error.localizedDescription }
        }
    }

    func submit(_ intent: Intent, transaction: String) async {
        guard !busy else { return }
        if demo {
            notice = "预览模式，未向服务器发送。"
            return
        }
        guard let session else { return }
        busy = true
        defer { busy = false }
        let service = WatchService(api: api, session: session)
        do {
            let fresh = try await service.load()
            update(fresh)
            try await service.perform(intent, on: board, transaction: transaction)
            switch intent {
            case .decide(let c, _), .answer(let c, _, _), .control(let c, nil):
                submitted.insert(c.id)
                board.cards.removeAll { $0.id == c.id }
            default: break
            }
            path = []
            notice = "已提交"
        } catch { notice = error.localizedDescription }
    }
}
