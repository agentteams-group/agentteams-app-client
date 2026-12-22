import Foundation
import Testing
@testable import ATCore

struct LocalServerTrustTests {
    @Test func enterpriseIPLoginCanVerifyManuallyOnIPhone() {
        for host in ["192.0.2.5", "2001:db8::1"] {
            #if os(iOS)
            #expect(LocalServerTrust.loginHost(host, scanned: false) == host)
            #else
            #expect(LocalServerTrust.loginHost(host, scanned: false) == nil)
            #endif
            #expect(LocalServerTrust.loginHost(host, scanned: true) == host)
        }
        #expect(LocalServerTrust.loginHost("example.org", scanned: true) == nil)
        #expect(LocalServerTrust.loginHost("192.168.0.1", scanned: false) == "192.168.0.1")
    }

    @Test func unpinnedLoginKeepsSystemTrustOutsideLocalHTTPS() async throws {
        for address in ["http://192.168.0.1", "https://example.org"] {
            let url = try #require(URL(string: address))
            let prompt = try await LocalServerTrust.check(url, expectedFingerprint: nil)
            #expect(prompt == nil)
        }
    }

    @Test func pinnedQRRequiresHTTPSAndLiteralIP() async throws {
        for address in ["http://192.168.0.1", "https://example.org"] {
            let url = try #require(URL(string: address))
            await #expect(throws: LocalServerTrust.Failure.mismatch) {
                _ = try await LocalServerTrust.check(url, expectedFingerprint: String(repeating: "A", count: 64))
            }
        }
    }
}
