import CryptoKit
import Foundation
import Security

package struct SecureReceipt: Equatable, Sendable {
    package let id: String
    package let date: Date
    package let label: String
    package let target: String
    package static let key = "org.agentteams.secure_input_receipt"

    package init?(_ event: MatrixEvent, user: String, manager: String, requests: [String:String] = [:]) {
        let content = event.content
        guard event.sender == user, event.type == "m.room.message", event.state_key == nil,
              content["msgtype"] == .string("m.text"),
              content["m.mentions"]?.object?["user_ids"] == .array([.string(manager)]),
              var text = content["body"]?.string,
              let timestamp = event.origin_server_ts else { return nil }
        if let relation = content["m.relates_to"] {
            guard relation.object?["rel_type"] == .string("m.reference"),
                  let ref = relation.object?["event_id"]?.string, let value = requests[ref] else { return nil }
            id = value
            if text.hasPrefix("@"), let space = text.firstIndex(of:" ") { text = String(text[text.index(after:space)...]) }
        } else if let tagged = content[Self.key] {
            guard let value = tagged.string else { return nil }
            id = value
        } else {
            // Older clients only stamped the Matrix transaction ID.
            guard let tx = event.unsigned?.transaction_id?.string,
                  tx.hasPrefix("secure-input-"), tx.hasSuffix("-receipt") else { return nil }
            id = String(tx.dropFirst("secure-input-".count).dropLast("-receipt".count))
        }
        guard text.hasPrefix("安全输入 · "), SquadCatalog.matches(id,"[a-f0-9]{32}") else { return nil }
        if text.hasSuffix(" · 已保存，请验证连接。") { label = "你已提交" }
        else if text.hasSuffix(" · 已取消。") { label = "你已取消" }
        else if text.hasSuffix("。凭证未保存。") { label = "未保存" }
        else { return nil }
        let parts = text.components(separatedBy:" · ")
        guard (3...4).contains(parts.count),
              parts.dropFirst().dropLast().allSatisfy({ SquadCatalog.matches($0,"[A-Za-z0-9_.-]{1,128}") }) else { return nil }
        target = parts.dropFirst().dropLast().joined(separator:" · ")
        date = Date(timeIntervalSince1970:timestamp / 1000)
    }
}

package struct SecureInputMarker: Equatable, Sendable {
    package let id: String
    package let message: String
    package let requestDetails: String?
    package var receipt: SecureReceipt?

    package init?(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        let lines = trimmed.split(omittingEmptySubsequences:false,whereSeparator:\.isNewline)
        let pattern = "\\[secure_input:[a-f0-9]{32}\\]"
        let matches = lines.indices.filter { SquadCatalog.matches(String(lines[$0]),pattern) }
        guard matches.count == 1, let index = matches.first else { return nil }
        let marker = lines[index]
        if index > 0 {
            guard lines[index-1].allSatisfy(\.isWhitespace),
                  index+1 == lines.count || lines[index+1].allSatisfy(\.isWhitespace),
                  !trimmed.hasPrefix(">"), !lines[..<index].contains(where:{
                      let line = $0.drop(while:\.isWhitespace)
                      return line.hasPrefix("```") || line.hasPrefix("~~~")
                  }) else { return nil }
        }
        var prose = lines
        prose.removeSubrange(index == 0 ? 0...0 : (index-1)...index)
        id = String(marker.dropFirst("[secure_input:".count).dropLast())
        let decoration = CharacterSet(charactersIn:"#* \t")
        if let heading = prose.firstIndex(where:{ $0.trimmingCharacters(in:decoration) == "安全输入请求" }) {
            message = prose[..<heading].joined(separator:"\n").trimmingCharacters(in:.whitespacesAndNewlines)
            let details = prose[prose.index(after:heading)...].joined(separator:"\n").trimmingCharacters(in:.whitespacesAndNewlines)
            requestDetails = details.isEmpty ? nil : details
        } else {
            message = prose.joined(separator:"\n").trimmingCharacters(in:.whitespacesAndNewlines)
            requestDetails = nil
        }
    }

    package init?(_ item: ChatMessage, manager: String, user: String) {
        guard item.sender == manager, item.sender != user, !item.streaming, !item.stopped,
              item.execution == nil, item.attachment == nil, item.content["msgtype"] == .string("m.text"),
              item.content["m.relates_to"]?.object?["rel_type"] != .string("m.thread"),
              item.content["org.agentteams.answer_preview"] != .bool(true),
              item.content["org.agentteams.approval"] == nil, item.content["org.agentteams.progress_only"] != .bool(true),
              item.blocks.allSatisfy({ $0["type"] == .string("text") && $0["isStreaming"] != .bool(true) }),
              let text = item.content["body"]?.string,
              item.content["formatted_body"]?.string?.trimmingCharacters(in:.whitespacesAndNewlines).hasPrefix("<mx-reply>") != true
        else { return nil }
        if let run = item.content["org.agentteams.run"] {
            guard let metadata = run.object else { return nil }
            if let raw = metadata["blocks"] {
                guard case .array(let blocks) = raw,
                      blocks.allSatisfy({ $0.object?["type"] == .string("text") && $0.object?["isStreaming"] != .bool(true) })
                else { return nil }
            } else {
                // A persisted answer after a supplement can carry only run metadata.
                guard metadata["version"] == .string("1"), metadata["run_id"]?.string?.isEmpty == false else { return nil }
            }
        }
        self.init(text)
    }
}

package struct SecureInputTicket: Decodable, Sendable {
    package enum Status: String, Decodable, Sendable {
        case pending, processing, saved, cancelled, conflict, failed
        case verificationRequired = "verification_required"
        case regionUnavailable = "region_unavailable"
        package var label: String {
            switch self {
            case .pending: "等待输入"
            case .processing: "正在保存…"
            case .saved: "已保存，待验证"
            case .cancelled: "已取消"
            case .conflict: "存在同名连接，原连接保留"
            case .failed: "保存失败，请检查配置"
            case .verificationRequired: "请本人完成 Google 验证，再请 Manager 重新发起授权。"
            case .regionUnavailable: "Google 提示当前地区无法使用 Antigravity。"
            }
        }
    }
    struct Display: Decodable, Sendable {
        let title, description, label, placeholder, submitLabel: String?
    }
    package let id, recipient, provider, name, target, endpoint, expiresAt: String
    package let model, credentialType, field: String?
    package let status: Status
    private let verificationURL: String?
    package var isAntigravity: Bool {
        provider == "antigravity-manager" || provider == "antigravity-worker"
    }

    enum GoogleStep: String {
        case login = "/o/oauth2/"
        case verify = "/v3/signin/"
    }

    static func googleURL(_ raw: String, step: GoogleStep) -> URL? {
        guard raw.utf8.count <= 8192, raw.hasPrefix("https://accounts.google.com" + step.rawValue),
              !raw.contains("\\"), !raw.contains(where: { $0.isWhitespace || $0.isNewline }),
              !raw.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              let parts = URLComponents(string:raw), parts.scheme == "https", parts.host == "accounts.google.com",
              parts.user == nil, parts.password == nil, parts.port == nil,
              parts.percentEncodedPath.hasPrefix(step.rawValue), !parts.percentEncodedPath.contains("%"),
              !parts.path.split(separator:"/").contains(where: { $0 == "." || $0 == ".." })
        else { return nil }
        return parts.url
    }

    package var verificationLink: URL? {
        guard isAntigravity, status == .verificationRequired, let verificationURL,
              expiration.map({ $0 > Date() }) == true else { return nil }
        return Self.googleURL(verificationURL,step:.verify)
    }

    let publicKey: String?
    let display: Display?

    package var title: String { copy(display?.title, limit:64) ?? "安全输入" }
    package var description: String {
        if let purpose = copy(display?.description, limit:160) { return purpose }
        if isMCPUpdate { return "用于更新此 MCP 连接的后端认证。" }
        return provider == "github" ? "用于授权 GitHub 连接。" : "用于配置模型连接。"
    }
    package var isMCPUpdate: Bool { provider == "mcp" }
    package var deviceProvider: DeviceLoginProvider? {
        switch provider {
        case "chatgpt-manager", "chatgpt-worker": .chatGPT
        case "qoder-subscription-worker": .qoder
        default: nil
        }
    }
    package var isDeviceLogin: Bool { deviceProvider != nil }
    package var isBrowserLogin: Bool { ["qwenpaw-chatgpt-worker","deepseek-harness-chatgpt-worker"].contains(provider) }
    package var usesExternalLogin: Bool { isDeviceLogin || isBrowserLogin }
    package var isBinding: Bool { ["agent-env","mcp-header","model-key"].contains(provider) }
    package var showsDestination: Bool { isMCPUpdate || isBinding }
    package var isPassword: Bool { (isMCPUpdate && credentialType == "basic") || provider == "agent-env" || provider == "mcp-header" }
    package var statusLabel: String {
        if deviceProvider == .chatGPT && status == .saved { return "已完成授权" }
        return showsDestination && status == .conflict ? "目标已变化，请重新发起" : status.label
    }
    package func valid(_ credential: String) -> Bool { !usesExternalLogin && SecureInputEnvelope.valid(credential,password:isPassword) }
    package var label: String { copy(display?.label, limit:32) ?? "凭证" }
    package var placeholder: String { copy(display?.placeholder, limit:80) ?? "输入凭证" }
    package var submitLabel: String { copy(display?.submitLabel, limit:16) ?? "保存" }
    package var expiration: Date? {
        let clock = ISO8601DateFormatter()
        clock.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        if let date = clock.date(from:expiresAt) { return date }
        clock.formatOptions = [.withInternetDateTime]
        return clock.date(from:expiresAt)
    }
    package var canEnter: Bool {
        !usesExternalLogin && status == .pending && expiration.map { $0 > Date() } == true &&
            publicKey.flatMap { try? SecureInputEnvelope.rsaKey($0) } != nil
    }

    private func copy(_ raw: String?,limit: Int) -> String? {
        guard let value = raw?.trimmingCharacters(in:.whitespacesAndNewlines), !value.isEmpty,
              !value.unicodeScalars.contains(where:{ CharacterSet.controlCharacters.contains($0) }),
              value.unicodeScalars.count <= limit else { return nil }
        return value
    }
    func check(id: String,recipient: String) throws {
        let endpoints = ["openai":"https://api.openai.com/v1",
                         "bailian":"https://dashscope.aliyuncs.com/compatible-mode/v1",
                         "github":"https://api.githubcopilot.com/mcp/"]
        let destination: Bool
        if !isAntigravity && (status == .verificationRequired || status == .regionUnavailable) {
            throw APIError.invalidResponse
        }
        if isAntigravity {
            destination = field == nil && target == name && endpoint == "native://\(provider)/\(name)"
        } else if usesExternalLogin {
            destination = target == name && endpoint == "native://" + provider + "/" + name &&
                field == nil && credentialType == nil && (model ?? "").isEmpty
        } else if isBinding {
            guard let field, target == name + " · " + field else { throw APIError.invalidResponse }
            let url = URLComponents(string:endpoint)
            let http = ["http","https"].contains(url?.scheme?.lowercased() ?? "") && url?.host?.isEmpty == false &&
                url?.user == nil && url?.password == nil && url?.query == nil && url?.fragment == nil
            switch provider {
            case "agent-env":
                destination = SquadCatalog.matches(field,"[A-Za-z_][A-Za-z0-9_]{0,127}") && endpoint == "agent-env://" + name + "/" + field
            case "mcp-header":
                destination = http && SquadCatalog.matches(field,"[A-Za-z0-9_.-]{1,128}")
            default:
                let prefix = "model://" + name + "/"
                destination = field == "apiKey" && (http || (endpoint.hasPrefix(prefix) &&
                    SquadCatalog.matches(String(endpoint.dropFirst(prefix.count)),"[A-Za-z0-9_.-]{1,128}")))
            }
        } else if isMCPUpdate {
            let url = URLComponents(string:endpoint)
            destination = ["http","https"].contains(url?.scheme?.lowercased() ?? "") && url?.host?.isEmpty == false &&
                url?.user == nil && url?.password == nil && (url?.query ?? "").isEmpty && url?.fragment == nil &&
                ["bearer","api-key","basic"].contains(credentialType ?? "")
        } else {
            destination = endpoints[provider] == endpoint
        }
        guard self.id == id, self.recipient == recipient, destination,
              expiration != nil, SquadCatalog.matches(name,"[A-Za-z0-9][A-Za-z0-9_.-]{0,127}"),
              !target.isEmpty, target.unicodeScalars.count <= 256,
              !target.unicodeScalars.contains(where:{ CharacterSet.controlCharacters.contains($0) }),
              (usesExternalLogin || isAntigravity || showsDestination || provider == "github") ? (model ?? "").isEmpty : model.map(SquadCatalog.modelName) == true
        else { throw APIError.invalidResponse }
    }

    package func seal(_ credential: String) throws -> SecureInputEnvelope {
        guard !usesExternalLogin, status == .pending, expiration.map({ $0 > Date() }) == true, let publicKey
        else { throw APIError.http(410,"安全输入已失效") }
        return try SecureInputEnvelope.seal(credential,id:id,publicKey:publicKey,password:isPassword)
    }
    package var receipt: String? {
        switch status {
        case .saved: "安全输入 · \(isBinding ? target : name) · 已保存，请验证连接。"
        case .cancelled: "安全输入 · \(isBinding ? target : name) · 已取消。"
        case .conflict: "安全输入 · \(isBinding ? target : name) · \(statusLabel)。凭证未保存。"
        default: nil
        }
    }
}

package struct SecureInputEnvelope: Sendable {
    let iv, ciphertext, wrappedKey: String

    package static func valid(_ credential: String,password: Bool = false) -> Bool {
        guard (1...4096).contains(credential.utf8.count) else { return false }
        if password { return !credential.unicodeScalars.contains { $0.properties.generalCategory == .control } }
        return credential.utf8.allSatisfy { (33...126).contains($0) }
    }
    static func seal(_ credential: String,id: String,publicKey: String,password: Bool = false) throws -> SecureInputEnvelope {
        guard valid(credential,password:password), SquadCatalog.matches(id,"[a-f0-9]{32}") else {
            throw APIError.http(400,"凭证须为 1–4096 字节的非空格可打印 ASCII")
        }
        let rsa = try rsaKey(publicKey)
        let key = SymmetricKey(size:.bits256)
        let nonce = AES.GCM.Nonce()
        let sealed = try AES.GCM.seal(Data(credential.utf8),using:key,nonce:nonce,authenticating:Data(id.utf8))
        guard let wrapped = key.withUnsafeBytes({
            SecKeyCreateEncryptedData(rsa,.rsaEncryptionOAEPSHA256,Data($0) as CFData,nil)
        }) else { throw APIError.invalidResponse }
        return .init(iv:Data(nonce).base64EncodedString(),ciphertext:(sealed.ciphertext + sealed.tag).base64EncodedString(),
                     wrappedKey:(wrapped as Data).base64EncodedString())
    }

    // Security imports PKCS#1 RSA keys. Unwrap only the DER rsaEncryption SPKI.
    static func rsaKey(_ publicKey: String) throws -> SecKey {
        guard publicKey.utf8.count <= 1024, let data = Data(base64Encoded:publicKey),
              data.base64EncodedString() == publicKey else { throw APIError.invalidResponse }
        var encoded = DER(bytes:Array(data))
        var outer = DER(bytes:try encoded.read(0x30))
        guard encoded.done,
              try outer.read(0x30) == [0x06,0x09,0x2a,0x86,0x48,0x86,0xf7,0x0d,0x01,0x01,0x01,0x05,0x00]
        else { throw APIError.invalidResponse }
        let bits = try outer.read(0x03)
        guard outer.done, bits.first == 0,
              let key = SecKeyCreateWithData(Data(bits.dropFirst()) as CFData,
                  [kSecAttrKeyType:kSecAttrKeyTypeRSA,kSecAttrKeyClass:kSecAttrKeyClassPublic] as CFDictionary,nil),
              (SecKeyCopyAttributes(key) as? [CFString:Any])?[kSecAttrKeySizeInBits] as? Int == 2048,
              SecKeyIsAlgorithmSupported(key,.encrypt,.rsaEncryptionOAEPSHA256) else { throw APIError.invalidResponse }
        return key
    }

    private struct DER {
        let bytes: [UInt8]
        var offset = 0
        var done: Bool { offset == bytes.count }

        mutating func read(_ tag: UInt8) throws -> [UInt8] {
            guard offset + 2 <= bytes.count, bytes[offset] == tag else { throw APIError.invalidResponse }
            var length = Int(bytes[offset + 1])
            offset += 2
            if length >= 128 {
                let octets = length - 128
                guard (1...2).contains(octets), offset + octets <= bytes.count, bytes[offset] != 0
                else { throw APIError.invalidResponse }
                length = 0
                for _ in 0..<octets { length = length * 256 + Int(bytes[offset]); offset += 1 }
                guard length >= 128 else { throw APIError.invalidResponse }
            }
            guard offset + length <= bytes.count else { throw APIError.invalidResponse }
            defer { offset += length }
            return Array(bytes[offset..<offset+length])
        }
    }
}

package extension ServerAddress {
    var acceptsSecureInput: Bool {
        if base.scheme?.lowercased() == "https" { return true }
        let host = base.host?.lowercased().trimmingCharacters(in:CharacterSet(charactersIn:"[]"))
        return ["localhost","127.0.0.1","::1"].contains(host ?? "")
    }
}
