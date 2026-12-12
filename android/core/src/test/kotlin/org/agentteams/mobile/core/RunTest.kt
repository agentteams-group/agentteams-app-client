package org.agentteams.mobile.core

import kotlinx.serialization.json.*
import org.junit.Test
import kotlin.test.*

class RunTest {
    private fun message(id: String, sender: String = "@bot:a", body: JsonObjectBuilder.() -> Unit) =
        ChatMessage(id, sender, 1, id, buildJsonObject(body))

    @Test fun finalReplacesOnlyItsOwnPreview() {
        val preview = message("a") {
            putJsonObject("org.agentteams.run") { put("run_id", "r") }
            put("org.agentteams.answer_preview", true)
        }
        val peer = preview.copy(id = "b", sender = "@bot:b")
        val final = message("done") { put("org.agentteams.run_id", "r") }
        assertEquals(listOf(peer, final), visibleTimeline(listOf(preview, peer, final)))
        assertEquals(listOf(preview), visibleTimeline(listOf(preview)))
    }

    @Test fun groupControlRequiresMembershipControllerAndTarget() {
        val event = MatrixEvent("m.room.message", buildJsonObject {
            putJsonObject("com.agentteams.execution") {
                put("run_id", "r"); put("message_run_id", "m"); put("status", "running")
                putJsonArray("capabilities") { add("group_steer") }
                putJsonArray("controllers") { add("@me:a") }
            }
        }, "e", "@bot:a")
        val room = ChatRoom("room", members = listOf("@bot:a", "@me:a", "@me:b").associateWith { it }).ingest(listOf(event))
        val agents = setOf("@bot:a")
        assertNull(room.groupExecution("@me:b", agents, "@bot:a"))
        assertNull(room.groupExecution("@me:a", agents, "@other:a"))
        val run = assertNotNull(room.groupExecution("@me:a", agents, "@bot:a"))
        assertTrue(run.steer)
        assertFalse(run.stop)
        val data = run.control("steer", "123").obj("com.agentteams.group_control")!!
        assertEquals("r", data["targets"]!!.jsonArray.single().jsonObject.text("run_id"))
    }
}
