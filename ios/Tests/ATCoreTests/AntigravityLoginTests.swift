import Foundation
import Testing
@testable import ATCore

struct AntigravityLoginTests {
    let id = String(repeating:"a",count:32)
    let user = "@admin:test"
    func ticket(_ provider: String, _ extra: [String:String] = [:]) throws -> SecureInputTicket {
        let base = ["id":id,"recipient":user,"name":"member","target":"member","provider":provider,
                    "endpoint":"native://\(provider)/member","expiresAt":"2099-01-01T00:00:00Z","status":"pending"]
        return try JSONDecoder().decode(SecureInputTicket.self,from:JSONSerialization.data(withJSONObject:base.merging(extra){ _,new in new }))
    }

    @Test func nativeDestinationsOnly() throws {
        for provider in ["antigravity-manager","antigravity-worker"] {
            let t = try ticket(provider)
            try t.check(id:id,recipient:user)
            #expect(throws: APIError.self) { try t.check(id:id,recipient:"@other:test") }
            for extra in [["target":"other"],["field":"key"],["model":"g"],["endpoint":"native://\(provider)/other"]] {
                let invalid = try ticket(provider,extra)
                #expect(throws: APIError.self) { try invalid.check(id:id,recipient:user) }
            }
        }
    }

    @Test func separatesLoginAndVerificationLinks() throws {
        let google = "https://accounts.google.com"
        let start = google + "/o/oauth2/auth?scope=openid%20email"
        let verify = google + "/v3/signin/challenge?flow=1"
        #expect(SecureInputTicket.googleURL(start,step:.login)?.absoluteString == start)
        for raw in [verify, google + ".invalid/o/oauth2/auth",google + "/o/oauth2/../other",
                    google + "/o/oauth2/%2e%2e/other",google + "/o/oauth2/a\\b",start + "\n",
                    "http://accounts.google.com/o/oauth2/auth",start + String(repeating:"a",count:8192)] {
            #expect(SecureInputTicket.googleURL(raw,step:.login) == nil)
        }
        let challenge = try ticket("antigravity-worker",["status":"verification_required","verificationURL":verify])
        try challenge.check(id:id,recipient:user)
        #expect(challenge.verificationLink?.absoluteString == verify)
        #expect(challenge.receipt == nil)
        #expect(!challenge.canEnter)
        let expired = try ticket("antigravity-worker",["status":"verification_required","verificationURL":verify,
                                                      "expiresAt":"2000-01-01T00:00:00Z"])
        #expect(expired.verificationLink == nil)
        let region = try ticket("antigravity-manager",["status":"region_unavailable","verificationURL":verify])
        #expect(region.verificationLink == nil)
        #expect(region.receipt == nil)
    }
}
