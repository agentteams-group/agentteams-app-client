import Foundation
import Testing
@testable import ATCore

struct LocalServerTrustTests {
    @Test func nonPrivateIPRequiresAPin() {
        for host in ["192.0.2.5", "2001:db8::1"] {
            #expect(LocalServerTrust.localHost(host) == nil)
            #expect(LocalServerTrust.localHost(host, pinned: true) == host)
        }
        #expect(LocalServerTrust.localHost("example.org", pinned: true) == nil)
        #expect(LocalServerTrust.localHost("192.168.0.1") == "192.168.0.1")
    }

    @Test func unpinnedLoginKeepsSystemTrustOutsideLocalHTTPS() async throws {
        for address in ["http://192.168.0.1", "https://192.169.1.2", "https://example.org", "https://[2001:db8::1]"] {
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
