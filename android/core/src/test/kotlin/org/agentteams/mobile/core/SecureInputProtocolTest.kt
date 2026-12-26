package org.agentteams.mobile.core

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import org.junit.Test
import java.security.KeyPairGenerator
import java.security.spec.MGF1ParameterSpec
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.OAEPParameterSpec
import javax.crypto.spec.PSource
import javax.crypto.spec.SecretKeySpec
import kotlin.test.*

class SecureInputProtocolTest {
    private val id = "a".repeat(32)

    @Test fun foldsOnlyReceiptsForLoadedRequests() {
        val user = "@u:s"
        val manager = "@m:s"
        val cardText = "[secure_input:$id]"
        val card = ChatMessage("card",manager,1,cardText,JsonObject(mapOf("body" to JsonPrimitive(cardText),"msgtype" to JsonPrimitive("m.text"))))
        val text = "安全输入 · demo · API_KEY · 已保存，请验证连接。"
        val body = JsonObject(mapOf("body" to JsonPrimitive(text),"msgtype" to JsonPrimitive("m.text"),
            "m.mentions" to JsonObject(mapOf("user_ids" to kotlinx.serialization.json.JsonArray(listOf(JsonPrimitive(manager)))))))
        val plain = ChatMessage("plain",user,2,text,body)
        val reply = plain.copy(id="reply",content=JsonObject(body + (SECURE_RECEIPT to JsonPrimitive(id))))
        val events = listOf(plain,reply).associate { it.id to MatrixEvent("m.room.message",it.content,it.id,user,it.timestamp) }
        assertTrue(secureInputs(listOf(reply),events,manager,user).hidden.isEmpty())
        val result = secureInputs(listOf(card,plain,reply),events,manager,user)
        assertEquals(setOf("reply"), result.hidden)
        assertEquals("demo · API_KEY",result.cards["card"]?.receipt?.target)
    }

    @Test fun extractsOneIsolatedCardAndPreservesSurroundingCopy() {
        val marker = "[secure_input:$id]"
        assertEquals("小队就绪。\n\n请确认。",SecureInputMarker.parse("小队就绪。\r\n\r\n$marker\r\n\r\n请确认。")?.message)
        assertNull(SecureInputMarker.parse("$marker\n\n$marker"))
        assertNull(SecureInputMarker.parse("~~~\n\n$marker\n\n~~~"))
        assertEquals("欢迎使用助手", SecureInputMarker.parse("[secure_input:$id]\n\n欢迎使用助手")?.message)
        assertEquals("请完成 GitHub 授权。", SecureInputMarker.parse("请完成 GitHub 授权。\n\n[secure_input:$id]")?.message)
        assertNull(SecureInputMarker.parse("> [secure_input:$id]"))
        assertNull(SecureInputMarker.parse("[secure_input:$id] trailing"))
        assertNull(SecureInputMarker.parse("说明\n[secure_input:$id]"))
        assertNull(SecureInputMarker.parse("说明\n\n    [secure_input:$id]"))
        assertNull(SecureInputMarker.parse("~~~\n\n[secure_input:$id]"))
        assertNull(SecureInputMarker.parse("> 引用的内容\n\n[secure_input:$id]"))
        val request = SecureInputMarker.parse("部署已准备好。\n\n**安全输入请求**\n- 请求 ID：示例\n- 连接名：示例\n\n[secure_input:$id]")
        assertEquals("部署已准备好。",request?.message)
        assertEquals("- 请求 ID：示例\n- 连接名：示例",request?.requestDetails)
    }

    @Test fun markerRequiresTheTrustedAuthorAndAPlainCompletedMessage() {
        val body = "[secure_input:$id]"
        val manager = "@manager:test"
        val user = "@alice:test"
        fun item(sender: String, extra: String = "", text: String = body) = ChatMessage(
            "\$input",sender,0,text,
            JsonObject(json.parseToJsonElement("""{"msgtype":"m.text"$extra}""").jsonObject +
                ("body" to JsonPrimitive(text))),
        )
        assertEquals(id,SecureInputMarker.parse(item(manager),manager,user)?.id)
        assertNull(SecureInputMarker.parse(item("@manager:elsewhere"),manager,user))
        assertNull(SecureInputMarker.parse(item(user),user,user))
        assertNull(SecureInputMarker.parse(item(manager,""", "org.agentteams.progress_only": true"""),manager,user))
        assertNull(SecureInputMarker.parse(item(manager,""", "org.agentteams.run": {"blocks":[{"type":"tool_call"}]}"""),manager,user))
        val reply = """, "m.relates_to": {"m.in_reply_to":{"event_id":"request"}}"""
        val trailing = "请完成 GitHub 授权。\n\n$body"
        assertEquals(id,SecureInputMarker.parse(item(manager,reply,trailing),manager,user)?.id)
        val final = reply + """, "org.agentteams.run":{"version":"1","run_id":"turn","supplement_event_id":"request"}"""
        assertEquals(id,SecureInputMarker.parse(item(manager,final,"收到。\n\n\n创建新连接。\n\n\n$body"),manager,user)?.id)
        assertNull(SecureInputMarker.parse(item(manager,""", "org.agentteams.run":{"blocks":null}"""),manager,user))
        val quoted = item(manager,reply + """, "formatted_body":"<mx-reply>quote</mx-reply>" """,trailing)
        assertNull(SecureInputMarker.parse(quoted,manager,user))
        val thread = item(manager,""", "m.relates_to": {"rel_type":"m.thread","event_id":"thread"}""",trailing)
        assertNull(SecureInputMarker.parse(thread,manager,user))
    }

    @Test fun controllerCanOpenTheEnvelopeOnlyForTheOriginalRequest() {
        val rsa = KeyPairGenerator.getInstance("RSA").apply { initialize(2048) }.generateKeyPair()
        val publicKey = Base64.getEncoder().encodeToString(rsa.public.encoded)
        val envelope = SecureInputEnvelope.seal("fixture-only-42",id,publicKey)
        val codec = Base64.getDecoder()
        val unwrapped = Cipher.getInstance("RSA/ECB/OAEPWithSHA-256AndMGF1Padding").run {
            init(Cipher.DECRYPT_MODE,rsa.private,OAEPParameterSpec("SHA-256","MGF1",MGF1ParameterSpec.SHA256,PSource.PSpecified.DEFAULT))
            doFinal(codec.decode(envelope.wrappedKey))
        }
        fun decrypt(request: String) = Cipher.getInstance("AES/GCM/NoPadding").run {
            init(Cipher.DECRYPT_MODE,SecretKeySpec(unwrapped,"AES"),GCMParameterSpec(128,codec.decode(envelope.iv)))
            updateAAD(request.encodeToByteArray())
            doFinal(codec.decode(envelope.ciphertext)).decodeToString()
        }
        assertEquals("fixture-only-42",decrypt(id))
        assertFails { decrypt("wrong") }
        assertFails { SecureInputEnvelope.seal("with space",id,publicKey) }
    }

    @Test fun resolvedFields() {
        for ((kind,key,url) in listOf(Triple("agent-env","ART_KEY","agent-env://demo/ART_KEY"),
            Triple("model-key","apiKey","model://demo/qwen"),Triple("mcp-header","X-Key","https://example.test/mcp"))) {
            fun check(target:String) = SecureInputTicket(id,"@alice:test",kind,"demo",target,url,
                "2030-01-01T00:00:00Z","pending",field=key).check(id,"@alice:test")
            check("demo · $key")
            assertFails { check("other") }
        }
    }

    @Test fun validatesRegisteredMCPDestinationAndPassword() {
        fun ticket(endpoint: String, type: String) = SecureInputTicket(
            id, "@alice:test", "mcp", "docs", "docs", endpoint, "2030-01-01T00:00:00Z", "pending",
            credentialType = type,
        )
        val registered = ticket("https://docs.example.test/mcp", "basic")
        registered.check(id,"@alice:test")
        assertTrue(registered.valid(" 测试密码 "))
        assertFalse(registered.valid("line\nbreak"))
        assertFails { ticket("https://secret@docs.example.test/mcp","basic").check(id,"@alice:test") }
        assertFails { ticket("https://docs.example.test/mcp","other").check(id,"@alice:test") }
    }

    @Test fun nativeAccountRequiresMatchingMemberAndRecipient() {
        for (provider in listOf("antigravity-manager","antigravity-worker")) {
            fun ticket(endpoint: String) = SecureInputTicket(id,"@admin:s",provider,"demo","demo",
                endpoint,"2030-01-01T00:00:00Z","verification_required",
                verificationURL="https://accounts.google.com/v3/signin/challenge")
            val card = ticket("native://$provider/demo")
            card.check(id,"@admin:s")
            assertNotNull(card.verificationLink)
            assertFails { card.check(id,"@another:s") }
            assertFails { ticket("native://$provider/other").check(id,"@admin:s") }
        }
    }

    @Test fun browserHandoffRejectsSubstitutedOriginsAndPaths() {
        val url = "https://accounts.google.com/o/oauth2/auth?client_id=test"
        assertTrue(googleAccountLink(url,"/o/oauth2/"))
        for (bad in listOf(url.replace("https","http"),url.replace(".com",".com.example"),
            url.replace(".com",".com@evil.org"),url.replace("auth?","../other?"),
            url.replace("auth?","%2e%2e/other?"),url.replace("auth?","auth\n?"))) {
            assertFalse(googleAccountLink(bad,"/o/oauth2/"))
        }
    }
}
