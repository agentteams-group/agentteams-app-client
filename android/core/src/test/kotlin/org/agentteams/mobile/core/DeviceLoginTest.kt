package org.agentteams.mobile.core

import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.*
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import kotlin.test.*

class DeviceLoginTest {
    private val id = "c".repeat(32)
    private fun card(provider: String, member: String = "dev", expires: String = "2099-01-01T00:00:00Z") =
        SecureInputTicket(id, "@admin:s", provider, member, member, "native://$provider/dev", expires, "pending")

    @Test fun confirmedDeviceLoginShowsReceipt() {
        val ticket = SecureInputTicket(id, "@admin:s", "chatgpt-worker", "dev", "dev",
            "native://chatgpt-worker/dev", "2026-01-01T00:00:00Z", "saved")
        ticket.check(id, "@admin:s")
        assertEquals("已完成授权", ticket.statusLabel)
        assertFalse(ticket.canEnter())
    }

    @Test fun qoderWorkerGrant() {
        val ticket = card("qoder-subscription-worker")
        ticket.check(id, "@admin:s")
        assertTrue(ticket.isDeviceLogin)
        assertFalse(ticket.canEnter())
        assertFalse(ticket.valid("secret"))
        assertFails { ticket.seal("secret") }
        assertFails { card("qoder-subscription-manager").check(id, "@admin:s") }
        assertFails { ticket.check(id, "@other:s") }
    }

    @Test fun browserGrantsDoNotAcceptDeviceCodesOrCredentials() {
        for (name in listOf("qwenpaw-chatgpt", "deepseek-harness-chatgpt")) {
            val ticket = card("$name-worker")
            ticket.check(id, "@admin:s")
            assertTrue(ticket.isBrowserLogin)
            assertFalse(ticket.isDeviceLogin)
            assertFalse(ticket.canEnter())
            assertFalse(ticket.valid("secret"))
            assertFails { ticket.seal("secret") }
            assertFails { card("$name-manager").check(id, "@admin:s") }
            assertFails { card("$name-worker", "other").check(id, "@admin:s") }
        }
    }

    @Test fun grantActionsArePrivateAndBoundToRecipientAndMember() = runBlocking {
        MockWebServer().use { server ->
            val base = server.url("/prefix").toString()
            val s = AccountSession(base, base, "test-token", "@admin:s")
            val api = ApiClient()
            suspend fun start(ticket: SecureInputTicket) = api.deviceLogin(s, ticket, DeviceLoginAction.START)
            assertFails { start(card("chatgpt-worker", "other")) }
            assertFails { start(card("chatgpt-worker", expires = "2000-01-01T00:00:00Z")) }
            assertFails { start(card("qwenpaw-chatgpt-worker")) }
            assertFails { api.deviceLogin(s.copy(userId = "@other:s"), card("chatgpt-worker"), DeviceLoginAction.STATUS) }
            assertEquals(0, server.requestCount)
            for (provider in listOf("chatgpt-worker", "chatgpt-manager")) {
                val ticket = card(provider)
                assertFalse(ticket.canEnter())
                assertFalse(ticket.valid("ABCD-1234"))
                assertFails { ticket.seal("ABCD-1234") }
                suspend fun perform(action: DeviceLoginAction, body: String): DeviceLoginState {
                    server.enqueue(MockResponse().setBody(body))
                    val result = api.deviceLogin(s, ticket, action)
                    val request = server.takeRequest()
                    assertEquals("POST", request.method)
                    assertEquals("/prefix/api/v1/secure-inputs/$id/${action.path}", request.path)
                    assertTrue(request.getHeader("Cache-Control").orEmpty().contains("no-store"))
                    assertEquals("{}", request.body.readUtf8())
                    return result
                }
                val challenge = perform(DeviceLoginAction.START,
                    """{"authenticated":false,"url":"$CODEX_DEVICE_PAGE","deviceCode":"ABCD-12345"}""")
                assertEquals("ABCD-12345", (challenge as DeviceLoginState.Challenge).code)
                assertEquals(DeviceLoginState.Waiting, perform(DeviceLoginAction.STATUS, """{"authenticated":false,"reason":"pending"}"""))
                assertEquals(DeviceLoginState.Connected, perform(DeviceLoginAction.STATUS, """{"authenticated":true}"""))
                assertEquals(DeviceLoginState.SignedOut, perform(DeviceLoginAction.LOGOUT, """{"authenticated":false}"""))
            }
        }
    }

    @Test fun rejectUnexpectedLinksCodesAndAmbiguousStatus() {
        fun decode(body: String, action: DeviceLoginAction) = Json.parseToJsonElement(body).jsonObject.deviceLoginState(action)
        assertFails { decode("""{"authenticated":false,"url":"$CODEX_DEVICE_PAGE?extra","deviceCode":"ABCD-1234"}""", DeviceLoginAction.START) }
        assertFails { decode("""{"authenticated":false,"url":"$CODEX_DEVICE_PAGE","deviceCode":"bad"}""", DeviceLoginAction.START) }
        assertFails { decode("""{"authenticated":"true"}""", DeviceLoginAction.STATUS) }
        assertFails { decode("""{"authenticated":true,"deviceCode":"ABCD-1234"}""", DeviceLoginAction.STATUS) }
        assertFails { decode("""{"authenticated":true}""", DeviceLoginAction.LOGOUT) }
    }
    @Test fun qoderDeviceLinkIsBoundToTheGrant() = runBlocking {
        val link = "https://qoder.com/device/selectAccounts?challenge=a&challenge_method=S256&nonce=c&machine_id=d&client_id=e"
        val ticket = card("qoder-subscription-worker")
        MockWebServer().use { server ->
            val base = server.url("/prefix").toString()
            val session = AccountSession(base, base, "test-token", "@admin:s")
            val api = ApiClient()
            suspend fun perform(action: DeviceLoginAction, body: String): DeviceLoginState {
                server.enqueue(MockResponse().setBody(body))
                val result = api.deviceLogin(session, ticket, action)
                val request = server.takeRequest()
                assertEquals("/prefix/api/v1/secure-inputs/$id/${action.path}", request.path)
                assertEquals("POST", request.method)
                assertEquals("Bearer test-token", request.getHeader("Authorization"))
                return result
            }
            val start = perform(DeviceLoginAction.START, """{"authenticated":false,"url":"$link"}""")
            assertEquals(link, assertIs<DeviceLoginState.Authorization>(start).url)
            assertEquals(DeviceLoginState.Waiting, perform(DeviceLoginAction.STATUS, """{"authenticated":false,"reason":"pending"}"""))
            assertEquals(DeviceLoginState.Connected, perform(DeviceLoginAction.STATUS, """{"authenticated":true}"""))
            assertEquals(DeviceLoginState.SignedOut, perform(DeviceLoginAction.LOGOUT, """{"authenticated":false}"""))
        }
        fun response(url: String) = buildJsonObject { put("authenticated", false); put("url", url) }
        val provider = DeviceLoginProvider.QODER
        assertFails { response(link).deviceLoginState(DeviceLoginAction.START, DeviceLoginProvider.CHATGPT) }
        assertFails { response(link).deviceLoginState(DeviceLoginAction.STATUS, provider) }
        assertFails {
            JsonObject(response(link) + ("deviceCode" to JsonPrimitive("ABCD-1234"))).deviceLoginState(DeviceLoginAction.START, provider)
        }
        for (invalid in listOf(link+"#x",link+"&nonce=x",link+"&next=y",link.replace("S256","plain"),
            link.replace("qoder.com","qoder.com.example"),link.replace("nonce=c","nonce="),
            link.replace("https:","http:"),CODEX_DEVICE_PAGE)) {
            assertFails { response(invalid).deviceLoginState(DeviceLoginAction.START, provider) }
        }
        Unit
    }
}
