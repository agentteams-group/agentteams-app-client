package org.agentteams.mobile.core

import kotlinx.serialization.json.*
import org.junit.Test
import kotlin.test.*

class ReadStatusTest {
    private val bot = "@bot:a"
    private val user = "@sam:b"
    private val agents = setOf(bot, "@old:a")
    private val room = ChatRoom("r", fullMembership = true, members = mapOf("@me:a" to "Me", user to "Sam", bot to "Tester", "@old:a" to "Old"))
    private val content = room.withAudience(buildJsonObject { put("body", "hi") }, agents, setOf(user, "@me:a"))
    private val root = MatrixEvent("m.room.message", content, "root", "@me:a", 10)

    private fun ack(status: String, target: String = "root", sender: String = bot) =
        MatrixEvent("com.agentteams.session_receipt", buildJsonObject {
            put("version", 1); put("status", status)
            putJsonObject("m.relates_to") { put("rel_type", "com.agentteams.session_receipt"); put("event_id", target) }
        }, status + target + sender, sender)

    @Test fun conversationPresentationUsesRoomKindAndExactAddress() {
        val smaller = room.copy(members = mapOf(root.sender to "我", bot to "助手"))
        val matrix = MatrixState(rooms = mapOf(room.id to smaller))
        assertTrue(matrix.usesGroupReadStatus(room.id, assistant = false))
        assertFalse(matrix.usesGroupReadStatus(room.id, assistant = true))
        val direct = matrix.copy(directRooms = mapOf(bot to listOf(room.id)))
        assertFalse(direct.usesGroupReadStatus(room.id, assistant = false))
        assertTrue(direct.copy(rooms = mapOf(room.id to room)).usesGroupReadStatus(room.id, assistant = false))
        val text = "@bot 请继续，@helper"
        val message = ChatMessage("question", root.sender, 1, text, buildJsonObject {
            putJsonObject("m.mentions") { putJsonArray("user_ids") { add(bot); add("@helper:b") } }
        })
        assertEquals("请继续，@helper", message.hidingAssistantAddress(text, message.redundantAssistantRecipient(root.sender, bot)))
        assertEquals(text, message.hidingAssistantAddress(text, null))
        assertEquals(text, message.hidingAssistantAddress(text, "@bot:other"))
        assertEquals("请问 @bot", message.hidingAssistantAddress("请问 @bot", bot))
        assertEquals(text, message.body)
    }

    @Test fun groupReceiptsKeepOriginalMembersAndWaitForFirstAgentActivity() {
        val outgoing = root.copy(content = JsonObject(content + ("msgtype" to JsonPrimitive("m.text"))))
        val joined = room.copy(members = room.members + ("@new:b" to "新成员"))
            .ingest(listOf(outgoing, ack("read", sender = user), ack("read", sender = "@new:b")))
        val readers = joined.readMembers(joined.messages.first(), agents, includeUnconfirmed = true)
        assertEquals(mapOf(user to true, bot to false, "@old:a" to false), readers.associate { it.id to it.read })
        assertNull(joined.awaitingAssistantReply(joined.messages, outgoing.sender, agents))
        val acknowledged = joined.ingest(listOf(ack("read")))
        assertEquals(outgoing.event_id, acknowledged.awaitingAssistantReply(acknowledged.messages, outgoing.sender, agents)?.id)
        val reply = MatrixEvent("m.room.message",buildJsonObject {
            put("msgtype","m.notice")
            putJsonObject("org.agentteams.run") {
                put("version","1")
                putJsonArray("blocks") { addJsonObject { put("type","text"); put("text","首段") } }
            }
        },"preview",bot,20)
        val started = acknowledged.ingest(listOf(reply))
        assertNull(started.awaitingAssistantReply(started.messages, outgoing.sender, agents))
    }

    @Test fun foldedReceiptEndsWaitingOnlyForItsOwnTurnAndAgent() {
        val outgoing = root.copy(content = JsonObject(content + ("msgtype" to JsonPrimitive("m.text"))))
        val acknowledged = room.ingest(listOf(outgoing, ack("read")))
        fun notice(run: String, sender: String) = MatrixEvent("m.room.message", buildJsonObject {
            putJsonObject("com.agentteams.execution") { put("run_id", run); put("status", "stopped") }
        }, run + sender, sender, 20)
        val displayed = acknowledged.messages
        val unrelated = acknowledged.ingest(listOf(notice("old", bot), notice("root", user)))
        assertEquals("root", unrelated.awaitingAssistantReply(displayed, root.sender, agents)?.id)
        val active = unrelated.ingest(listOf(MatrixEvent("m.room.message", buildJsonObject {
            putJsonObject("com.agentteams.execution") { put("run_id", "root"); put("status", "running") }
        }, "running", bot, 21)))
        assertNull(active.awaitingAssistantReply(displayed, root.sender, agents))
        val progress = acknowledged.ingest(listOf(MatrixEvent("m.room.message", buildJsonObject {
            put("msgtype", "m.notice"); put("org.agentteams.run_id", "qwenpaw:turn")
        }, "progress", bot, 21)))
        assertNull(progress.awaitingAssistantReply(progress.messages, root.sender, agents))
        val stopped = unrelated.ingest(listOf(notice("root", bot)))
        assertNull(stopped.awaitingAssistantReply(displayed, root.sender, agents))
    }

    @Test fun lazySyncMembershipIsNotACompleteSnapshot() {
        val fields = buildJsonObject { put("body", "hello") }
        assertSame(fields, room.copy(fullMembership = false).withAudience(fields, agents, emptySet()))
        assertEquals(4, (content.obj(READ_AUDIENCE)?.get("members") as JsonArray).size)
        val state = MatrixState(rooms = mapOf("r" to room))
        val gap = SyncResponse("n", SyncResponse.Rooms(join = mapOf(
            "r" to SyncResponse.JoinedRoom(timeline = SyncResponse.Timeline(limited = true)))))
        assertFalse(state.apply(gap).rooms.getValue("r").fullMembership)
    }

    @Test fun ambiguousNamesDoNotKeepOnlyTheFirstMention() {
        val members = room.members + ("@other:b" to "Sam")
        val body = buildJsonObject { put("body", "@bot @Sam hi") }
        val event = root.copy(content = room.copy(members = members).withAudience(body, agents, setOf(user, "@other:b")))
        val snapshot = room.ingest(listOf(event, ack("read")))
        assertEquals(setOf(user, bot, "@other:b"), snapshot.readMembers(snapshot.messages.single(), agents).map { it.id }.toSet())
    }

    @Test fun capturedAudienceExcludesNewJoinsAndUnsupportedAgentsAndSurvivesEdits() {
        val other = "@new:b"
        val history = room.copy(members = mapOf(other to "New")).ingest(listOf(
            root, ack("read"), ack("received"), ack("read", sender = other)))
        val readers = history.readMembers(history.messages.single(), agents)
        assertEquals(listOf(user, bot), readers.map { it.id })
        assertEquals(listOf(false, true), readers.map { it.read })
        val edit = MatrixEvent("m.room.message", buildJsonObject {
            putJsonObject("m.relates_to") { put("rel_type", "m.replace"); put("event_id", "root") }
            putJsonObject("m.new_content") { put("body", "new") }
        }, "edit", root.sender, 11)
        val updated = history.ingest(listOf(edit, ack("received", "edit")))
        assertTrue(updated.readMembers(updated.messages.single(), agents).none { it.read })
        assertTrue(updated.ingest(listOf(ack("read", "edit"))).readMembers(updated.messages.single(), agents).last().read)
        assertFalse(updated.readBy(updated.messages.single(), agents))
        assertSame(edit.content, room.withAudience(edit.content, agents, emptySet()))
        val stop = ChatExecution("turn", bot, "running", group = true).control("stop", "txn")
        assertSame(stop, room.withAudience(stop, agents, emptySet()))
    }

    @Test fun explicitMentionsOverrideTextAndLegacyNamesMustBeUnambiguous() {
        fun readers(body: String, mentions: JsonObject? = null): List<String> {
            val original = root.copy(content = buildJsonObject {
                put("body", body); put(READ_AUDIENCE, content.getValue(READ_AUDIENCE))
                if (mentions != null) put("m.mentions", mentions)
            })
            val snapshot = room.ingest(listOf(original, ack("read")))
            return snapshot.readMembers(snapshot.messages.single(), agents).map { it.id }
        }
        assertEquals(listOf(bot), readers("@Tester hi"))
        assertEquals(listOf(user), readers("@sam:b hi"))
        assertEquals(listOf(user, bot), readers("@sam @unknown hi"))
        assertEquals(listOf(user, bot), readers("@sam @room hi"))
        assertEquals(listOf(user, bot), readers("@sam hi", buildJsonObject { putJsonArray("user_ids") {} }))
        assertEquals(listOf(bot), readers("@sam hi", buildJsonObject { putJsonArray("user_ids") { add(bot) } }))
    }

    @Test fun otherThreadsAndReceiptWallTimeDoNotProveRead() {
        fun seen(thread: String?, event: String) = MatrixEvent("m.receipt", buildJsonObject {
            putJsonObject(event) { putJsonObject("m.read") { putJsonObject(user) {
                if (thread != null) put("thread_id", thread)
                put("ts", 99999)
            } } }
        })
        val reply = root.copy(content = JsonObject(content + ("m.relates_to" to buildJsonObject {
            put("rel_type", "m.thread"); put("event_id", "topic")
        })))
        val snapshot = room.ingest(listOf(reply, root.copy(event_id = "older", origin_server_ts = 5),
            root.copy(event_id = "later", origin_server_ts = 12), seen("different", "later"), seen(null, "older")))
        val message = snapshot.messages.first { it.id == "root" }
        assertFalse(snapshot.readBy(message, agents))
        assertTrue(snapshot.ingest(listOf(seen(null, "later"))).readBy(message, agents))
        val resolved = snapshot.ingest(listOf(seen("topic", "root"), seen("main", "older")))
        assertTrue(resolved.readBy(message, agents))
        assertTrue(resolved.readMembers(message, agents).single().read)
    }
}
