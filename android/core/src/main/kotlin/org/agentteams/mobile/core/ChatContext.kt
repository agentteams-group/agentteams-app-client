package org.agentteams.mobile.core

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*
import java.math.RoundingMode
import java.text.NumberFormat
import java.util.Locale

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
        if (status == "unsupported" || used_tokens == null || used_tokens < 0 || window_tokens == null || window_tokens <= 0) return null
        return used_tokens.toDouble() / window_tokens
    }
    val summary: String? get() {
        val usage = fraction ?: return null
        val used = used_tokens ?: return null
        val window = window_tokens ?: return null
        fun count(tokens: Long): String = when {
            tokens >= 1_000_000 -> NumberFormat.getNumberInstance(Locale.US).apply {
                maximumFractionDigits = 2
                roundingMode = RoundingMode.HALF_UP
            }.format(tokens / 1_000_000.0) + "M"
            tokens >= 1_000 -> NumberFormat.getNumberInstance(Locale.US).apply {
                maximumFractionDigits = 1
                roundingMode = RoundingMode.HALF_UP
            }.format(tokens / 1_000.0) + "K"
            else -> tokens.toString()
        }
        val percent = if (usage > 0 && usage < 0.001) "<0.1%" else
            NumberFormat.getPercentInstance(Locale.US).apply {
                maximumFractionDigits = 1
                roundingMode = RoundingMode.HALF_UP
            }.format(usage)
        return "${count(used)} / ${count(window)} · $percent"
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

@Serializable data class RoomUsage(val input: Long, val output: Long, val cached: Long, val turns: Long, val updated: Long,
    val workers: Map<String,Long> = emptyMap()) {
    data class Share(val name: String, val tokens: Long, val fraction: Double, val index: Int)
    val hitRate get() = if (input > 0) cached.toDouble() / input else null
    val shares: List<Share> get() {
        if (workers.isEmpty()) return emptyList()
        var remaining = total
        val result = mutableListOf<Share>()
        workers.toSortedMap().entries.forEachIndexed { index, (name, tokens) ->
            if (tokens <= 0 || tokens > remaining) return emptyList()
            remaining -= tokens
            result += Share(name, tokens, tokens.toDouble() / total, index)
        }
        if (remaining > 0) result += Share("未归属", remaining, remaining.toDouble() / total, -1)
        return result.sortedByDescending { it.tokens }
    }
    companion object {
        fun refreshDelayMillis(failures: Int): Long? = when {
            failures >= 3 -> null
            failures == 0 -> 10_000L
            else -> 30_000L
        }
    }
    init {
        require(input in 0..Long.MAX_VALUE/2 && output in 0..Long.MAX_VALUE/2 && cached in 0..input && turns >= 0 && updated in 1..8_640_000_000_000L)
    }
    val total get() = input + output
    val summary get() = when {
        total >= 1_000_000 -> String.format(Locale.US, "%.1fM", total / 1e6)
        total >= 1_000 -> String.format(Locale.US, "%.1fK", total / 1e3)
        else -> total.toString()
    }
}

suspend fun ApiClient.roomUsage(s: AccountSession, room: String): RoomUsage =
    json.decodeFromString(request(ServerAddress(s.controller), listOf("api","v1","chat","usage"),
        s.accessToken, query = mapOf("room_id" to room), noStore = true))
