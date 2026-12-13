package org.agentteams.mobile.core

import kotlinx.serialization.json.*
import org.junit.Test
import kotlin.test.*

class ConversationTest {
    private fun answer(sender: String = "@agent:s", text: String = "回复") =
        ChatMessage("e", sender, 1400, text, buildJsonObject {
            put("body", text)
            put("org.agentteams.run_id", "one")
            put("msgtype", "m.text")
            putJsonObject("m.relates_to") { putJsonObject("m.in_reply_to") { put("event_id", "q") } }
        })

    @Test fun automaticRoutesDoNotHideExplicitQuotesOrDuplicateFallbacks() {
        assertNull(answer().quoteId(true))
        assertEquals("q", answer().quoteId(false))
        val quoted = answer(text = "> <@me:s> 你好\n> 第二行\n\n收到")
        assertEquals("q", quoted.quoteId(true))
        assertEquals("收到", quoted.displayBody)
        assertEquals("> <@me:s> 原文", answer(text = "> <@me:s> 原文").displayBody)
    }

    @Test fun elapsedOnlyUsesTheSameAgentAndTurnAndPreservesZero() {
        val start = answer().copy(id = "start", timestamp = 1100, content = buildJsonObject {
            put("org.agentteams.run_id", "one")
            putJsonObject("org.agentteams.run") { putJsonArray("blocks") { addJsonObject { put("type", "thinking") } } }
        })
        val rows = listOf(start, answer("@other:s").copy(id = "else"), answer(), answer().copy(id = "later"))
        assertEquals(mapOf("e" to 0L), turnSeconds(rows, emptyList(), setOf("@agent:s", "@other:s")))
    }
}
