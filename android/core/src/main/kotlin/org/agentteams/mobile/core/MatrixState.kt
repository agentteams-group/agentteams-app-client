package org.agentteams.mobile.core

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*

@Serializable data class MatrixEvent(
    val type: String,
    val content: JsonObject = JsonObject(emptyMap()),
    val event_id: String = "", val sender: String = "", val origin_server_ts: Long = 0,
    val unsigned: JsonObject? = null,
    val state_key: String? = null, val redacts: String = "", val room_id: String = "",
) {
    internal val isRedacted get() = unsigned?.obj("redacted_because") != null
    val groupSteer get() = type == GROUP_CONTROL_EVENT && content["version"] == JsonPrimitive(1) && content.text("action") == "steer"
    val replacementId: String? get() = content.obj("m.relates_to")?.let {
        if (it.text("rel_type") == "m.replace") it.text("event_id") else null
    }
}
data class MessageTopic(val root: String, val messages: List<ChatMessage>)

// Harness replies can quote a native thread message without repeating m.thread.
fun List<ChatMessage>.topic(anchor: String): MessageTopic {
    val byEvent = buildMap {
        for (message in this@topic) {
            put(message.id, message)
            put(message.revisionId, message)
            for (id in message.sourceIds) put(id, message)
        }
    }
    fun parent(message: ChatMessage): String? {
        val thread = message.threadId
        if (thread != null) return byEvent[thread]?.id ?: thread
        return byEvent[message.replyId]?.id
    }
    val ids = mutableSetOf<String>()
    var root = byEvent[anchor]?.id ?: anchor
    while (ids.add(root)) root = byEvent[root]?.let(::parent) ?: break
    val children = groupBy(::parent)
    val pending = ArrayDeque(ids)
    while (pending.isNotEmpty()) {
        for (child in children[pending.removeFirst()].orEmpty()) {
            if (ids.add(child.id)) pending.addLast(child.id)
        }
    }
    val rows = listOfNotNull(byEvent[root]) + filter { it.id != root && it.id in ids }
    return MessageTopic(root, rows)
}

@Serializable data class EventBatch(val events: List<MatrixEvent> = emptyList())
@Serializable data class SyncResponse(
    val next_batch: String, val rooms: Rooms = Rooms(), val account_data: EventBatch = EventBatch(),
) {
    fun avatarChanged(user: String, current: String?): Boolean {
        fun changed(event: MatrixEvent) = event.type == "m.room.member" && event.state_key == user &&
            event.content.text("membership") == "join" && event.content.text("avatar_url") != current
        return rooms.join.values.any { it.state.events.any(::changed) || it.timeline.events.any(::changed) }
    }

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
data class RoomSearchPage(val events: List<MatrixEvent>, val nextBatch: String?)
private val replyFallback = Regex("""^(?:> [^\r\n]*\r?\n)+\r?\n""")

private val modelHealthPattern = Regex("""AgentTeams Harness model check failed \(([a-z_]+)\)\. Check the Harness model configuration and gateway connectivity\. Diagnostic status: model-health\.json\.""")

fun ChatMessage.recentForReading(now: Long): Boolean =
    now - maxOf(timestamp, editedAt ?: timestamp) < 60_000L

data class ChatMessage(val id: String, val sender: String, val timestamp: Long, val body: String, val content: JsonObject,
    val sourceIds: Set<String> = emptySet(), val stopped: Boolean = false,
    val revisionId: String = id, val relation: JsonObject? = content.obj("m.relates_to"), val ended: Boolean = false,
    val relatedFiles: List<ChatMessage> = emptyList(),
    val editedAt: Long? = null,
    val executionNotice: JsonObject? = content.obj("com.agentteams.execution"),
    val previewId: String? = null,
    val decisionActivity: List<ChatMessage> = emptyList(),
    val runProcess: ChatMessage? = null,
    val completed: Boolean = false,
    val continuedToolActive: Boolean = false,
    internal val replacesQwenPlaceholder: Boolean = false,
) {
    // View-only attachment descriptors. The room still has exactly one Matrix event.
    val imageAlbum: List<ChatMessage> by lazy {
        val album = content.obj("com.agentteams.image_album") ?: return@lazy emptyList()
        val images = album["images"] as? JsonArray ?: return@lazy emptyList()
        if (content.text("msgtype") != "m.image" || attachment == null ||
            album["version"] != JsonPrimitive(1) || images.size !in 2..20) return@lazy emptyList()
        val media = Regex("mxc://[A-Za-z0-9.:-]+/[A-Za-z0-9_-]+")
        images.mapIndexed { index, row ->
            val image = row as? JsonObject ?: return@lazy emptyList()
            val name = image.text("filename") ?: return@lazy emptyList()
            val uri = image.text("url") ?: return@lazy emptyList()
            if (!media.matches(uri) || index == 0 && uri != attachment ||
                name.isBlank() || name in setOf(".", "..") || name.any { it == '/' || it == '\\' || it.isISOControl() })
                return@lazy emptyList()
            ChatMessage(id + "/album/" + index, sender, timestamp, image.text("caption").orEmpty(), buildJsonObject {
                put("msgtype", "m.image")
                put("url", uri)
                put("filename", name)
                image.obj("info")?.let { put("info", it) }
            })
        }
    }
    val fileRefs by lazy { content.fileReferences(body) }
    val displayBody get() = withoutQuote(body).withoutReferenceSuffix(fileRefs)
    fun withoutQuote(text: String) = if (replyId != null && text.startsWith("> <@"))
        text.replaceFirst(replyFallback, "") else text
    fun quoteId(agent: Boolean): String? {
        if (relation?.get("is_falling_back") == JsonPrimitive(true) || relation?.text("rel_type") == "m.replace") return null
        val automatic = !runId.isNullOrBlank() || content.text("org.agentteams.reply_txn")?.startsWith("matrix-reply:") == true
        return replyId.takeUnless { agent && automatic && threadId == null && !body.startsWith("> <@") &&
            content.text("formatted_body")?.startsWith("<mx-reply>") != true }
    }
    val runId: String? = content.obj("org.agentteams.run")?.text("run_id") ?: content.text("org.agentteams.run_id")
    val blocks: List<JsonObject> = content.obj("org.agentteams.run")?.let { run ->
        val legacy = when (run["version"]) {
            null, JsonNull, JsonPrimitive("0") -> true
            JsonPrimitive("1") -> false
            else -> return@let null
        }
        (run["blocks"] as? JsonArray)?.mapNotNull { raw ->
            val block = raw as? JsonObject ?: return@mapNotNull null
            if (block.text("type") != "review.report") return@mapNotNull block
            // Dashboard reads legacy reports from payload, but v1 fields belong to the block itself.
            val report = if (legacy) block.obj("payload") ?: return@mapNotNull null else block
            if (report.reviewIssues.isEmpty()) return@mapNotNull null
            if (!legacy && "payload" in block) JsonObject(block - "payload") else block
        }
    }.orEmpty()
    fun containsEvent(event: String) = event == id || event == revisionId || event in sourceIds
    val modelHealthTitle: String? get() {
        if (content.text("msgtype") != "m.notice" || content.containsKey("org.agentteams.run") ||
            content["org.agentteams.progress_only"] == JsonPrimitive(true)) return null
        val reason = modelHealthPattern.matchEntire(body.trim())?.groupValues?.get(1) ?: return null
        return if (reason == "upstream_unavailable") "模型连接检查失败" else "模型健康检查失败"
    }
    val assistantWake: Boolean get() {
        if (content.text("msgtype") != "m.notice" || sender.isBlank()) return false
        val meta = content.obj("org.agentteams.coordination")?.obj("channel_meta") ?: return false
        return meta.text("sender_id") == sender && meta.text("agent_matrix_user_id") == sender &&
            meta.obj("teamharness_coordination")?.text("kind") == "assistant_digest"
    }
    fun isReminderFor(user: String): Boolean {
        val marker = content.obj("org.agentteams.assistant_reminder")
        return sender.isNotEmpty() && sender != user && marker?.text("recipient") == user &&
            marker.text("title") != null && body.isNotBlank()
    }
    val isReminder get() = content.obj("org.agentteams.assistant_reminder") != null
    val replyId get() = relation?.obj("m.in_reply_to")?.text("event_id")
    internal val decisionTarget get() = replyId?.takeIf { it.isNotBlank() }
        ?: relation?.takeIf { it.text("rel_type") == "m.reference" }?.text("event_id")?.takeIf { it.isNotBlank() }
    val attachmentTarget get() = when (relation?.text("rel_type")) {
        "com.agentteams.attachment", "org.agentteams.attachment" -> relation.text("event_id")
        else -> null
    }
    val threadId get() = relation?.takeIf { it.text("rel_type") == "m.thread" }?.text("event_id")
    val streaming get() = !stopped && !ended && (content["org.matrix.msc4357.live"]?.let { it != JsonNull } == true ||
        listOf("org.agentteams.streaming", "m.streaming", "streaming").any { content[it] == JsonPrimitive(true) } ||
        (content.text("org.agentteams.status") ?: content.text("status")) in setOf("streaming", "in_progress"))
}
// Receipt, unread and membership-only updates can reuse the same event projection.
data class RoomTimeline(val events: Map<String, MatrixEvent> = emptyMap(), private val priorRedactions: Set<String> = emptySet(), private val roomId: String = "") {
    internal val redacted by lazy {
        buildSet {
            addAll(priorRedactions)
            for (event in events.values) {
                if (event.isRedacted) add(event.event_id)
                if (event.type == "m.room.redaction") {
                    event.redacts.ifEmpty { event.content.text("redacts").orEmpty() }.takeIf { it.isNotEmpty() }?.let(::add)
                }
            }
        }
    }
    // A limited sync drops old content, but a later history page must not revive a redacted event.
    internal fun afterGap() = RoomTimeline(priorRedactions = redacted, roomId = roomId)
    internal val edits by lazy {
        events.values.filter { it.type == "m.room.message" && it.replacementId != null && it.event_id !in redacted &&
            it.content.obj("m.new_content") != null }
            .groupBy { requireNotNull(it.replacementId) }
    }
    val missingRoots by lazy { edits.keys - events.keys - redacted }
    private fun project(event: MatrixEvent): ChatMessage {
        val revisions = if (event.groupSteer) emptyList() else edits[event.event_id].orEmpty().filter { it.sender == event.sender }
        val edited = revisions.maxWithOrNull(compareBy<MatrixEvent> { it.origin_server_ts }.thenBy { it.event_id })
        val content = edited?.content?.obj("m.new_content") ?: event.content
        return ChatMessage(event.event_id, event.sender, event.origin_server_ts, content.text("body") ?: "", content,
            sourceIds = revisions.map { it.event_id }.toSet(), revisionId = edited?.event_id ?: event.event_id, relation = event.content.obj("m.relates_to"),
            editedAt = edited?.origin_server_ts,
            replacesQwenPlaceholder = edited != null && event.content.text("msgtype") == "m.notice" &&
                event.content["org.agentteams.progress_only"] == JsonPrimitive(true) &&
                event.content.text("org.agentteams.run_id")?.let {
                    it.startsWith("qwenpaw:") && it == content.text("org.agentteams.run_id")
                } == true,
            // Execution capabilities belong to the original Matrix notice, never an edited body or a group control.
            executionNotice = if (event.type == "m.room.message") event.content.obj("com.agentteams.execution") else null)
    }
    private var projected = lazy {
        events.values.filter { (it.type == "m.room.message" || it.groupSteer) && it.replacementId == null && it.event_id !in redacted }
            .map(::project).sortedWith(compareBy<ChatMessage> { it.timestamp }.thenBy { it.id })
    }
    // Keep the raw events for edits and receipts. A wake is not the reminder delivered to the user.
    val messages by lazy {
        val all = projected.value
        val wakes = mutableMapOf<String, String>()
        for (message in all) {
            if (message.assistantWake) wakes["codex:message:$roomId:${message.id}"] = message.sender
        }
        if (wakes.isEmpty()) all else all.filterNot { message ->
            message.assistantWake || (message.content["org.agentteams.progress_only"] == JsonPrimitive(true) &&
                !message.isReminder && wakes[message.runId] == message.sender)
        }
    }

    internal fun updated(merged: Map<String, MatrixEvent>, incoming: List<MatrixEvent>): RoomTimeline {
        val next = copy(events = merged)
        if (!projected.isInitialized()) return next
        // Fresh replacements never change bubble order. Recompute their roots from all valid edits.
        val roots = mutableSetOf<String>()
        for (event in incoming) {
            if (event.event_id.isEmpty() || events[event.event_id] == event) continue
            if (event.type != "m.room.message" || event.event_id in events) return next
            roots += event.replacementId ?: return next
        }
        next.projected = lazyOf(projected.value.map { if (it.id in roots) next.project(merged.getValue(it.id)) else it })
        return next
    }

    val latestRevision: String? by lazy {
        messages.maxWithOrNull(compareBy<ChatMessage> { events[it.revisionId]?.origin_server_ts ?: it.timestamp }
            .thenBy { it.revisionId })?.revisionId
    }

    // Keep only this snapshot's last rendering. The Agent roster determines which stops are authoritative.
    @Volatile private var visible: Pair<Set<String>, List<ChatMessage>>? = null
    fun visibleMessages(agents: Set<String>): List<ChatMessage> {
        visible?.takeIf { it.first == agents }?.let { return it.second }
        val rows = visibleTimeline(messages, agents).filter {
            it.body.isNotBlank() || it.hasFile || it.content.obj("org.agentteams.run") != null ||
                it.content.obj("org.agentteams.approval") != null || it.fileRefs.isNotEmpty()
        }
        visible = agents.toSet() to rows
        return rows
    }

    internal val executions by lazy { messages.filter { it.executionNotice != null } }
    internal val sessionReceipts by lazy {
        events.values.asSequence().filter { it.type == SESSION_RECEIPT && it.event_id !in redacted &&
            it.content["version"] == JsonPrimitive(1) &&
            (it.content.text("status") == "read" || it.content.text("status") == "received") && it.content.obj("m.relates_to")?.text("rel_type") == it.type }
            .groupBy { it.content.obj("m.relates_to")?.text("event_id") }
    }
}

const val HISTORY_PAGE_TARGET = 5

fun ChatMessage.readableHistoryItem(): Boolean {
    if (hasFile || fileRefs.isNotEmpty() || content.obj("org.agentteams.approval") != null) return true
    if (blocks.isNotEmpty()) return blocks.any { block ->
        when (block.text("type")) {
            "text" -> (block.text("text") ?: body).isNotBlank()
            "confirmation", "review.report", "image", "file" -> true
            "card" -> block.obj("payload")?.let { it.text("type") != "tool_call" && it.text("tool_name") == null } ?: true
            else -> false
        }
    }
    return executionNotice == null && content["org.agentteams.progress_only"] != JsonPrimitive(true) && body.isNotBlank()
}

data class StopRequest(val id: String, val rejection: String?)

// A direct Worker already receives the structured mention. Leave empty captions
// empty so sendFile uses the original filename as the Matrix message body.
fun addressedBody(text: String, target: String?, directWorker: String?, hasAttachment: Boolean): String {
    if (target == null || (hasAttachment && target == directWorker)) return text
    return "@${target.removePrefix("@").substringBefore(':')} $text"
}

fun ChatRoom.workerRecipient(user: String, workers: List<Assistant>): String? {
    if (id.isBlank() || user.isBlank() || members.size != 2 || user !in members) return null
    return workers.singleOrNull { it.roomID == id }?.matrixUserID
        ?.takeIf { it.startsWith("@") && it != user && it in members }
}

data class ChatRoom(
    val id: String, val name: String = id, val members: Map<String, String> = emptyMap(),
    val encrypted: Boolean = false, val unread: Int = 0, val highlights: Int = 0,
    val receipts: Map<String, String> = emptyMap(), val fullyRead: String? = null,
    val previousBatch: String? = null, val timeline: RoomTimeline = RoomTimeline(roomId = id),
    val powerLevels: JsonObject? = null, val fullMembership: Boolean = false,
    val threadReceipts: Map<Pair<String, String>, String> = emptyMap(),
    val historyCursors: Map<String, String> = emptyMap(), val historyExhausted: Boolean = false,
    val memberAvatars: Map<String, String> = emptyMap(),
    val pendingHistory: MessageHistory? = null,
    val detachedRoots: Set<String> = emptySet(),
    val typingUntil: Map<String, Long> = emptyMap(),
) {
    val events get() = timeline.events

    fun canSend(user: String, type: String = "m.room.message"): Boolean {
        val levels = powerLevels ?: return true
        fun JsonObject.level(key: String) = (get(key) as? JsonPrimitive)?.longOrNull
        val power = levels.obj("users")?.level(user) ?: levels.level("users_default") ?: 0L
        val required = levels.obj("events")?.level(type) ?: levels.level("events_default") ?: 0L
        return power >= required
    }

    fun displayingTeami(managerID: String?): ChatRoom {
        if (managerID == null || managerID !in members || members[managerID] == "Teami") return this
        return copy(members = members + (managerID to "Teami"))
    }

    fun withHistory(from: String, page: MessagePage): ChatRoom {
        if (from != previousBatch) return this
        val merged = events.toMutableMap()
        val detached = detachedRoots.toMutableSet()
        for (event in page.chunk) {
            if (event.room_id.isNotEmpty() && event.room_id != id) continue
            detached.remove(event.event_id)
            if (event.event_id.isNotEmpty() && (event.isRedacted || event.event_id !in merged)) merged[event.event_id] = event
        }
        val previous = page.end.takeIf { page.chunk.isNotEmpty() && it != from }
        val next = copy(timeline = timeline.copy(events = merged), detachedRoots = detached, previousBatch = previous,
            historyCursors = rememberCursor(from, page.chunk), historyExhausted = previous == null)
        val pending = pendingHistory ?: return next
        // Only a contiguous timeline page can close the gap, never a standalone /event.
        return when {
            encrypted -> next.copy(pendingHistory = null)
            pending.overlaps(page.chunk) -> next.restoreHistory(pending, page.chunk)
            previous == null || next.messages.size >= MESSAGE_HISTORY_LIMIT -> next.copy(pendingHistory = null)
            else -> next
        }
    }

    internal fun rememberCursor(cursor: String?, chunk: List<MatrixEvent>): Map<String, String> {
        if (cursor == null) return historyCursors
        val first = chunk.firstOrNull { it.type == "m.room.message" && it.replacementId == null && it.event_id.isNotEmpty() }
        return if (first == null) historyCursors else historyCursors + (first.event_id to cursor)
    }

    fun ingest(incoming: List<MatrixEvent>): ChatRoom {
        var title = name
        var encryption = encrypted
        var levels = powerLevels
        val readers = receipts.toMutableMap()
        val threads = threadReceipts.toMutableMap()
        var marker = fullyRead
        val people = members.toMutableMap()
        val avatars = memberAvatars.toMutableMap()
        var changed: MutableMap<String, MatrixEvent>? = null
        incoming.forEach { event ->
            if (event.room_id.isNotEmpty() && event.room_id != id) return@forEach
            when (event.type) {
                "m.fully_read" -> marker = event.content.text("event_id")
                "m.receipt" -> event.content.forEach { (id, value) ->
                    (value as? JsonObject)?.obj("m.read")?.forEach { (user, info) ->
                        val thread = (info as? JsonObject)?.text("thread_id")
                        if (thread.isNullOrBlank()) readers[user] = id else threads[user to thread] = id
                    }
                }
                "m.room.name" -> title = event.content.text("name") ?: title
                "m.room.encryption", "m.room.encrypted" -> encryption = true
                "m.room.power_levels" -> if (event.state_key == "") levels = event.content
                "m.room.member" -> event.state_key?.let { user ->
                    avatars.remove(user)
                    if (event.content.text("membership") == "join") {
                        people[user] = event.content.text("displayname") ?: user
                        event.content.text("avatar_url")?.takeIf { it.startsWith("mxc://") }?.let { avatars[user] = it }
                    } else people.remove(user)
                }
            }
            val existing = (changed ?: events)[event.event_id]
            if (event.event_id.isNotEmpty() && existing != event && existing?.isRedacted != true) {
                val updates = changed ?: events.toMutableMap().also { changed = it }
                updates[event.event_id] = event
            }
        }
        return copy(powerLevels = levels, receipts = readers, threadReceipts = threads, fullyRead = marker, name = title, encrypted = encryption, members = people, memberAvatars = avatars,
            detachedRoots = if (detachedRoots.isEmpty()) detachedRoots else detachedRoots - incoming.filter { it.room_id.isEmpty() || it.room_id == id }.map { it.event_id }.toSet(),
            timeline = changed?.let { timeline.updated(it, incoming) } ?: timeline)
    }
    private val redacted get() = timeline.redacted
    val missingRoots get() = timeline.missingRoots
    val messages get() = timeline.messages
    val latestRevision get() = timeline.latestRevision

    fun withRoot(event: MatrixEvent): ChatRoom {
        if (event.event_id !in missingRoots || event.type != "m.room.message" || event.replacementId != null ||
            event.room_id.isNotEmpty() && event.room_id != id ||
            timeline.edits[event.event_id].orEmpty().none { it.sender == event.sender }) return this
        return copy(timeline = timeline.copy(events = events + (event.event_id to event)), detachedRoots = detachedRoots + event.event_id)
    }

    fun searchResults(term: String, hits: List<MatrixEvent>): List<ChatMessage> {
        // The search index includes intermediate replacements even after sync has compacted them.
        val results = messages.associateByTo(mutableMapOf()) { it.id }
        for (event in hits) {
            if (event.room_id.isNotEmpty() && event.room_id != id) continue
            val target = event.replacementId ?: event.event_id
            if (event.isRedacted || target in results || target in events || target in redacted || event.event_id in redacted) continue
            val content = if (event.replacementId == null) event.content else event.content.obj("m.new_content") ?: continue
            results[target] = ChatMessage(target, event.sender, event.origin_server_ts, content.text("body").orEmpty(), content)
        }
        return results.values.filter { !it.assistantWake && it.body.contains(term, ignoreCase = true) && it.executionNotice == null }
            .sortedByDescending { it.timestamp }
    }

    val lastContent: ChatMessage? by lazy {
        if (encrypted) null else messages.lastOrNull { message ->
            message.body.isNotBlank() && message.executionNotice == null && !message.silentRunEnd &&
                (message.isReminder || message.content["org.agentteams.progress_only"] != JsonPrimitive(true) ||
                    message.blocks.any { it.text("type") == "text" }) &&
                (message.blocks.isEmpty() || message.blocks.any { it.text("type") !in setOf("tool_call", "thinking") })
        }
    }

    private fun unreadMessages(): List<ChatMessage> {
        if (unread <= 0 && highlights <= 0) return emptyList()
        // An edit moves the read marker in event time without moving its original bubble.
        val marker = events[fullyRead] ?: return messages.takeLast(maxOf(unread, highlights))
        return messages.filter { message ->
            val time = events[message.revisionId]?.origin_server_ts ?: message.timestamp
            time > marker.origin_server_ts || time == marker.origin_server_ts && message.revisionId > marker.event_id
        }
    }

    fun reminders(user: String) = unreadMessages().filter { it.isReminderFor(user) }

    private fun mentionBoundary(user: String) = listOfNotNull(events[fullyRead], events[receipts[user]])
        .maxByOrNull { it.origin_server_ts }

    fun unreadMentions(user: String): List<ChatMessage> {
        if (highlights <= 0 || user.isBlank()) return emptyList()
        val boundary = mentionBoundary(user)
        return messages.filter { message ->
            val time = events[message.revisionId]?.origin_server_ts ?: message.timestamp
            (boundary == null || time > boundary.origin_server_ts) &&
                message.sender.isNotBlank() && message.sender != user && JsonPrimitive(user) in
                (message.content.obj("m.mentions")?.get("user_ids") as? JsonArray).orEmpty()
        }
    }

    fun mentionCount(user: String): Int {
        if (highlights <= 0 || user.isBlank()) return 0
        if (previousBatch != null && mentionBoundary(user) == null) return highlights
        return minOf(highlights, unreadMentions(user).size)
    }

    fun lastMention(user: String) = unreadMentions(user).lastOrNull()?.id

    fun receiptThrough(event: String): String? {
        val target = events[event] ?: return null
        if (target.content.obj("m.relates_to")?.text("rel_type") != "m.thread") return event
        return messages.filter { it.threadId == null && (it.editedAt ?: it.timestamp) <= target.origin_server_ts }
            .maxByOrNull { it.editedAt ?: it.timestamp }?.revisionId
    }

    fun afterRead(user: String, event: String, mention: Boolean): ChatRoom {
        if (event == latestRevision) return copy(fullyRead = event, unread = 0, highlights = 0)
        if (!mention || unreadMentions(user).none { it.revisionId == event }) return this
        val advanced = copy(fullyRead = event)
        return advanced.copy(highlights = advanced.unreadMentions(user).size)
    }

    fun groupAck(requestId: String, agents: Set<String>): MatrixEvent? {
        val request = events[requestId] ?: return null
        if (request.type != GROUP_CONTROL_EVENT || request.content["version"] != JsonPrimitive(1) ||
            requestId in redacted || request.unsigned?.obj("redacted_because") != null) return null
        val targets = (request.content["targets"] as? JsonArray).orEmpty().filterIsInstance<JsonObject>()
        return events.values.asSequence().filter { ack ->
            ack.type == "com.agentteams.group_control_ack" && ack.event_id !in redacted &&
                ack.unsigned?.obj("redacted_because") == null && ack.sender in agents &&
                ack.content["version"] == JsonPrimitive(1) && ack.content.text("request_event_id") == requestId &&
                !ack.content.text("run_id").isNullOrBlank() &&
                targets.any { it.text("agent_id") == ack.sender && it.text("run_id") == ack.content.text("run_id") }
        }.maxByOrNull { it.origin_server_ts }
    }

    fun latestStop(user: String?, execution: ChatExecution): StopRequest? {
        if (user == null || execution.status != "running") return null
        val request = events.values.asSequence().filter { event ->
            if (event.sender != user || event.event_id in redacted || event.isRedacted || event.replacementId != null) return@filter false
            val target = if (execution.group) {
                if (event.type != GROUP_CONTROL_EVENT || event.content["version"] != JsonPrimitive(1) ||
                    event.content.text("action") != "stop") return@filter false
                (event.content["targets"] as? JsonArray)?.singleOrNull() as? JsonObject
            } else {
                if (event.type != "m.room.message") return@filter false
                event.content.obj("com.agentteams.control")?.takeIf { it.text("action") == "stop" }
            }
            target?.text("agent_id") == execution.agentId && target.text("run_id") == execution.runId
        }.maxByOrNull { it.origin_server_ts } ?: return null
        val ack = if (execution.group) groupAck(request.event_id, setOf(execution.agentId)) else null
        return StopRequest(request.event_id, ack?.takeIf { it.content.text("status") == "rejected" }?.event_id)
    }

    fun readBy(message: ChatMessage, agents: Set<String>): Boolean {
        if (events[message.id]?.content?.obj(READ_AUDIENCE) != null) return readMembers(message, agents).any { it.read }
        val mentioned = message.content.obj("m.mentions")?.get("user_ids") as? JsonArray
        fun addressed(user: String) = user != message.sender && user in members &&
            (mentioned.isNullOrEmpty() || JsonPrimitive(user) in mentioned)
        if (events[message.id]?.groupSteer == true) {
            return groupAck(message.id, agents)?.content?.text("status") == "accepted"
        }
        if (members.keys.any { user -> addressed(user) && user !in agents && hasRead(user, message) }) return true
        return timeline.sessionReceipts[message.revisionId].orEmpty().any {
            it.sender in agents && addressed(it.sender) && it.content.text("status") == "read"
        }
    }

    fun execution(userId: String, assistants: Set<String>): ChatExecution? {
        if (members.size != 2 || userId !in members) return null
        val agent = members.keys.firstOrNull { it != userId && it in assistants } ?: return null
        val phases = mapOf("running" to 0, "stopping" to 1, "stopped" to 2, "completed" to 2, "failed" to 2, "unavailable" to 2)
        val updates = timeline.executions.mapNotNull { message ->
            if (message.sender != agent) return@mapNotNull null
            val data = message.executionNotice ?: return@mapNotNull null
            val run = data.text("run_id")?.takeIf(String::isNotBlank) ?: return@mapNotNull null
            val status = data.text("status")?.takeIf(phases::containsKey) ?: return@mapNotNull null
            val capabilities = (data["capabilities"] as? JsonArray).orEmpty()
            if (JsonPrimitive("stop") !in capabilities || JsonPrimitive("steer") !in capabilities) return@mapNotNull null
            ChatExecution(run, agent, status, media = JsonPrimitive("steer_media") in capabilities,
                messageRunId = data.text("message_run_id"), startedAt = message.timestamp) to message.timestamp
        }
        val starts = updates.filter { it.first.status == "running" }
        val latest = starts.ifEmpty { updates }.maxByOrNull { it.second }?.first ?: return null
        return updates.filter { it.first.runId == latest.runId }
            .maxWithOrNull(compareBy<Pair<ChatExecution, Long>> { phases.getValue(it.first.status) }.thenBy { it.second })
            ?.first?.copy(startedAt = latest.startedAt)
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
            val history = if (joined.timeline.limited) room.pendingHistory ?: room.cachedHistory() else null
            room = if (joined.timeline.limited) room.copy(timeline = room.timeline.afterGap(), detachedRoots = emptySet(), fullMembership = false,
                previousBatch = joined.timeline.prev_batch, historyCursors = emptyMap(), historyExhausted = false)
                else room.copy(previousBatch = if (room.historyExhausted) null else room.previousBatch ?: joined.timeline.prev_batch)
            room = room.copy(historyCursors = room.rememberCursor(joined.timeline.prev_batch, joined.timeline.events.asReversed()))
            room = room.ingest(joined.state.events + joined.timeline.events + joined.ephemeral.events + joined.account_data.events)
            joined.ephemeral.events.lastOrNull { it.type == "m.typing" }?.let { typing ->
                val deadline = System.currentTimeMillis() + 120_000L
                val users = (typing.content["user_ids"] as? JsonArray).orEmpty().mapNotNull {
                    (it as? JsonPrimitive)?.takeIf { id -> id.isString }?.content
                }
                room = room.copy(typingUntil = users.associateWith { deadline })
            }
            if (history != null && !room.encrypted) room = room.restoreHistory(history, joined.timeline.events)
            if (room.encrypted) room = room.copy(pendingHistory = null)
            joined.unread_notifications?.let { room = room.copy(unread = it.notification_count, highlights = it.highlight_count) }
            nextRooms[id] = room; nextInvites.remove(id)
        }
        response.rooms.leave.keys.forEach { nextRooms.remove(it); nextInvites.remove(it) }
        return MatrixState(nextRooms, nextInvites, direct, response.next_batch)
    }
    fun updateRoom(id: String, update: (ChatRoom) -> ChatRoom): MatrixState =
        rooms[id]?.let { copy(rooms = rooms + (id to update(it))) } ?: this
}
