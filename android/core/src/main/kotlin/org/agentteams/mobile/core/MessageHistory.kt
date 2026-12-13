package org.agentteams.mobile.core

import kotlinx.serialization.Serializable

const val MESSAGE_HISTORY_LIMIT = 1000

@Serializable data class MessageHistory(
    val room: String, val latest: String, val events: Map<String, MatrixEvent>,
    val cursors: Map<String, String>, val previous: String?, val exhausted: Boolean,
    val requiresDirectory: Boolean = false,
)

fun ChatRoom.cachedHistory(): MessageHistory? {
    val latest = latestRevision ?: return null
    if (encrypted) return null
    val window = messages.takeLast(MESSAGE_HISTORY_LIMIT)
    val ids = window.mapTo(mutableSetOf()) { it.id }
    val cursors = historyCursors.filterKeys { it in ids }
    val cut = messages.size > window.size
    val previous = if (cut) window.firstNotNullOfOrNull { cursors[it.id] } ?: return null else previousBatch
    val history = events.filter { (id, event) ->
        (event.replacementId ?: id) in ids || event.type == "m.room.redaction" || event.isRedacted
    }
    return MessageHistory(id, latest, history, cursors, previous, !cut && historyExhausted)
}

fun ChatRoom.restoreHistory(history: MessageHistory): ChatRoom {
    if (encrypted || history.room != id || history.latest !in events) return this
    // The server copy wins, including newer edits and redactions.
    return copy(timeline = timeline.copy(events = history.events + events),
        historyCursors = history.cursors + historyCursors, previousBatch = history.previous, historyExhausted = history.exhausted)
}

fun ChatRoom.trimHistory(history: MessageHistory): ChatRoom =
    if (messages.size <= MESSAGE_HISTORY_LIMIT) this else copy(
        timeline = timeline.copy(events = history.events), historyCursors = history.cursors,
        previousBatch = history.previous, historyExhausted = history.exhausted,
    )
