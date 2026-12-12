package org.agentteams.mobile.core

import kotlinx.serialization.json.*
import org.junit.Test
import kotlin.test.*

class RunTest {
    @Test fun reviewDraftKeepsSelectedIssueOrderAndOriginalEvent() {
        val report = Json.parseToJsonElement("""{"round":2,"issues":[
            {"id":"a","severity":"suggestion","anchor":"test.kt"},
            {"id":"b","severity":"blocker","repro":"run","owner_node":"qa"}
        ]}""").jsonObject
        assertNull(report.reviewDraft("event", setOf("stale")))
        assertEquals("【修复派单 · 第 2 轮】\n请处理以下 1 个审查问题（原报告事件 event）：\n\n1. [阻断] b\n   复现：run\n   责任节点：qa",
            report.reviewDraft("event", setOf("b")))
    }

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

    @Test fun leaderIntakeReceiptReplacesPreviewEvenWhenProgressOnly() {
        val preview = message("live") {
            put("org.agentteams.answer_preview", true)
            putJsonObject("org.agentteams.run") { put("run_id", "run") }
        }
        val receipt = message("accepted") {
            put("org.agentteams.progress_only", true)
            putJsonObject("org.agentteams.run") {
                put("run_id", "run")
                putJsonArray("blocks") { addJsonObject { put("type", "text"); put("text", "accepted") } }
            }
        }
        assertEquals(listOf(receipt), visibleTimeline(listOf(preview, receipt)))
    }

    private fun step(event: String, status: String) = message(event) {
        putJsonObject("org.agentteams.run") {
            put("run_id", "turn")
            putJsonArray("blocks") { addJsonObject {
                put("type", "tool_call")
                putJsonObject("payload") {
                    put("tool_call_id", "a")
                    put("status", status)
                    if (status == "running") put("started_at", 100)
                }
            } }
        }
    }

    @Test fun consecutiveProgressUpdatesShareOneStepAndKeepTerminalStatus() {
        val first = step("a", "running")
        val last = step("b", "succeeded")
        val late = step("c", "running")
        val other = first.copy(id = "foreign", sender = "@bot:b")
        val result = visibleTimeline(listOf(first, last, late, other))
        assertEquals(2, result.size)
        assertTrue(result.first().containsEvent("b"))
        val data = result.first().blocks.single().obj("payload")!!
        assertEquals("succeeded", data.text("status"))
        assertEquals(100, data.getValue("started_at").jsonPrimitive.int)
        assertEquals(3, visibleTimeline(listOf(first, message("text") {}, last)).size)
    }

    @Test fun onlyMatchingAgentCanMarkTurnStopped() {
        val live = message("answer") { put("org.agentteams.run_id", "turn"); put("m.streaming", true) }
        val ack = message("stop") {
            putJsonObject("com.agentteams.execution") {
                put("status", "stopped"); put("run_id", "run"); put("message_run_id", "turn")
            }
        }
        val result = visibleTimeline(listOf(live, ack, ack.copy(id = "repeat")), setOf("@bot:a"))
        assertTrue(result.single().stopped)
        assertFalse(result.single().streaming)
        assertTrue(visibleTimeline(listOf(live, ack.copy(sender = "@bot:b")), setOf("@bot:a")).first().streaming)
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
