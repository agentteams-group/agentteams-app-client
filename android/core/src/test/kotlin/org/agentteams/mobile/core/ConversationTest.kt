package org.agentteams.mobile.core

import kotlinx.serialization.json.*
import org.junit.Test
import kotlin.test.*

class ConversationTest {
    @Test fun latestReadingUsesRevisionTime() {
        val row = ChatMessage("a","s",1L,"text",JsonObject(emptyMap()),editedAt = 70_000L)
        assertTrue(row.recentForReading(129_999L))
        assertFalse(row.recentForReading(130_000L))
    }

    @Test fun managerDisplayPreservesMemberIDs() {
        for (id in listOf("@manager:s", "@teami:s")) {
            val room = ChatRoom("!r:s", members = mapOf(id to "Manager", "@manager:other" to "Another member"))
            assertEquals(mapOf(id to "Teami", "@manager:other" to "Another member"), room.displayingTeami(id).members)
            assertEquals(room, room.displayingTeami("@missing:s"))
            assertEquals("Manager", room.members[id])
        }
    }

    @Test fun preselectedWorkerDoesNotReplaceFileNameOrCaption() {
        val worker = "@w:s"
        assertEquals("", addressedBody("", worker, worker, true))
        assertEquals("报告", addressedBody("报告", worker, worker, true))
        assertEquals("@w 报告", addressedBody("@w 报告", worker, worker, true))
        assertEquals("@w 报告", addressedBody("报告", worker, null, true))
        assertEquals("@other 报告", addressedBody("报告", "@other:s", worker, true))
        assertEquals("@w 你好", addressedBody("你好", worker, worker, false))
        assertEquals("报告", addressedBody("报告", null, worker, true))
    }

    @Test fun workerWakeRequiresAnUnambiguousDirectRoom() {
        val room = ChatRoom("!dm:s", members = mapOf("@me:s" to "Me", "@w:s" to "Worker"))
        val peer = Assistant("worker", matrixUserID = "@w:s", roomID = room.id)
        assertEquals("@w:s", room.workerRecipient("@me:s", listOf(peer)))
        assertNull(room.workerRecipient("@me:s", listOf(peer, peer)))
        assertNull(room.workerRecipient("@me:s", listOf(peer.copy(roomID = "!other:s"))))
        assertNull(room.workerRecipient("@me:s", listOf(peer.copy(matrixUserID = "@gone:s"))))
        assertNull(room.copy(members = room.members + ("@other:s" to "Other")).workerRecipient("@me:s", listOf(peer)))
    }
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
