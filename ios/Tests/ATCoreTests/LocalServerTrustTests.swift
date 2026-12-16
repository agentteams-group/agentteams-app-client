import XCTest
@testable import ATCore

final class LocalServerTrustTests: XCTestCase {
    func testOnlyLocalHTTPSAddressesCanUseAnAppRoot() async throws {
        for address in ["http://192.168.0.1", "https://192.169.1.2", "https://example.org", "https://[2001:db8::1]"] {
            let url = try XCTUnwrap(URL(string: address))
            let prompt = try await LocalServerTrust.check(url, expectedFingerprint: nil)
            XCTAssertNil(prompt)
            do {
                _ = try await LocalServerTrust.check(url, expectedFingerprint: String(repeating: "A", count: 64))
                XCTFail("A pinned QR must not fall back to unpinned login")
            } catch {}
        }
    }
}
