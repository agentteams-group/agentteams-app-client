package org.agentteams.mobile.core

import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import java.security.KeyPairGenerator
import java.util.Base64
import kotlin.test.*

class AntigravityAccountTest {
    @Test fun privateCardActionsRequireMatchingMemberAndExplicitAuthenticationResult() = runBlocking {
        MockWebServer().use { server ->
            val base = server.url("/prefix").toString()
            val s = AccountSession(base, base, "test-token", "@admin:s")
            val key = KeyPairGenerator.getInstance("RSA").apply { initialize(2048) }.generateKeyPair()
            val id = "a".repeat(32)
            val provider = "antigravity-worker"
            fun card(member: String = "demo") = SecureInputTicket(id, s.userId, provider, member, member,
                "native://$provider/demo", "2099-01-01T00:00:00Z", "pending",
                publicKey = Base64.getEncoder().encodeToString(key.public.encoded))
            val api = ApiClient()
            fun respond(value: String) {
                server.enqueue(MockResponse().setBody("""{"authenticated":$value}"""))
            }
            fun checkRequest(action: String) {
                val r = server.takeRequest()
                assertEquals("POST", r.method)
                assertEquals("/prefix/api/v1/secure-inputs/$id/$action", r.path)
                assertTrue(r.getHeader("Cache-Control").orEmpty().contains("no-store"))
                assertEquals("{}", r.body.readUtf8())
            }
            assertFails { api.logoutAntigravity(s, card("other")) }
            assertFails { api.antigravitySignedIn(s.copy(userId="@other:s"), card()) }
            assertEquals(0, server.requestCount)
            respond("true")
            assertTrue(api.antigravitySignedIn(s, card()))
            checkRequest("status")
            respond("false")
            api.logoutAntigravity(s, card())
            checkRequest("logout")
            respond("true")
            assertFails { api.logoutAntigravity(s, card()) }
            respond("\"false\"")
            assertFails { api.antigravitySignedIn(s, card()) }
            assertEquals(4, server.requestCount)
        }
    }
}
