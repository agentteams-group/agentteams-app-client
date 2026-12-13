package org.agentteams.mobile.core

import kotlinx.serialization.json.*
import java.time.Instant

private fun JsonObject.traceTime(key: String): Long? =
    text(key)?.let { runCatching { Instant.parse(it).toEpochMilli() }.getOrNull() }

class TraceStep(val data: JsonObject) {
    val start = data.traceTime("startTime")
    val end = data.traceTime("endTime")?.takeIf { start != null && it >= start }
    val elapsed = if (start != null && end != null) end - start else null
    val failure = data.traceFailure()
}

class TraceRow(entry: TaskTraceBundle.Trace) {
    val trace = entry.trace
    val name = trace.text("name")?.takeIf { it.isNotBlank() } ?: entry.task_id ?: "执行链路"
    val steps: List<TraceStep>
    init {
        val seen = mutableSetOf<String>()
        steps = entry.observations.filter { span ->
            val id = span.text("id")
            id.isNullOrBlank() || seen.add(id)
        }.map(::TraceStep).sortedBy { it.start ?: Long.MAX_VALUE }
    }
    val errors = steps.count { it.failure != null && it.failure != "已取消" }
    val start = listOfNotNull(trace.traceTime("timestamp"), steps.firstOrNull()?.start).minOrNull()
    private val last = steps.mapNotNull { it.end ?: it.start }.maxOrNull()
    private val range = if (start == null || last == null) null else last - start
    val duration = range?.takeIf { steps.all { it.end != null } }
    val axis = (range ?: 0L).coerceAtLeast(1L)
}

fun TaskTraceBundle.timeline() = traces.map(::TraceRow).sortedBy { it.start ?: Long.MAX_VALUE }

fun JsonObject.traceField(key: String): String? {
    val metadata = obj("metadata") ?: return null
    fun JsonObject.value() = (get(key) as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotBlank() }
    val direct = metadata.value()
    val nested = metadata.obj("attributes")?.value()
    return if (direct != null && nested != null && direct != nested) null else direct ?: nested
}

fun JsonObject.traceOutputText(): String? {
    val parts = when (text("type")) {
        "TOOL" -> (obj("output")?.get("content") as? JsonArray).orEmpty()
        "GENERATION" -> (get("output") as? JsonArray).orEmpty().flatMap { message ->
            ((message as? JsonObject)?.get("parts") as? JsonArray).orEmpty()
        }
        else -> return null
    }
    return parts.filterIsInstance<JsonObject>().filter { it.text("type") == "text" }
        .mapNotNull { it.text("text") ?: it.text("content") }.joinToString("\n").takeIf { it.isNotBlank() }
}

fun JsonObject.traceFailure(): String? {
    val code = traceField("http.response.status_code")?.toIntOrNull()
    val outcome = traceField("agentteams.outcome")
    return when {
        outcome == "cancelled" -> "已取消"
        code != null && code >= 400 -> "HTTP $code"
        outcome == "error" || text("level") == "ERROR" -> "失败"
        else -> null
    }
}

fun traceTokens(models: List<JsonObject>): String {
    var sum = 0L
    var reported = false
    var complete = true
    for (model in models) {
        fun count(key: String) = (model.obj("usageDetails")?.get(key) as? JsonPrimitive)?.longOrNull
            ?: (model.obj("usage")?.get(key) as? JsonPrimitive)?.longOrNull
        val input = count("input")
        val output = count("output")
        val total = count("total")
        if (total == null && (input == null || output == null)) complete = false
        if (total != null || input != null || output != null) reported = true
        sum += total ?: ((input ?: 0L) + (output ?: 0L))
    }
    return when {
        !reported -> "Token 未上报"
        complete -> "$sum Token"
        else -> "至少 $sum Token · 部分未上报"
    }
}

// Keep each Compose text layout bounded without splitting a surrogate pair.
fun traceChunks(text: String): List<String> = buildList {
    var start = 0
    while (start < text.length) {
        var end = minOf(start + 1024, text.length)
        if (end < text.length) {
            for (i in end - 1 downTo start + 512) if (text[i] == '\n') {
                end = i + 1
                break
            }
            if (text[end - 1].isHighSurrogate()) end--
        }
        add(text.substring(start, end))
        start = end
    }
}
