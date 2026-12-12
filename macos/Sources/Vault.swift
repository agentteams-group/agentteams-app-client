import Foundation
import Security
import ATCore

struct SessionVault {
    #if SNAPSHOT
    private static let service = "org.agentteams.mac.test." + UUID().uuidString
    #else
    private static let service = "org.agentteams.mac.session"
    #endif
    private let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: SessionVault.service,
        kSecAttrAccount as String: "current",
    ]

    func load() throws -> LoginSession? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw VaultError(status) }
        if let saved = try? JSONDecoder().decode(LoginSession.self,from:data) { return saved }
        return LoginSession(account:try JSONDecoder().decode(AccountSession.self,from:data),cookie:nil)
    }

    func save(_ session: LoginSession) throws {
        let data = try JSONEncoder().encode(session)
        let values: [String: Any] = [kSecValueData as String: data,
                                    kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            values.forEach { item[$0] = $1 }
            let added = SecItemAdd(item as CFDictionary, nil)
            guard added == errSecSuccess else { throw VaultError(added) }
        } else if status != errSecSuccess { throw VaultError(status) }
    }

    func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw VaultError(status) }
    }
}

private struct VaultError: LocalizedError {
    let status: OSStatus
    init(_ status: OSStatus) { self.status = status }
    var errorDescription: String? { "无法访问系统钥匙串（\(status)），请解锁设备后重试。" }
}
