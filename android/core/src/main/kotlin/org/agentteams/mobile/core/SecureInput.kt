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

class SecureInputMarker private constructor(val id: String, val message: String, val requestDetails: String?) {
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
    private val publicKey: String? = null, private val display: Display? = null,
) {
    @Serializable data class Display(val title: String? = null, val description: String? = null, val label: String? = null,
                                    val placeholder: String? = null, val submitLabel: String? = null)

    val title get() = copy(display?.title,64) ?: "安全输入"
    val description get() = copy(display?.description,160) ?: when (provider) {
        "mcp" -> "用于更新此 MCP 连接的后端认证。"
        "github" -> "用于授权 GitHub 连接。"
        else -> "用于配置模型连接。"
    }
    val isMCPUpdate get() = provider == "mcp"
    val isPassword get() = isMCPUpdate && credentialType == "basic"
    fun valid(credential: String) = SecureInputEnvelope.valid(credential,isPassword)
    val label get() = copy(display?.label,32) ?: "凭证"
    val placeholder get() = copy(display?.placeholder,80) ?: "输入凭证"
    val submitLabel get() = copy(display?.submitLabel,16) ?: "保存"
    val expiration: Instant? get() = runCatching { Instant.parse(expiresAt) }.getOrNull()
    fun canEnter() = status == "pending" && expiration?.isAfter(Instant.now()) == true &&
        publicKey?.let { runCatching { SecureInputEnvelope.rsaKey(it) }.isSuccess } == true
    val statusLabel get() = when (status) {
        "pending" -> "等待输入"
        "processing" -> "正在保存…"
        "saved" -> "已保存，待验证"
        "cancelled" -> "已取消"
        "conflict" -> if (isMCPUpdate) "连接已变化，请重新发起" else "存在同名连接，原连接保留"
        else -> "保存失败，请检查配置"
    }
    val receipt get() = when (status) {
        "saved" -> "安全输入 · $name · 已保存，请验证连接。"
        "cancelled" -> "安全输入 · $name · 已取消。"
        "conflict" -> "安全输入 · $name · $statusLabel。凭证未保存。"
        else -> null
    }

    private fun copy(value: String?, limit: Int): String? =
        value?.trim()?.takeIf { it.isNotEmpty() && it.codePointCount(0,it.length) <= limit && it.none(Char::isISOControl) }

    internal fun check(id: String, recipient: String) {
        val endpoints = mapOf("openai" to "https://api.openai.com/v1",
            "bailian" to "https://dashscope.aliyuncs.com/compatible-mode/v1",
            "github" to "https://api.githubcopilot.com/mcp/")
        val destination = if (isMCPUpdate) {
            endpoint.toHttpUrlOrNull()?.let {
                it.username.isEmpty() && it.password.isEmpty() && it.query.isNullOrEmpty() && it.fragment == null
            } == true && credentialType in setOf("bearer","api-key","basic")
        } else endpoints[provider] == endpoint
        require(this.id == id && this.recipient == recipient && destination &&
            expiration != null && status in setOf("pending","processing","saved","cancelled","conflict","failed") &&
            name.matches(Regex("[A-Za-z0-9][A-Za-z0-9_.-]{0,127}")) &&
            target.isNotEmpty() && target.codePointCount(0,target.length) <= 256 && target.none(Char::isISOControl) &&
            (if (isMCPUpdate || provider == "github") model.isNullOrEmpty() else model?.let(SquadCatalog::modelName) == true))
    }

    fun seal(credential: String): SecureInputEnvelope {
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
