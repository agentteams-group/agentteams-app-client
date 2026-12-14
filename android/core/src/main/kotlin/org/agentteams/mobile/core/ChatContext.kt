package org.agentteams.mobile.core

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*

enum class ContextAction(val path: String) { Compact("compact"), Cancel("cancel") }
enum class ContextBand { Green, Yellow, Orange, Red }

@Serializable data class ChatContextUsage(
    val status: String,
    val used_tokens: Long? = null,
    val window_tokens: Long? = null,
    val read_only: Boolean = false,
) {
    val pending get() = status == "queued" || status == "compacting"
    val canOptimize get() = !read_only && status in setOf("ready", "busy", "failed")
    val fraction: Double? get() {
        if (used_tokens == null || used_tokens < 0 || window_tokens == null || window_tokens <= 0) return null
        return (used_tokens.toDouble() / window_tokens).coerceAtMost(1.0)
    }
    val band: ContextBand? get() {
        val usage = fraction ?: return null
        return when {
            usage < .5 -> ContextBand.Green
            usage < .65 -> ContextBand.Yellow
            usage < .8 -> ContextBand.Orange
            else -> ContextBand.Red
        }
    }
}

suspend fun ApiClient.chatContext(session: AccountSession, room: String, agent: String,
                                  action: ContextAction? = null): ChatContextUsage {
    val ids = mapOf("room_id" to room, "agent_id" to agent)
    val path = listOf("api", "v1", "chat", "context") + listOfNotNull(action?.path)
    return json.decodeFromString(request(ServerAddress(session.controller), path, session.accessToken,
        method = if (action == null) "GET" else "POST", query = if (action == null) ids else emptyMap(),
        body = action?.let { JsonObject(ids.mapValues { JsonPrimitive(it.value) }) }, noStore = true))
}
