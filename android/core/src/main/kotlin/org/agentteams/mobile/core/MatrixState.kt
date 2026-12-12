package org.agentteams.mobile.core

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*

@Serializable data class MatrixEvent(
    val type: String,
    val content: JsonObject = JsonObject(emptyMap()),
    val event_id: String = "", val sender: String = "", val origin_server_ts: Long = 0,
    val unsigned: JsonObject? = null,
    val state_key: String = "", val redacts: String = "",
) {
    val replacementId: String? get() = content.obj("m.relates_to")?.let {
        if (it.text("rel_type") == "m.replace") it.text("event_id") else null
    }
}
@Serializable data class EventBatch(val events: List<MatrixEvent> = emptyList())
@Serializable data class SyncResponse(
    val next_batch: String, val rooms: Rooms = Rooms(), val account_data: EventBatch = EventBatch(),
) {
    @Serializable data class Rooms(
        val join: Map<String, JoinedRoom> = emptyMap(), val invite: Map<String, Invite> = emptyMap(),
        val leave: JsonObject = JsonObject(emptyMap()),
    )
    @Serializable data class Invite(val invite_state: EventBatch = EventBatch())
    @Serializable data class JoinedRoom(
        val state: EventBatch = EventBatch(), val timeline: Timeline = Timeline(), val unread_notifications: Unread? = null,
        val ephemeral: EventBatch = EventBatch(), val account_data: EventBatch = EventBatch(),
    )
    @Serializable data class Timeline(val events: List<MatrixEvent> = emptyList(), val prev_batch: String? = null, val limited: Boolean = false)
    @Serializable data class Unread(val notification_count: Int = 0, val highlight_count: Int = 0)
}
@Serializable data class MessagePage(val chunk: List<MatrixEvent> = emptyList(), val end: String? = null, val state: List<MatrixEvent> = emptyList())
data class ChatMessage(val id: String, val sender: String, val timestamp: Long, val body: String, val content: JsonObject,
    val sourceIds: Set<String> = emptySet(), val stopped: Boolean = false,
    val revisionId: String = id, val relation: JsonObject? = content.obj("m.relates_to"),
) {
    fun containsEvent(event: String) = event == id || event == revisionId || event in sourceIds
    val replyId get() = relation?.obj("m.in_reply_to")?.text("event_id")
    val threadId get() = relation?.takeIf { it.text("rel_type") == "m.thread" }?.text("event_id")
    val streaming get() = !stopped && (content["org.matrix.msc4357.live"]?.let { it != JsonNull } == true ||
        listOf("org.agentteams.streaming", "m.streaming", "streaming").any { content[it] == JsonPrimitive(true) } ||
        (content.text("org.agentteams.status") ?: content.text("status")) in setOf("streaming", "in_progress"))
}
data class ChatRoom(
    val id: String, val name: String = id, val members: Map<String, String> = emptyMap(),
    val encrypted: Boolean = false, val unread: Int = 0, val highlights: Int = 0,
    val receipts: Map<String, String> = emptyMap(), val fullyRead: String? = null,
    val previousBatch: String? = null, val events: Map<String, MatrixEvent> = emptyMap(),
) {
    fun withHistory(from: String, page: MessagePage): ChatRoom {
        if (from != previousBatch) return this
        val older = page.chunk.filter { it.event_id.isNotEmpty() }.associateBy { it.event_id }
        return copy(events = older + events, previousBatch = page.end.takeIf { page.chunk.isNotEmpty() && it != from })
    }

    fun ingest(incoming: List<MatrixEvent>): ChatRoom {
        var title = name
        var encryption = encrypted
        val readers = receipts.toMutableMap()
        var marker = fullyRead
        val people = members.toMutableMap()
        val allEvents = events.toMutableMap()
        incoming.forEach { event ->
            when (event.type) {
                "m.fully_read" -> marker = event.content.text("event_id")
                "m.receipt" -> event.content.forEach { (id, value) ->
                    (value as? JsonObject)?.obj("m.read")?.keys?.forEach { readers[it] = id }
                }
                "m.room.name" -> title = event.content.text("name") ?: title
                "m.room.encryption", "m.room.encrypted" -> encryption = true
                "m.room.member" -> if (event.content.text("membership") == "join") {
                    people[event.state_key] = event.content.text("displayname") ?: event.state_key
                } else people.remove(event.state_key)
            }
            if (event.event_id.isNotEmpty()) allEvents[event.event_id] = event
        }
        return copy(receipts = readers, fullyRead = marker, name = title, encrypted = encryption, members = people, events = allEvents)
    }
    val messages: List<ChatMessage> by lazy {
        val redacted = events.values.filter { it.type == "m.room.redaction" }
            .map { it.redacts.ifEmpty { it.content.text("redacts") ?: "" } }.toSet()
        val edits = events.values.filter { it.replacementId != null && it.event_id !in redacted }.groupBy { it.replacementId }
        events.values.filter { it.type == "m.room.message" && it.replacementId == null && it.event_id !in redacted && it.unsigned?.obj("redacted_because") == null }
            .map { event ->
                val revisions = edits[event.event_id].orEmpty().filter { it.sender == event.sender && it.content.obj("m.new_content") != null && it.unsigned?.obj("redacted_because") == null }
                val edited = revisions.maxWithOrNull(compareBy<MatrixEvent> { it.origin_server_ts }.thenBy { it.event_id })
                val content = edited?.content?.obj("m.new_content") ?: event.content
                ChatMessage(event.event_id, event.sender, event.origin_server_ts, content.text("body") ?: "", content,
                    sourceIds = revisions.map { it.event_id }.toSet(), revisionId = edited?.event_id ?: event.event_id, relation = event.content.obj("m.relates_to"))
            }.sortedWith(compareBy<ChatMessage> { it.timestamp }.thenBy { it.id })
    }
    val latestRevision: String? by lazy {
        messages.maxWithOrNull(compareBy<ChatMessage> { events[it.revisionId]?.origin_server_ts ?: it.timestamp }
            .thenBy { it.revisionId })?.revisionId
    }

    private fun unreadMessages(): List<ChatMessage> {
        if (unread <= 0 && highlights <= 0) return emptyList()
        val marker = messages.indexOfLast { fullyRead != null && it.containsEvent(fullyRead) }
        return if (marker >= 0) messages.drop(marker + 1) else messages.takeLast(maxOf(unread, highlights))
    }

    fun reminders(user: String) = unreadMessages().filter { message ->
        val marker = message.content.obj("org.agentteams.assistant_reminder")
        message.sender != user && marker?.text("recipient") == user &&
            marker.text("title") != null && message.body.isNotBlank()
    }

    fun lastMention(user: String) = unreadMessages().lastOrNull { message ->
        message.sender != user && JsonPrimitive(user) in
            (message.content.obj("m.mentions")?.get("user_ids") as? JsonArray).orEmpty()
    }?.id

    fun readBy(message: ChatMessage, agents: Set<String>): Boolean {
        val timestamp = events[message.revisionId]?.origin_server_ts ?: message.timestamp
        if (receipts.any { (user, id) -> user != message.sender && user in members &&
                (events[id]?.origin_server_ts ?: -1) >= timestamp }) return true
        return events.values.any { event ->
            val relation = event.content.obj("m.relates_to")
            event.sender in agents && event.sender in members && event.type == "com.agentteams.session_receipt" &&
                event.content["version"] == JsonPrimitive(1) && event.content.text("status") in setOf("read", "received") &&
                relation?.text("rel_type") == event.type && relation.text("event_id") == message.revisionId
        }
    }

    fun execution(userId: String, assistants: Set<String>): ChatExecution? {
        if (members.size != 2 || userId !in members) return null
        val agent = members.keys.firstOrNull { it != userId && it in assistants } ?: return null
        val phases = mapOf("running" to 0, "stopping" to 1, "stopped" to 2, "completed" to 2, "failed" to 2, "unavailable" to 2)
        val updates = messages.mapNotNull { message ->
            if (message.sender != agent) return@mapNotNull null
            val data = message.content.obj("com.agentteams.execution") ?: return@mapNotNull null
            val run = data.text("run_id")?.takeIf(String::isNotEmpty) ?: return@mapNotNull null
            val status = data.text("status")?.takeIf(phases::containsKey) ?: return@mapNotNull null
            val capabilities = (data["capabilities"] as? JsonArray).orEmpty()
            if (JsonPrimitive("stop") !in capabilities || JsonPrimitive("steer") !in capabilities) return@mapNotNull null
            ChatExecution(run, agent, status, media = JsonPrimitive("steer_media") in capabilities) to message.timestamp
        }
        val starts = updates.filter { it.first.status == "running" }
        val latest = starts.ifEmpty { updates }.maxByOrNull { it.second }?.first ?: return null
        return updates.filter { it.first.runId == latest.runId }
            .maxWithOrNull(compareBy<Pair<ChatExecution, Long>> { phases.getValue(it.first.status) }.thenBy { it.second })?.first
    }
}
data class MatrixState(
    val rooms: Map<String, ChatRoom> = emptyMap(), val invites: Map<String, String> = emptyMap(),
    val directRooms: Map<String, List<String>> = emptyMap(), val nextBatch: String? = null,
) {
    fun apply(response: SyncResponse): MatrixState {
        var direct = directRooms
        response.account_data.events.filter { it.type == "m.direct" }.forEach { event ->
            direct = event.content.mapValues { (_, value) -> (value as? JsonArray).orEmpty().mapNotNull { (it as? JsonPrimitive)?.takeIf { primitive -> primitive.isString }?.content } }
        }
        val nextRooms = rooms.toMutableMap()
        val nextInvites = invites.toMutableMap()
        response.rooms.invite.forEach { (id, invite) ->
            val events = invite.invite_state.events
            val name = events.firstOrNull { it.type == "m.room.name" }?.content?.text("name") ?: id
            val sender = events.firstOrNull { it.content.text("membership") == "invite" }?.sender
            nextInvites[id] = if (sender.isNullOrEmpty()) name else "$name · $sender 邀请"
        }
        response.rooms.join.forEach { (id, joined) ->
            var room = nextRooms[id] ?: ChatRoom(id)
            room = if (joined.timeline.limited) room.copy(events = emptyMap(), previousBatch = joined.timeline.prev_batch)
                else room.copy(previousBatch = room.previousBatch ?: joined.timeline.prev_batch)
            room = room.ingest(joined.state.events + joined.timeline.events + joined.ephemeral.events + joined.account_data.events)
            joined.unread_notifications?.let { room = room.copy(unread = it.notification_count, highlights = it.highlight_count) }
            nextRooms[id] = room; nextInvites.remove(id)
        }
        response.rooms.leave.keys.forEach { nextRooms.remove(it); nextInvites.remove(it) }
        return MatrixState(nextRooms, nextInvites, direct, response.next_batch)
    }
    fun updateRoom(id: String, update: (ChatRoom) -> ChatRoom): MatrixState =
        rooms[id]?.let { copy(rooms = rooms + (id to update(it))) } ?: this
}
