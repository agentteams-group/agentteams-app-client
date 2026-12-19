package org.agentteams.mobile.core

import kotlinx.serialization.Serializable

const val MESSAGE_HISTORY_LIMIT = 2000

@Serializable data class MessageHistory(
    val room: String, val latest: String, val events: Map<String, MatrixEvent>,
    val cursors: Map<String, String>, val previous: String?, val exhausted: Boolean,
    val requiresDirectory: Boolean = false,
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
    return MessageHistory(id, latest, history, cursors, previous, !cut && historyExhausted)
}

fun ChatRoom.restoreHistory(history: MessageHistory): ChatRoom {
    if (encrypted || history.room != id) return this
    if (history.latest !in events) {
        return if (previousBatch != null && messages.size < MESSAGE_HISTORY_LIMIT) copy(pendingHistory = history)
        else copy(pendingHistory = null)
    }
    // The server copy wins, including newer edits and redactions.
    return copy(pendingHistory = null, timeline = timeline.copy(events = history.events + events),
        historyCursors = history.cursors + historyCursors, previousBatch = history.previous, historyExhausted = history.exhausted)
}

fun ChatRoom.trimHistory(history: MessageHistory): ChatRoom =
    if (messages.size <= MESSAGE_HISTORY_LIMIT) this else copy(
        timeline = timeline.copy(events = history.events), historyCursors = history.cursors,
        previousBatch = history.previous, historyExhausted = history.exhausted,
    )
