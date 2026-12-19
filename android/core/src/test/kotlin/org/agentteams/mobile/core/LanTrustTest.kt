package org.agentteams.mobile.core

import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.tls.HandshakeCertificates
import okhttp3.tls.HeldCertificate
import okio.ByteString.Companion.toByteString
import org.junit.Rule
import org.junit.rules.TemporaryFolder
import java.io.File
import java.net.InetAddress
import kotlin.test.*

class LanTrustTest {
    @get:Rule val directory = TemporaryFolder()
    private val file get() = File(directory.root, "trusted-roots")
    private val root = HeldCertificate.Builder().commonName("AgentTeams Local Root CA").certificateAuthority(0).build()
    private val fingerprint = root.certificate.encoded.toByteString().sha256().hex().uppercase()
    private fun server(ca: HeldCertificate = root, ip: String = "127.0.0.1", expired: Boolean = false): MockWebServer {
        val leaf = HeldCertificate.Builder().commonName(ip).addSubjectAlternativeName(ip).signedBy(ca).apply {
            if (expired) validityInterval(1000, 2000)
        }.build()
        val tls = HandshakeCertificates.Builder().heldCertificate(leaf, ca.certificate).build()
        return MockWebServer().apply {
            useHttps(tls.sslSocketFactory(), false)
            start(InetAddress.getByName("127.0.0.1"), 0)
            enqueue(MockResponse().setBody("""{"access_token":"test-token","user_id":"@alice:s"}"""))
            enqueue(MockResponse().setBody("""{"name":"alice","permissionLevel":2}"""))
        }
    }

    @Test fun qrExtractsOnlyTheFingerprintAndAddress() {
        val address = "https://192.168.1.2:19443"
        assertEquals(LoginEntry(address, fingerprint), loginEntry("$address#at-ca-sha256=$fingerprint"))
        assertEquals(LoginEntry(address), loginEntry(address))
        listOf("#at-ca-sha256=", "#at-ca-sha256=bad", "?t=1#at-ca-sha256=$fingerprint",
            "#at-ca-sha256=$fingerprint&x=1", "#other=$fingerprint").forEach { assertNull(loginEntry(address + it)) }
        val enterprise = "https://192.0.2.12:19443"
        assertEquals(LoginEntry(enterprise, fingerprint), loginEntry("$enterprise#at-ca-sha256=$fingerprint"))
        listOf("http://192.0.2.12", "https://example.org", "https://192.0.2.12/login").forEach {
            assertNull(loginEntry("$it#at-ca-sha256=$fingerprint"))
        }
    }

    @Test fun typedEnterpriseAddressUsesSystemTrust() = runBlocking {
        val trust = LanTrust(file)
        trust.prepare(ServerAddress("https://192.0.2.12:19443").base, null) { fail("No QR pin") }
        assertFalse(file.exists())
    }

    @Test fun credentialsWaitForApprovalAndTransportStaysPinned() = runBlocking {
        val api = ApiClient(file)
        server().use { peer ->
            val address = "https://127.0.0.1:${peer.port}"
            assertFailsWith<LoginFailure> { api.login(address, address, "a", "pw", "0".repeat(64)) { fail("QR mismatch") } }
            assertFailsWith<LoginFailure> { api.login(address, address, "a", "pw") { false } }
            assertEquals(0, peer.requestCount)
            val session = api.login(address, address, "a", "pw", fingerprint) {
                assertTrue(it.scanned)
                assertEquals(fingerprint, it.fingerprint)
                assertEquals(0, peer.requestCount)
                true
            }
            assertEquals(2, peer.requestCount)
            peer.enqueue(MockResponse().setBody("""{"name":"alice","permissionLevel":2}"""))
            assertEquals("alice", ApiClient(file).me(session).name)
        }
        server().use { peer ->
            val address = "https://127.0.0.1:${peer.port}"
            ApiClient(file).login(address, address, "a", "pw") { fail("same trusted root") }
            assertEquals(2, peer.requestCount)
        }
    }

    @Test fun changedRootCannotReceiveOldTokenAndRequiresExplicitConfirmation() = runBlocking {
        val api = ApiClient(file)
        val next = HeldCertificate.Builder().commonName("AgentTeams Local Root CA").certificateAuthority(0).build()
        server(next).use { peer ->
            val address = "https://127.0.0.1:${peer.port}"
            val encoded = root.certificate.encoded.toByteString().base64()
            file.writeText("""{"$address":"$encoded"}""")
            val old = AccountSession(address, address, "old-token", "user")
            assertFailsWith<java.io.IOException> { api.me(old) }
            assertFailsWith<LoginFailure> { api.login(address, address, "a", "pw") { false } }
            assertEquals(0, peer.requestCount)
            api.login(address, address, "a", "pw") {
                assertTrue(it.changed)
                assertNotEquals(it.fingerprint, fingerprint)
                true
            }
            assertEquals(2, peer.requestCount)
            assertNull(peer.takeRequest().getHeader("Authorization"))
        }
    }

    @Test fun invalidCertificatesCannotBeApproved() = runBlocking {
        listOf(server(ip = "127.0.0.2"), server(expired = true)).forEach { peer ->
            peer.use {
                val address = "https://127.0.0.1:${peer.port}"
                assertFailsWith<LoginFailure> { ApiClient(file).login(address, address, "a", "pw") { fail("invalid cert") } }
                assertEquals(0, peer.requestCount)
            }
        }
    }
}
