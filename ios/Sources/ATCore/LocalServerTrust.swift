import CryptoKit
import Foundation
import Network
import Security

package struct LocalTrustPrompt: Equatable, Sendable {
    package let address: String
    package let fingerprint: String
    package let changed: Bool
    fileprivate let previous: String?
}

package enum LocalServerTrust {
    enum Failure: LocalizedError {
        case invalid, mismatch, changed
        var errorDescription: String? {
            switch self {
            case .invalid: return "无法验证局域网证书，请检查证书有效期和绑定的 IP 地址。"
            case .mismatch: return "根证书与二维码不一致，请在部署主机的 Dashboard 中核对后重新扫码。"
            case .changed: return "保存的证书已变化，请重新登录并核对指纹。"
            }
        }
    }

    private static let key = "AgentTeams.localRootPins.v1"
    private static let lock = NSLock()
    private static var pins: [String:String] {
        UserDefaults.standard.dictionary(forKey:key) as? [String:String] ?? [:]
    }

    // iPhone and Apple Watch login can confirm the local CA fingerprint manually, including on
    // enterprise LANs using public IP ranges. DNS names always use system trust.
    static func loginHost(_ raw: String, scanned: Bool) -> String? {
        #if os(iOS) || os(watchOS)
        return localHost(raw, allowNonPrivate: true)
        #else
        return localHost(raw, allowNonPrivate: scanned)
        #endif
    }

    static func localHost(_ raw: String, allowNonPrivate: Bool = false) -> String? {
        let host = raw.trimmingCharacters(in:CharacterSet(charactersIn:"[]"))
        if let ip = IPv4Address(host) {
            let b = ip.rawValue
            if allowNonPrivate || ip.isLoopback || ip.isLinkLocal || b[0] == 10 || (b[0] == 172 && (16...31).contains(b[1])) ||
                (b[0] == 192 && b[1] == 168) { return ip.debugDescription }
        } else if let ip = IPv6Address(host), allowNonPrivate || ip.isLoopback || ip.isLinkLocal || ip.rawValue[0] & 0xfe == 0xfc {
            return ip.debugDescription
        }
        return nil
    }

    private static func origin(_ host: String, _ port: Int) -> String {
        let name = host.contains(":") ? "[\(host)]" : host
        return "https://" + name + (port == 443 ? "" : ":\(port)")
    }

    // Only an explicit login can enroll an origin. Never include credentials in discovery.
    package static func check(_ url: URL, expectedFingerprint: String?) async throws -> LocalTrustPrompt? {
        guard url.scheme?.lowercased() == "https", let host = loginHost(url.host ?? "", scanned: expectedFingerprint != nil) else {
            if expectedFingerprint != nil { throw Failure.mismatch }
            return nil
        }
        let address = origin(host,url.port ?? 443)
        let probe = Probe(host:host)
        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil
        config.httpShouldSetCookies = false
        let session = URLSession(configuration:config,delegate:probe,delegateQueue:nil)
        defer { session.invalidateAndCancel() }
        guard let target = URL(string:address) else { throw Failure.invalid }
        var request = URLRequest(url:target,timeoutInterval:12)
        request.httpMethod = "HEAD"
        do { _ = try await session.data(for:request) }
        catch { if probe.result == nil { throw error } }
        try Task.checkCancellation()
        guard let result = probe.result else { throw Failure.invalid }
        let fingerprint = try result.get()
        if let expectedFingerprint, fingerprint != expectedFingerprint { throw Failure.mismatch }
        return try lock.withLock {
            var known = pins
            let previous = known[address]
            guard let fingerprint else {
                if previous != nil { throw Failure.changed }
                return nil
            }
            if previous == fingerprint { return nil }
            if previous == nil && known.values.contains(fingerprint) {
                known[address] = fingerprint
                UserDefaults.standard.set(known,forKey:key)
                return nil
            }
            return LocalTrustPrompt(address:address,fingerprint:fingerprint,changed:previous != nil,previous:previous)
        }
    }

    package static func accept(_ prompt: LocalTrustPrompt) throws {
        try lock.withLock {
            var known = pins
            guard known[prompt.address] == prompt.previous else { throw Failure.changed }
            known[prompt.address] = prompt.fingerprint
            UserDefaults.standard.set(known,forKey:key)
        }
    }

    // The gateway sends exactly the IP certificate and its local root. Keep SSL policy
    // (including IP SAN, EKU and validity) even when the root is not in the OS store.
    static func validate(_ trust: SecTrust, host: String) throws -> String {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], chain.count == 2,
              let root = chain.last, SecCertificateCopySubjectSummary(root) as String? == "AgentTeams Local Root CA",
              SecCertificateCopyNormalizedIssuerSequence(root) == SecCertificateCopyNormalizedSubjectSequence(root),
              SecTrustSetPolicies(trust,SecPolicyCreateSSL(true,host as CFString)) == errSecSuccess,
              SecTrustSetAnchorCertificates(trust,[root] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust,true) == errSecSuccess,
              SecTrustEvaluateWithError(trust,nil) else { throw Failure.invalid }
        if #available(iOS 18, macOS 15, *) {
            guard let start = SecCertificateCopyNotValidBeforeDate(root) as Date?,
                  let end = SecCertificateCopyNotValidAfterDate(root) as Date?,
                  start <= Date(), Date() < end else { throw Failure.invalid }
        }
        return SHA256.hash(data:SecCertificateCopyData(root) as Data).map { String(format:"%02X",$0) }.joined()
    }

    package static func handle(_ challenge: URLAuthenticationChallenge,
                               completion: (URLSession.AuthChallengeDisposition,URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let host = localHost(space.host, allowNonPrivate: true), let pin = pins[origin(host,space.port)] else {
            return completion(.performDefaultHandling,nil)
        }
        guard let trust = space.serverTrust, (try? validate(trust,host:host)) == pin else {
            return completion(.cancelAuthenticationChallenge,nil)
        }
        completion(.useCredential,URLCredential(trust:trust))
    }

    private final class Probe: NSObject, URLSessionDelegate, @unchecked Sendable {
        let host: String
        var result: Result<String?,Error>?
        init(host: String) { self.host = host }
        func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition,URLCredential?) -> Void) {
            defer { completionHandler(.cancelAuthenticationChallenge,nil) }
            guard let trust = challenge.protectionSpace.serverTrust else { return }
            result = Result {
                let systemTrusted = SecTrustEvaluateWithError(trust,nil)
                do { return try validate(trust,host:host) }
                catch { if systemTrusted { return nil }; throw error }
            }
        }
    }
}
