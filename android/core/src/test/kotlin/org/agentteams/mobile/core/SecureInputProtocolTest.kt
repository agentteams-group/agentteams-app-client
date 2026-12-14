package org.agentteams.mobile.core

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

    @Test fun extractsOnlyAnExactFirstLine() {
        assertEquals("欢迎使用助手", SecureInputMarker.parse("[secure_input:$id]\n\n欢迎使用助手")?.message)
        assertNull(SecureInputMarker.parse("> [secure_input:$id]"))
        assertNull(SecureInputMarker.parse("[secure_input:$id] trailing"))
    }

    @Test fun markerRequiresTheTrustedAuthorAndAPlainCompletedMessage() {
        val body = "[secure_input:$id]"
        val manager = "@manager:test"
        val user = "@alice:test"
        fun item(sender: String, extra: String = "") = ChatMessage(
            "\$input",sender,0,body,
            json.parseToJsonElement("""{"body":"$body","msgtype":"m.text"$extra}""").jsonObject,
        )
        assertEquals(id,SecureInputMarker.parse(item(manager),manager,user)?.id)
        assertNull(SecureInputMarker.parse(item("@manager:elsewhere"),manager,user))
        assertNull(SecureInputMarker.parse(item(user),user,user))
        assertNull(SecureInputMarker.parse(item(manager,""", "org.agentteams.progress_only": true"""),manager,user))
        assertNull(SecureInputMarker.parse(item(manager,""", "org.agentteams.run": {"blocks":[{"type":"tool_call"}]}"""),manager,user))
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
}
