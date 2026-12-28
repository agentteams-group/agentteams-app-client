import Foundation

package enum DeviceLoginProvider: String, Sendable {
    case chatGPT = "ChatGPT"
    case qoder = "Qoder"
}

package enum DeviceLoginAction: String, Sendable { case start, status, logout }

package enum DeviceLoginState: Equatable, Sendable {
    case challenge(String), authorization(URL), waiting, connected, signedOut
    package static let page = URL(string:"https://auth.openai.com/codex/device")!
}

package struct DeviceLoginResponse: Decodable, Sendable {
    let authenticated: Bool
    let url, deviceCode, reason: String?

    // Mirror the Controller's Qoder device grant. The URL is only valid for this provider.
    private func qoderLink(_ raw: String) throws -> URL {
        let keys: Set<String> = ["challenge","challenge_method","nonce","machine_id","client_id"]
        guard raw.utf8.count <= 4096, raw.hasPrefix("https://qoder.com/device/selectAccounts?"),
              let parts = URLComponents(string:raw), parts.fragment == nil,
              let items = parts.queryItems, items.count == keys.count,
              Set(items.map { $0.name }) == keys,
              items.allSatisfy({ !($0.value ?? "").isEmpty }),
              items.first(where: { $0.name == "challenge_method" })?.value == "S256",
              let link = parts.url, link.absoluteString == raw
        else { throw APIError.invalidResponse }
        return link
    }

    package func validated(for action: DeviceLoginAction, provider: DeviceLoginProvider = .chatGPT) throws -> DeviceLoginState {
        if action == .start {
            if provider == .qoder {
                guard !authenticated, deviceCode == nil, let url else { throw APIError.invalidResponse }
                return .authorization(try qoderLink(url))
            }
            guard !authenticated, url == DeviceLoginState.page.absoluteString, let deviceCode,
                  SquadCatalog.matches(deviceCode,"[A-Z0-9]{4}-[A-Z0-9]{4,5}")
            else { throw APIError.invalidResponse }
            return .challenge(deviceCode)
        }
        guard deviceCode == nil, url == nil, action != .logout || !authenticated else { throw APIError.invalidResponse }
        if action == .status && reason == "pending" && !authenticated { return .waiting }
        return authenticated ? .connected : .signedOut
    }
}
