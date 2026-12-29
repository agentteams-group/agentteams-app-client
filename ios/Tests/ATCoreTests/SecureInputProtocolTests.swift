import Foundation
import Testing
import Security
import CryptoKit
@testable import ATCore

struct SecureInputProtocolTests {
    private let id = String(repeating:"a",count:32)

    @Test func extractsOneIsolatedCardAndPreservesSurroundingCopy() {
        let marker = "[secure_input:\(id)]"
        #expect(SecureInputMarker("小队就绪。\r\n\r\n\(marker)\r\n\r\n请确认。")?.message == "小队就绪。\n\n请确认。")
        #expect(SecureInputMarker("\(marker)\n\n\(marker)") == nil)
        #expect(SecureInputMarker("~~~\n\n\(marker)\n\n~~~") == nil)
        #expect(SecureInputMarker("[secure_input:\(id)]\n\n欢迎使用助手")?.message == "欢迎使用助手")
        #expect(SecureInputMarker("请完成 GitHub 授权。\n\n[secure_input:\(id)]")?.message == "请完成 GitHub 授权。")
        #expect(SecureInputMarker("> [secure_input:\(id)]") == nil)
        #expect(SecureInputMarker("[secure_input:\(id)] trailing") == nil)
        #expect(SecureInputMarker("说明\n[secure_input:\(id)]") == nil)
        #expect(SecureInputMarker("说明\n\n    [secure_input:\(id)]") == nil)
        #expect(SecureInputMarker("\u{60}\u{60}\u{60}\n\n[secure_input:\(id)]") == nil)
        #expect(SecureInputMarker("> 引用的内容\n\n[secure_input:\(id)]") == nil)
        let request = SecureInputMarker("部署已准备好。\n\n**安全输入请求**\n- 请求 ID：示例\n- 连接名：示例\n\n[secure_input:\(id)]")
        #expect(request?.message == "部署已准备好。")
        #expect(request?.requestDetails == "- 请求 ID：示例\n- 连接名：示例")
    }

    @Test func markerRequiresTheTrustedAuthorAndAPlainCompletedMessage() {
        let body = "[secure_input:\(id)]"
        let manager = "@manager:test"
        let user = "@alice:test"
        func item(_ sender: String, _ extra: [String:JSONValue] = [:], text: String? = nil) -> ChatMessage {
            let message = text ?? body
            return ChatMessage(id:"$input",sender:sender,timestamp:0,body:message,
                               content:["body":.string(message),"msgtype":.string("m.text")].merging(extra) { _, value in value })
        }
        #expect(SecureInputMarker(item(manager),manager:manager,user:user)?.id == id)
        #expect(SecureInputMarker(item("@manager:elsewhere"),manager:manager,user:user) == nil)
        #expect(SecureInputMarker(item(user),manager:user,user:user) == nil)
        #expect(SecureInputMarker(item(manager,["org.agentteams.progress_only":.bool(true)]),manager:manager,user:user) == nil)
        let run = JSONValue.object(["blocks":.array([.object(["type":.string("tool_call")])])])
        #expect(SecureInputMarker(item(manager,["org.agentteams.run":run]),manager:manager,user:user) == nil)
        let reply = ["m.in_reply_to":JSONValue.object(["event_id":.string("$request")])]
        let trailing = "请完成 GitHub 授权。\n\n\(body)"
        let replyItem = item(manager,["m.relates_to":.object(reply)],text:trailing)
        #expect(SecureInputMarker(replyItem,manager:manager,user:user)?.id == id)
        let final = item(manager,["m.relates_to":.object(reply),"org.agentteams.run":.object([
            "version":.string("1"),"run_id":.string("turn"),"supplement_event_id":.string("$request")
        ])],text:"收到。\n\n\n创建新连接。\n\n\n\(body)")
        #expect(SecureInputMarker(final,manager:manager,user:user)?.id == id)
        #expect(SecureInputMarker(item(manager,["org.agentteams.run":.object(["blocks":.null])]),manager:manager,user:user) == nil)
        let quoted = item(manager,["m.relates_to":.object(reply),"formatted_body":.string("<mx-reply>quote</mx-reply>")],text:trailing)
        #expect(SecureInputMarker(quoted,manager:manager,user:user) == nil)
        let thread = item(manager,["m.relates_to":.object(["rel_type":.string("m.thread"),"event_id":.string("$thread")])],text:trailing)
        #expect(SecureInputMarker(thread,manager:manager,user:user) == nil)
    }

    static func fixtureKeyPair() throws -> (SecKey,String) {
        let privateKey = try #require(SecKeyCreateRandomKey([
            kSecAttrKeyType:kSecAttrKeyTypeRSA,kSecAttrKeySizeInBits:2048
        ] as CFDictionary,nil))
        let publicKey = try #require(SecKeyCopyPublicKey(privateKey))
        let rsa = try #require(SecKeyCopyExternalRepresentation(publicKey,nil)) as Data
        func der(_ tag: UInt8,_ bytes: Data) -> Data {
            let count = bytes.count
            let length = count < 128 ? [UInt8(count)] : [0x82,UInt8(count>>8),UInt8(count&255)]
            return Data([tag]+length) + bytes
        }
        let algorithm = Data([0x30,0x0d,0x06,0x09,0x2a,0x86,0x48,0x86,0xf7,0x0d,0x01,0x01,0x01,0x05,0])
        let spki = der(0x30,algorithm + der(0x03,Data([0])+rsa)).base64EncodedString()
        return (privateKey,spki)
    }

    @Test func controllerCanOpenTheEnvelopeOnlyForTheOriginalRequest() throws {
        let (privateKey,spki) = try Self.fixtureKeyPair()
        let envelope = try SecureInputEnvelope.seal("fixture-only-42",id:id,publicKey:spki)
        let wrapped = try #require(Data(base64Encoded:envelope.wrappedKey))
        let aes = try #require(SecKeyCreateDecryptedData(privateKey,.rsaEncryptionOAEPSHA256,wrapped as CFData,nil)) as Data
        let iv = try #require(Data(base64Encoded:envelope.iv))
        let encrypted = try #require(Data(base64Encoded:envelope.ciphertext))
        let box = try AES.GCM.SealedBox(nonce:AES.GCM.Nonce(data:iv),ciphertext:encrypted.dropLast(16),tag:encrypted.suffix(16))
        #expect(try AES.GCM.open(box,using:SymmetricKey(data:aes),authenticating:Data(id.utf8)) == Data("fixture-only-42".utf8))
        #expect(throws: (any Error).self) { try AES.GCM.open(box,using:SymmetricKey(data:aes),authenticating:Data("wrong".utf8)) }
        #expect(throws: (any Error).self) { try SecureInputEnvelope.seal("with space",id:id,publicKey:spki) }
    }

    @Test func resolvedFields() throws {
        for (provider,field,url) in [("agent-env","ART_KEY","agent-env://demo/ART_KEY"),("model-key","apiKey","model://demo/qwen"),("mcp-header","X-Key","https://example.test/mcp")] {
            func check(_ target:String) throws {
                let data = ["id":id,"recipient":"@alice:test","provider":provider,"name":"demo","field":field,"target":target,
                            "endpoint":url,"expiresAt":"2030-01-01T00:00:00Z","status":"pending"]
                try JSONDecoder().decode(SecureInputTicket.self,from:JSONSerialization.data(withJSONObject:data)).check(id:id,recipient:"@alice:test")
            }
            try check("demo · " + field)
            #expect(throws: (any Error).self) { try check("other") }
        }
    }

    @Test func validatesRegisteredMCPDestinationAndPassword() throws {
        func ticket(_ endpoint: String, _ type: String) throws -> SecureInputTicket {
            let body = ["id":id,"recipient":"@alice:test","provider":"mcp","name":"docs","target":"docs",
                        "endpoint":endpoint,"expiresAt":"2030-01-01T00:00:00Z","status":"pending","credentialType":type]
            return try JSONDecoder().decode(SecureInputTicket.self,from:JSONSerialization.data(withJSONObject:body))
        }
        let registered = try ticket("https://docs.example.test/mcp","basic")
        try registered.check(id:id,recipient:"@alice:test")
        #expect(registered.valid(" 测试密码 "))
        #expect(!registered.valid("line\nbreak"))
        #expect(throws: (any Error).self) { try ticket("https://secret@docs.example.test/mcp","basic").check(id:id,recipient:"@alice:test") }
        #expect(throws: (any Error).self) { try ticket("https://docs.example.test/mcp","other").check(id:id,recipient:"@alice:test") }
    }
}

extension SecureInputProtocolTests {
    @Test func deviceLoginIsBoundToOneMemberAndRecipient() throws {
        func ticket(_ endpoint: String, status: String = "pending") throws -> SecureInputTicket {
            let body = ["id":id,"recipient":"@alice:test","provider":"chatgpt-worker","name":"dev","target":"dev",
                        "endpoint":endpoint,"expiresAt":"2030-01-01T00:00:00Z","status":status]
            return try JSONDecoder().decode(SecureInputTicket.self,from:JSONSerialization.data(withJSONObject:body))
        }
        let item = try ticket("native://chatgpt-worker/dev")
        try item.check(id:id,recipient:"@alice:test")
        #expect(item.isDeviceLogin)
        let saved = try ticket("native://chatgpt-worker/dev", status:"saved")
        try saved.check(id:id,recipient:"@alice:test")
        #expect(saved.statusLabel == "已完成授权")
        #expect(!saved.canEnter)
        #expect(!item.valid("ABCD-1234"))
        #expect(throws: (any Error).self) { try item.seal("ABCD-1234") }
        #expect(throws: (any Error).self) { try item.check(id:id,recipient:"@bob:test") }
        #expect(throws: (any Error).self) { try ticket("native://chatgpt-manager/dev").check(id:id,recipient:"@alice:test") }
    }

    @Test func browserLoginOnlyDirectsWorkersToDashboard() throws {
        for provider in ["qwenpaw-chatgpt-worker", "deepseek-harness-chatgpt-worker"] {
            func make(_ endpoint: String) throws -> SecureInputTicket {
                let body = ["id":id,"recipient":"@alice:test","provider":provider,"name":"dev","target":"dev",
                            "endpoint":endpoint,"expiresAt":"2099-01-01T00:00:00Z","status":"pending"]
                return try JSONDecoder().decode(SecureInputTicket.self,from:JSONSerialization.data(withJSONObject:body))
            }
            let ticket = try make("native://\(provider)/dev")
            try ticket.check(id:id,recipient:"@alice:test")
            #expect(ticket.isBrowserLogin)
            #expect(!ticket.isDeviceLogin)
            #expect(!ticket.canEnter)
            #expect(!ticket.valid("secret"))
            #expect(throws: (any Error).self) { try ticket.seal("secret") }
            #expect(throws: (any Error).self) { try make("native://\(provider)/other").check(id:id,recipient:"@alice:test") }
        }
    }

    @Test func deviceChallengeRequiresOfficialDestination() throws {
        let url = DeviceLoginState.page.absoluteString
        let item = DeviceLoginResponse(authenticated:false,url:url,deviceCode:"ABCD-1234",reason:nil)
        #expect(try item.validated(for:.start) == .challenge("ABCD-1234"))
        #expect(throws: (any Error).self) { try item.validated(for:.status) }
        let forged = DeviceLoginResponse(authenticated:false,url:url+"?redirect=evil",deviceCode:"ABCD-1234",reason:nil)
        #expect(throws: (any Error).self) { try forged.validated(for:.start) }
        let waiting = DeviceLoginResponse(authenticated:false,url:nil,deviceCode:nil,reason:"pending")
        #expect(try waiting.validated(for:.status) == .waiting)
    }
    @Test func qoderWorkerGrant() throws {
        let provider = "qoder-subscription-worker"
        let body = ["id":id,"recipient":"@alice:test","provider":provider,"name":"dev","target":"dev",
                    "endpoint":"native://qoder-subscription-worker/dev","expiresAt":"2099-01-01T00:00:00Z","status":"pending"]
        let ticket = try JSONDecoder().decode(SecureInputTicket.self,from:JSONSerialization.data(withJSONObject:body))
        try ticket.check(id:id,recipient:"@alice:test")
        #expect(ticket.isDeviceLogin)
        #expect(!ticket.canEnter)
        #expect(!ticket.valid("secret"))
        #expect(throws: (any Error).self) { try ticket.seal("secret") }
        #expect(throws: (any Error).self) { try ticket.check(id:id,recipient:"@bob:test") }
    }
    @Test func qoderLinksAreBoundToTheGrant() throws {
        let link = "https://qoder.com/device/selectAccounts?challenge=a&challenge_method=S256&nonce=c&machine_id=d&client_id=e"
        func response(_ url: String, code: String? = nil) -> DeviceLoginResponse {
            DeviceLoginResponse(authenticated:false,url:url,deviceCode:code,reason:nil)
        }
        #expect(try response(link).validated(for:.start,provider:.qoder) == .authorization(URL(string:link)!))
        #expect(throws: (any Error).self) { try response(link).validated(for:.start,provider:.chatGPT) }
        #expect(throws: (any Error).self) { try response(link).validated(for:.status,provider:.qoder) }
        #expect(throws: (any Error).self) { try response(link,code:"ABCD-1234").validated(for:.start,provider:.qoder) }
        for invalid in [link+"#x", link+"&nonce=x", link+"&next=y", link.replacingOccurrences(of:"S256",with:"plain"),
                        link.replacingOccurrences(of:"qoder.com",with:"qoder.com.example"),link.replacingOccurrences(of:"nonce=c",with:"nonce="),
                        link.replacingOccurrences(of:"https:",with:"http:"), DeviceLoginState.page.absoluteString] {
            #expect(throws: (any Error).self) { try response(invalid).validated(for:.start,provider:.qoder) }
        }
    }
}
