package org.agentteams.mobile.core

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import java.time.Instant
import java.security.KeyFactory
import java.security.SecureRandom
import java.security.interfaces.RSAPublicKey
import java.security.spec.MGF1ParameterSpec
import java.security.spec.X509EncodedKeySpec
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.OAEPParameterSpec
import javax.crypto.spec.PSource
import javax.crypto.spec.SecretKeySpec

internal val secureInputId = Regex("[a-f0-9]{32}")

const val SECURE_RECEIPT = "org.agentteams.secure_input_receipt"

data class SecureReceipt(val target: String, val label: String, val timestamp: Long)
class SecureInputMarker private constructor(val id: String, val message: String, val requestDetails: String?, val receipt: SecureReceipt? = null) {
    fun withReceipt(value: SecureReceipt) = SecureInputMarker(id,message,requestDetails,value)
    companion object {
        private val marker = Regex("\\[secure_input:([a-f0-9]{32})\\]")
        fun parse(raw: String): SecureInputMarker? {
            val text = raw.trim()
            val lines = text.lines()
            val index = lines.indices.singleOrNull { marker.matches(lines[it]) } ?: return null
            if (index > 0) {
                if (lines[index - 1].isNotBlank() || !lines.getOrNull(index + 1).isNullOrBlank() || text.startsWith(">")) return null
                if (lines.take(index).any { it.trimStart().startsWith("```") || it.trimStart().startsWith("~~~") }) return null
            }
            val prose = lines.take((index - 1).coerceAtLeast(0)) + lines.drop(index + 1)
            return fromProse(marker.matchEntire(lines[index])!!.groupValues[1],prose)
        }

        private fun fromProse(id: String, prose: List<String>): SecureInputMarker {
            val heading = prose.indexOfFirst { it.trim('#','*',' ','\t') == "安全输入请求" }
            if (heading == -1) return SecureInputMarker(id,prose.joinToString("\n").trim(),null)
            val message = prose.take(heading).joinToString("\n").trim()
            val details = prose.drop(heading + 1).joinToString("\n").trim().ifEmpty { null }
            return SecureInputMarker(id,message,details)
        }

        fun parse(item: ChatMessage,manager: String,user: String): SecureInputMarker? {
            if (item.sender != manager || item.sender == user || item.streaming || item.stopped ||
                item.executionNotice != null || item.hasFile || item.content.text("msgtype") != "m.text" ||
                item.content["org.agentteams.answer_preview"] == JsonPrimitive(true) ||
                item.content["org.agentteams.approval"] != null ||
                item.content["org.agentteams.progress_only"] == JsonPrimitive(true) ||
                item.content.obj("m.relates_to")?.text("rel_type") == "m.thread" ||
                item.content.text("formatted_body")?.trimStart()?.startsWith("<mx-reply>") == true) return null
            val run = item.content["org.agentteams.run"]
            if (run != null) {
                if (run !is JsonObject) return null
                val blocks = run["blocks"]
                if (blocks != null) {
                    if (blocks !is JsonArray || blocks.any { (it as? JsonObject)?.text("type") != "text" ||
                            (it as? JsonObject)?.get("isStreaming") == JsonPrimitive(true) }) return null
                } else {
                    // A persisted answer after a supplement can carry only run metadata.
                    if (run.text("version") != "1" || run.text("run_id").isNullOrEmpty()) return null
                }
            }
            return item.content.text("body")?.let(::parse)
        }
    }
}

@Serializable
class SecureInputTicket(
    val id: String, val recipient: String, val provider: String, val name: String,
    val target: String, val endpoint: String, val expiresAt: String, val status: String,
    val model: String? = null, val credentialType: String? = null,
    private val publicKey: String? = null, private val display: Display? = null, val field: String? = null,
    private val verificationURL: String? = null,
) {
    @Serializable data class Display(val title: String? = null, val description: String? = null, val label: String? = null,
                                    val placeholder: String? = null, val submitLabel: String? = null)

    val title get() = copy(display?.title,64) ?: "安全输入"
    val description get() = copy(display?.description,160) ?: when (provider) {
        "mcp" -> "用于更新此 MCP 连接的后端认证。"
        "github" -> "用于授权 GitHub 连接。"
        else -> "用于配置模型连接。"
    }
    val deviceProvider get() = when (provider) {
        "chatgpt-manager", "chatgpt-worker" -> DeviceLoginProvider.CHATGPT
        "qoder-subscription-worker" -> DeviceLoginProvider.QODER
        else -> null
    }
    val isDeviceLogin get() = deviceProvider != null
    val isBrowserLogin get() = provider == "qwenpaw-chatgpt-worker" || provider == "deepseek-harness-chatgpt-worker"
    val usesExternalLogin get() = isDeviceLogin || isBrowserLogin
    val isAntigravity get() = provider == "antigravity-manager" || provider == "antigravity-worker"
    val verificationLink get() = verificationURL?.takeIf {
        isAntigravity && status == "verification_required" && googleAccountLink(it, "/v3/signin/")
    }
    val isMCPUpdate get() = provider == "mcp"
    val isBinding get() = provider in setOf("agent-env","mcp-header","model-key")
    val showsDestination get() = isMCPUpdate || isBinding
    val isPassword get() = (isMCPUpdate && credentialType == "basic") || provider == "agent-env" || provider == "mcp-header"
    fun valid(credential: String) = !usesExternalLogin && SecureInputEnvelope.valid(credential,isPassword)
    val label get() = copy(display?.label,32) ?: "凭证"
    val placeholder get() = copy(display?.placeholder,80) ?: "输入凭证"
    val submitLabel get() = copy(display?.submitLabel,16) ?: "保存"
    val expiration: Instant? get() = runCatching { Instant.parse(expiresAt) }.getOrNull()
    fun pending() = status == "pending" && expiration?.isAfter(Instant.now()) == true
    fun canEnter() = !usesExternalLogin && pending() &&
        publicKey?.let { runCatching { SecureInputEnvelope.rsaKey(it) }.isSuccess } == true
    val statusLabel get() = when (status) {
        "region_unavailable" -> "Google 提示当前地区无法使用 Antigravity。"
        "verification_required" -> "请本人完成 Google 验证，再请 Manager 重新发起授权。"
        "pending" -> "等待输入"
        "processing" -> "正在保存…"
        "saved" -> if (deviceProvider == DeviceLoginProvider.CHATGPT) "已完成授权" else "已保存，待验证"
        "cancelled" -> "已取消"
        "conflict" -> if (showsDestination) "目标已变化，请重新发起" else "存在同名连接，原连接保留"
        else -> "保存失败，请检查配置"
    }
    val receipt get() = when (status) {
        "saved" -> "安全输入 · ${if (isBinding) target else name} · 已保存，请验证连接。"
        "cancelled" -> "安全输入 · ${if (isBinding) target else name} · 已取消。"
        "conflict" -> "安全输入 · ${if (isBinding) target else name} · $statusLabel。凭证未保存。"
        else -> null
    }

    private fun copy(value: String?, limit: Int): String? =
        value?.trim()?.takeIf { it.isNotEmpty() && it.codePointCount(0,it.length) <= limit && it.none(Char::isISOControl) }

    internal fun check(id: String, recipient: String) {
        val endpoints = mapOf("openai" to "https://api.openai.com/v1",
            "bailian" to "https://dashscope.aliyuncs.com/compatible-mode/v1",
            "github" to "https://api.githubcopilot.com/mcp/")
        val destination = if (usesExternalLogin) {
            field == null && credentialType == null && target == name && endpoint == "native://$provider/$name"
        } else if (isAntigravity) {
            field == null && target == name && endpoint == "native://$provider/$name" && model.isNullOrEmpty()
        } else if (isBinding) {
            val key = requireNotNull(field)
            require(target == "$name · $key")
            val http = endpoint.toHttpUrlOrNull()?.let {
                it.username.isEmpty() && it.password.isEmpty() && it.query == null && it.fragment == null
            } == true
            when (provider) {
                "agent-env" -> key.matches(Regex("[A-Za-z_][A-Za-z0-9_]{0,127}")) && endpoint == "agent-env://$name/$key"
                "mcp-header" -> http && key.matches(Regex("[A-Za-z0-9_.-]{1,128}"))
                else -> key == "apiKey" && (http || (endpoint.startsWith("model://$name/") &&
                    endpoint.removePrefix("model://$name/").matches(Regex("[A-Za-z0-9_.-]{1,128}"))))
            }
        } else if (isMCPUpdate) {
            endpoint.toHttpUrlOrNull()?.let {
                it.username.isEmpty() && it.password.isEmpty() && it.query.isNullOrEmpty() && it.fragment == null
            } == true && credentialType in setOf("bearer","api-key","basic")
        } else endpoints[provider] == endpoint
        require(this.id == id && this.recipient == recipient && destination &&
            expiration != null && (status in setOf("pending","processing","saved","cancelled","conflict","failed") ||
                (isAntigravity && status in setOf("verification_required","region_unavailable"))) &&
            name.matches(Regex("[A-Za-z0-9][A-Za-z0-9_.-]{0,127}")) &&
            target.isNotEmpty() && target.codePointCount(0,target.length) <= 256 && target.none(Char::isISOControl) &&
            (if (usesExternalLogin || isAntigravity || showsDestination || provider == "github") model.isNullOrEmpty() else model?.let(SquadCatalog::modelName) == true))
    }

    fun seal(credential: String): SecureInputEnvelope {
        require(!usesExternalLogin)
        val key = publicKey ?: throw ApiException(410,"安全输入已失效")
        if (status != "pending" || expiration?.isAfter(Instant.now()) != true) throw ApiException(410,"安全输入已失效")
        return SecureInputEnvelope.seal(credential,id,key,isPassword)
    }
}

@Serializable
class SecureInputEnvelope private constructor(val iv: String,val ciphertext: String,val wrappedKey: String) {
    companion object {
        private val random = SecureRandom()
        fun valid(credential: String,password: Boolean = false): Boolean = if (password) {
            credential.encodeToByteArray().size in 1..4096 && credential.none(Char::isISOControl)
        } else credential.length in 1..4096 && credential.all { it in '!'..'~' }

        internal fun rsaKey(value: String): RSAPublicKey {
            require(value.length <= 1024)
            val der = Base64.getDecoder().decode(value)
            require(Base64.getEncoder().encodeToString(der) == value)
            val rsa = KeyFactory.getInstance("RSA").generatePublic(X509EncodedKeySpec(der)) as RSAPublicKey
            require(rsa.modulus.bitLength() == 2048 && rsa.encoded.contentEquals(der))
            return rsa
        }

        internal fun seal(credential: String,id: String,publicKey: String,password: Boolean = false): SecureInputEnvelope {
            require(valid(credential,password) && secureInputId.matches(id))
            val rsa = rsaKey(publicKey)
            val key = ByteArray(32).apply(random::nextBytes)
            val nonce = ByteArray(12).apply(random::nextBytes)
            val plaintext = credential.encodeToByteArray()
            try {
                val encrypted = Cipher.getInstance("AES/GCM/NoPadding").run {
                    init(Cipher.ENCRYPT_MODE,SecretKeySpec(key,"AES"),GCMParameterSpec(128,nonce))
                    updateAAD(id.encodeToByteArray())
                    doFinal(plaintext)
                }
                val wrapped = Cipher.getInstance("RSA/ECB/OAEPWithSHA-256AndMGF1Padding").run {
                    init(Cipher.ENCRYPT_MODE,rsa,OAEPParameterSpec("SHA-256","MGF1",MGF1ParameterSpec.SHA256,PSource.PSpecified.DEFAULT))
                    doFinal(key)
                }
                val codec = Base64.getEncoder()
                return SecureInputEnvelope(codec.encodeToString(nonce),codec.encodeToString(encrypted),codec.encodeToString(wrapped))
            } finally {
                plaintext.fill(0)
                key.fill(0)
            }
        }
    }
}

val ServerAddress.acceptsSecureInput: Boolean get() =
    base.isHttps || base.host in setOf("localhost","127.0.0.1","::1")

data class SecureInputs(val cards: Map<String,SecureInputMarker>, val hidden: Set<String>)

fun secureInputs(messages: List<ChatMessage>, events: Map<String,MatrixEvent>, manager: String, user: String): SecureInputs {
    val ids = mutableMapOf<String,String>()
    val requests = mutableMapOf<String,String>()
    val cards = mutableMapOf<String,SecureInputMarker>()
    val hidden = mutableSetOf<String>()
    for (message in messages) {
        if (message.sender != user) {
            val marker = SecureInputMarker.parse(message,manager,user) ?: continue
            requests[message.id] = marker.id
            if (ids.putIfAbsent(marker.id,message.id) == null) cards[message.id] = marker
            continue
        }
        val event = events[message.id] ?: continue
        val c = event.content
        if (event.sender != user || event.type != "m.room.message" || event.state_key != null ||
            c.text("msgtype") != "m.text" || c["body"] != message.content["body"] ||
            c.obj("m.mentions")?.get("user_ids") != JsonArray(listOf(JsonPrimitive(manager)))) continue
        val relation = c.obj("m.relates_to")
        val id = if ("m.relates_to" in c) {
            if (relation?.text("rel_type") != "m.reference") continue
            requests[relation.text("event_id")] ?: continue
        } else if (SECURE_RECEIPT in c) c.text(SECURE_RECEIPT) else {
            val tx = event.unsigned?.text("transaction_id") ?: continue
            if (!tx.startsWith("secure-input-") || !tx.endsWith("-receipt")) continue
            tx.removePrefix("secure-input-").removeSuffix("-receipt")
        }
        val card = ids[id] ?: continue
        val text = c.text("body").orEmpty()
        val parts = (if (relation != null && text.startsWith("@")) text.substringAfter(' ') else text).split(" · ")
        if (parts.size !in 3..4 || parts.first() != "安全输入") continue
        val label = when {
            parts.last() == "已保存，请验证连接。" -> "你已提交"
            parts.last() == "已取消。" -> "你已取消"
            parts.last().endsWith("。凭证未保存。") -> "未保存"
            else -> continue
        }
        val target = parts.drop(1).dropLast(1)
        if (target.any { !it.matches(Regex("[A-Za-z0-9_.-]{1,128}")) }) continue
        cards[card] = cards.getValue(card).withReceipt(SecureReceipt(target.joinToString(" · "),label,message.timestamp))
        hidden.add(message.id)
    }
    return SecureInputs(cards,hidden)
}

// Match the raw authority and the browser-normalized path before opening a system browser.
internal fun googleAccountLink(raw: String, prefix: String): Boolean {
    if (raw.length > 8192 || !raw.startsWith("https://accounts.google.com$prefix") ||
        raw.any { it.isWhitespace() || it.isISOControl() || it == '\\' }) return false
    val url = raw.toHttpUrlOrNull() ?: return false
    return url.isHttps && url.host == "accounts.google.com" && url.encodedPath.startsWith(prefix) &&
        '%' !in url.encodedPath && url.encodedPath == raw.substringBefore('?').substringBefore('#').removePrefix("https://accounts.google.com")
}
