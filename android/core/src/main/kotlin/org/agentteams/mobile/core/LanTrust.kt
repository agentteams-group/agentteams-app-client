package org.agentteams.mobile.core

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.encodeToString
import okhttp3.HttpUrl
import okhttp3.OkHttpClient
import okio.ByteString.Companion.decodeBase64
import okio.ByteString.Companion.toByteString
import java.io.File
import java.net.InetAddress
import java.net.InetSocketAddress
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.security.KeyStore
import java.security.cert.CertificateException
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import javax.net.ssl.*
import javax.security.auth.x500.X500Principal

data class LoginEntry(val address: String, val expectedRoot: String? = null)

fun loginEntry(raw: String): LoginEntry? {
    val address = scannedEntry(raw.substringBefore('#')) ?: return null
    if (address == raw) return LoginEntry(address)
    val pin = Regex("""at-ca-sha256=([0-9a-fA-F]{64})""").matchEntire(raw.substringAfter('#')) ?: return null
    return LoginEntry(address, pin.groupValues[1].uppercase())
}

private fun HttpUrl.canProbeLocalRoot(pinned: Boolean): Boolean {
    if (!isHttps) return false
    if (':' !in host) {
        val parts = host.split('.')
        if (parts.size != 4 || parts.any { it.toIntOrNull() !in 0..255 || it.toInt().toString() != it }) return false
    }
    // An enterprise LAN can use non-private IPs. Require a QR pin or an explicit fingerprint confirmation flow.
    if (pinned) return true
    val ip = InetAddress.getByName(host)
    return ip.isSiteLocalAddress || ip.isLoopbackAddress || ip.isLinkLocalAddress ||
        (ip.address.size == 16 && (ip.address.first().toInt() and 0xfe) == 0xfc)
}

data class TrustPrompt(val address: String, val fingerprint: String, val scanned: Boolean, val changed: Boolean)

private fun trustManager(root: X509Certificate? = null): X509TrustManager {
    val store = root?.let {
        KeyStore.getInstance(KeyStore.getDefaultType()).apply {
            load(null, null)
            setCertificateEntry("agentteams", it)
        }
    }
    return TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm()).apply {
        init(store)
    }.trustManagers.filterIsInstance<X509TrustManager>().single()
}

private fun sockets(manager: X509TrustManager) = SSLContext.getInstance("TLS").apply {
    init(null, arrayOf(manager), null)
}.socketFactory

// This handshake sends no HTTP data. The actual login uses a fresh, pinned TLS connection.
private fun probe(url: HttpUrl): X509Certificate? {
    val system = trustManager()
    var candidate: X509Certificate? = null
    val inspector = object : X509TrustManager by system {
        override fun checkServerTrusted(chain: Array<X509Certificate>, authType: String) {
            val root = chain.last()
            if (chain.size != 2 || root.subjectX500Principal != X500Principal("CN=AgentTeams Local Root CA")) {
                system.checkServerTrusted(chain, authType)
                return
            }
            val leaf = chain.first()
            root.checkValidity()
            leaf.checkValidity()
            if (root.basicConstraints != 0 || root.subjectX500Principal != root.issuerX500Principal ||
                root.keyUsage?.getOrNull(5) == false || leaf.basicConstraints >= 0 ||
                listOf(root, leaf).any { it.extendedKeyUsage?.contains("1.3.6.1.5.5.7.3.1") == false }) {
                throw CertificateException("证书用途不正确")
            }
            root.verify(root.publicKey)
            trustManager(root).checkServerTrusted(chain, authType)
            val ip = InetAddress.getByName(url.host)
            if (leaf.subjectAlternativeNames?.any { it[0] == 7 && InetAddress.getByName(it[1] as String) == ip } != true)
                throw CertificateException("证书与 IP 不匹配")
            candidate = root
        }
    }
    (sockets(inspector).createSocket() as SSLSocket).use { socket ->
        socket.soTimeout = 10000
        socket.connect(InetSocketAddress(url.host, url.port), 10000)
        socket.startHandshake()
    }
    return candidate
}

private class PinnedRoot(val certificate: X509Certificate) {
    private val anchored = trustManager(certificate)
    val manager = object : X509TrustManager by anchored {
        override fun checkServerTrusted(chain: Array<X509Certificate>, authType: String) {
            if (chain.size != 2 || chain.last() != certificate) throw CertificateException("根证书已更换")
            anchored.checkServerTrusted(chain, authType)
        }
    }
    val factory = sockets(manager)
}

internal class LanTrust(private val file: File?, private val allowManualIpTrust: Boolean = false) {
    private val roots by lazy {
        if (file != null && file.exists()) json.decodeFromString<MutableMap<String, String>>(file.readText())
        else mutableMapOf()
    }
    private val transports = mutableMapOf<String, PinnedRoot>()
    private val HttpUrl.origin get() = newBuilder().encodedPath("/").build().toString().removeSuffix("/")

    suspend fun prepare(url: HttpUrl, expected: String?, confirm: suspend (TrustPrompt) -> Boolean) {
        if (!url.canProbeLocalRoot(pinned = expected != null || allowManualIpTrust)) {
            require(expected == null)
            return
        }
        val root = withContext(Dispatchers.IO) { probe(url) }
        val stored = withContext(Dispatchers.IO) { synchronized(this@LanTrust) { roots.toMap() } }
        val fingerprint = root?.encoded?.toByteString()?.sha256()?.hex()?.uppercase()
        if (expected != null && fingerprint != expected) throw LoginFailure(LoginField.MATRIX,
            "根证书与二维码不匹配，请在部署主机重新扫码。", SSLPeerUnverifiedException("QR mismatch"))
        val previous = stored[url.origin]
        if (root == null) {
            if (previous != null) throw SSLPeerUnverifiedException("Missing local root")
            return
        }
        val encoded = root.encoded.toByteString().base64()
        if (previous == encoded) return
        if (previous != null || encoded !in stored.values) {
            val approved = confirm(TrustPrompt(url.origin, requireNotNull(fingerprint), expected != null, previous != null))
            if (!approved) throw LoginFailure(LoginField.MATRIX, "已取消信任，未发送登录信息。", SSLPeerUnverifiedException("Cancelled"))
        }
        withContext(Dispatchers.IO) { remember(url.origin, previous, encoded) }
    }

    @Synchronized private fun remember(origin: String, previous: String?, encoded: String) {
        if (roots[origin] != previous) throw SSLPeerUnverifiedException("Local trust changed")
        if (file != null) {
            val tmp = File(file.parentFile, file.name + ".tmp")
            tmp.writeText(json.encodeToString(roots + (origin to encoded)))
            Files.move(tmp.toPath(), file.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
        }
        roots[origin] = encoded
        transports.remove(origin)
    }

    @Synchronized fun transport(url: HttpUrl, client: OkHttpClient): OkHttpClient {
        if (!url.isHttps) return client
        val encoded = roots[url.origin] ?: return client
        val pin = transports.getOrPut(url.origin) {
            val data = requireNotNull(encoded.decodeBase64()).toByteArray()
            PinnedRoot(CertificateFactory.getInstance("X.509").generateCertificate(data.inputStream()) as X509Certificate)
        }
        pin.certificate.checkValidity()
        return client.newBuilder().sslSocketFactory(pin.factory, pin.manager).build()
    }
}
