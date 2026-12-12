package org.agentteams.mobile.core

import kotlinx.serialization.json.*
import org.junit.Test
import kotlin.test.*

class HITLTest {
    private fun message(content: String, sender: String = "@worker:s") = ChatMessage("request", sender, 1, "Human input", json.parseToJsonElement(content).jsonObject)
    @Test fun approvalNeedsOriginalOwnerAndTurnForReceiptAndOtherDeviceDecision() {
        val raw = """{"org.agentteams.approval":{"version":1,"runtime":"codex","request_id":"7","context_id":"ctx:turn","reply_format":"com.agentteams.answer","status":"pending","tool_name":"commandExecution","expires_at":100}}"""
        val approval = assertNotNull(Approval.parse(message(raw), "!r:s"))
        assertFalse(approval.expired(99))
        assertTrue(approval.expired(100))
        val accepted = message(raw.replace("pending", "approved"))
        assertNull(approval.receipt(listOf(accepted.copy(sender = "@other:s"))))
        assertNull(approval.receipt(listOf(message(raw.replace("pending", "approved").replace("ctx:turn", "ctx:other")))))
        assertEquals("approved", approval.receipt(listOf(accepted)))
        val answer = ChatMessage("answered", "@me:s", 2, "", approval.answerContent(false, "@me:s"))
        assertTrue(approval.sentBy("@me:s", listOf(answer)))
        assertFalse(approval.copy(contextId = "elsewhere").sentBy("@me:s", listOf(answer)))
        assertFalse(approval.sentBy("@me:elsewhere", listOf(answer)))
    }

    @Test fun questionResponsesRequireExactlyOneInputModeAndRespectExpiry() {
        val request = QuestionRequest.parse(message("""{"org.agentteams.run":{"version":"1","blocks":[
          {"type":"confirmation","confirmation_id":"a","questions":[{"id":"q","question":"One?", "options":[{"id":"a","label":"Yes"},{"id":"b","label":"No"}]}]},
          {"type":"confirmation","confirmation_id":"b","questions":[{"id":"q","question":"Two?"}]}
        ]}}"""), "!r:s")
        assertEquals(2, request.size)
        val custom = mapOf("q" to "Other")
        assertNull(request.first().response(mapOf("q" to setOf("a")), custom, "@me:s"))
        assertNotNull(request.first().response(emptyMap(), custom, "@me:s"))
        assertNull(request.first().copy(expiresAt = 1L).response(emptyMap(), custom, "@me:s"))
        assertFalse(request.last().resolved(listOf(message("""{"org.agentteams.run":{"version":"1","blocks":[{"type":"confirmation","confirmation_id":"a","status":"cancelled"}]}}"""))))
    }

    @Test fun newHarnessUsesStructuredApproval() {
        val approval = assertNotNull(Approval.parse(message("""{"org.agentteams.approval":{"version":1,"runtime":"future","reply_format":"com.agentteams.answer","request_id":"one","context_id":"ctx:1","status":"pending","tool_name":"shell"}}"""), "!room:s"))
        assertFalse(approval.command(true).startsWith("/"))
        val answer = approval.answerContent(true, "@human:s").obj("com.agentteams.answer")!!
        assertEquals("tool_approval", answer.text("kind"))
        assertEquals("ctx:1", answer.text("context_id"))
        assertEquals("@worker:s", answer.text("agent_id"))
    }
    @Test fun requestedUserAndReceiptsUseCompleteMatrixIdentity() {
        val input = message("""{"org.agentteams.run":{"version":"1","blocks":[{"type":"confirmation","payload":{"confirmation_id":"one","question":"Continue?","requested_of":"@human:s"}}]}}""")
        val request = QuestionRequest.parse(input, "!room:s").single()
        assertNull(request.response(emptyMap(), mapOf("0" to "yes"), "@human:elsewhere"))
        val answer = assertNotNull(request.response(emptyMap(), mapOf("0" to "yes"), "@human:s"))
        val own = ChatMessage("answer", "@human:s", 2, answer.first, answer.second)
        assertTrue(request.sentBy("@human:s", listOf(own)))
        assertFalse(request.sentBy("@human:s", listOf(own.copy(sender = "@human:other"))))
        assertFalse(request.resolved(listOf(own)))
    }

    @Test fun questionAnswersKeepIDsOptionsAndReceiptOwnership() {
        val input = message("""{"org.agentteams.run":{"version":"1","blocks":[{"type":"confirmation","confirmation_id":"question-1","questions":[{"id":"multi","question":"Choose","multi_select":true,"options":[{"id":"a","label":"A"},{"id":"b","label":"B"}]},{"id":"free","question":"Explain"}]}]}}""")
        val request = QuestionRequest.parse(input, "!room:s").single()
        val result = assertNotNull(request.response(mapOf("multi" to setOf("b", "a")), mapOf("free" to "detail"), "@human:s"))
        assertTrue(result.first.contains("A；B"))
        assertEquals("question-1", result.second.obj("com.agentteams.answer")?.text("confirmation_id"))
        assertNull(request.response(mapOf("multi" to setOf("forged")), mapOf("free" to "detail"), "@human:s"))
        val receipt = """{"org.agentteams.run":{"version":"1","blocks":[{"type":"confirmation","confirmation_id":"question-1","status":"answered"}]}}"""
        assertFalse(request.resolved(listOf(message(receipt, "@other:s"))))
        assertTrue(request.resolved(listOf(message(receipt))))
    }
}
