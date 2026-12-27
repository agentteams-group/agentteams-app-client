import Foundation

package enum DeviceLoginAction: String, Sendable { case start, status, logout }

package enum DeviceLoginState: Equatable, Sendable {
    case challenge(String), waiting, connected, signedOut
    package static let page = URL(string:"https://auth.openai.com/codex/device")!
}

package struct DeviceLoginResponse: Decodable, Sendable {
    let authenticated: Bool
    let url, deviceCode, reason: String?

    package func validated(for action: DeviceLoginAction) throws -> DeviceLoginState {
        if action == .start {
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
