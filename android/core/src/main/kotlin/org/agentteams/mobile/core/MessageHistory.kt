package org.agentteams.mobile.core

import kotlinx.serialization.Serializable

const val MESSAGE_HISTORY_LIMIT = 2000

@Serializable data class MessageHistory(
    val room: String, val latest: String, val events: Map<String, MatrixEvent>,
    val cursors: Map<String, String>, val previous: String?, val exhausted: Boolean,
    val requiresDirectory: Boolean = false,
    val detached: Set<String> = emptySet(),
)

fun ChatRoom.cachedHistory(): MessageHistory? {
    if (encrypted) return null
    val window = messages.takeLast(MESSAGE_HISTORY_LIMIT)
    val latest = window.maxWithOrNull(compareBy<ChatMessage> { it.editedAt ?: it.timestamp }
        .thenBy { it.revisionId })?.revisionId ?: return null
    val ids = window.mapTo(mutableSetOf()) { it.id }
    // Original envelopes retain relations. The effective replacement contains the full run.
    val revisions = window.mapTo(mutableSetOf()) { it.revisionId }
    for (message in window) {
        val receipt = message.executionNotice ?: continue
        val target = receipt.text("message_id") ?: receipt.text("message_run_id") ?: continue
        if (events[target]?.replacementId in ids) revisions.add(target)
    }
    val cursors = historyCursors.filterKeys { it in ids }
    val cut = messages.size > window.size
    val previous = if (cut) window.firstNotNullOfOrNull { cursors[it.id] } ?: return null else previousBatch
    val history = events.filter { (id, event) ->
        id in ids || id in revisions || event.type == "m.room.redaction" || event.isRedacted
    }
    return MessageHistory(id, latest, history, cursors, previous, !cut && historyExhausted, detached = detachedRoots.intersect(ids))
}

internal fun MessageHistory.overlaps(batch: Collection<MatrixEvent>): Boolean = batch.any {
    it.type == "m.room.message" && it.state_key == null && (it.room_id.isEmpty() || it.room_id == room) &&
        it.event_id.isNotEmpty() && it.event_id !in detached && events[it.event_id]?.type == it.type
}

fun ChatRoom.restoreHistory(history: MessageHistory, batch: Collection<MatrixEvent>? = null): ChatRoom {
    if (encrypted || history.room != id) return this
    val contiguous = batch ?: events.values.filterNot { it.event_id in detachedRoots }
    if (!history.overlaps(contiguous)) {
        return if (previousBatch != null && messages.size < MESSAGE_HISTORY_LIMIT) copy(pendingHistory = history)
        else copy(pendingHistory = null)
    }
    // The server copy wins, including newer edits and redactions.
    return copy(pendingHistory = null, timeline = timeline.copy(events = history.events + events),
        detachedRoots = (history.detached + detachedRoots) - contiguous.map { it.event_id }.toSet(),
        historyCursors = history.cursors + historyCursors, previousBatch = history.previous, historyExhausted = history.exhausted)
}

fun ChatRoom.trimHistory(history: MessageHistory): ChatRoom =
    if (messages.size <= MESSAGE_HISTORY_LIMIT) this else copy(
        timeline = timeline.copy(events = history.events), detachedRoots = history.detached, historyCursors = history.cursors,
        previousBatch = history.previous, historyExhausted = history.exhausted,
    )
