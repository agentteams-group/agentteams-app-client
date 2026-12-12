package org.agentteams.mobile.core

import kotlinx.serialization.json.*

data class ChatExecution(
    val runId: String, val agentId: String, val status: String,
    val group: Boolean = false, val steer: Boolean = true, val stop: Boolean = true, val media: Boolean = false,
) {
    fun control(action: String, transaction: String = ""): JsonObject = buildJsonObject {
        require((action == "steer" && steer) || (action == "stop" && stop))
        if (group) putJsonObject("com.agentteams.group_control") {
            put("version", 1)
            put("action", action)
            put("transaction_id", transaction.replace("-", ""))
            putJsonArray("targets") { addJsonObject { put("run_id", runId); put("agent_id", agentId) } }
        } else putJsonObject("com.agentteams.control") {
            put("action", action); put("run_id", runId); put("agent_id", agentId)
        }
    }
}

fun ChatRoom.groupExecution(user: String, agents: Set<String>, target: String): ChatExecution? {
    if (user !in members || target !in agents || target !in members) return null
    val ended = mutableSetOf<String>()
    var latest: ChatExecution? = null
    for (message in messages) {
        if (message.sender != target) continue
        val data = message.content.obj("com.agentteams.execution") ?: continue
        val id = data.text("run_id")?.takeIf { it.isNotBlank() } ?: continue
        if (data.text("message_run_id").isNullOrBlank() || JsonPrimitive(user) !in (data["controllers"] as? JsonArray).orEmpty()) continue
        val caps = (data["capabilities"] as? JsonArray).orEmpty()
        val steer = JsonPrimitive("group_steer") in caps
        val stop = JsonPrimitive("group_stop") in caps
        if (!steer && !stop) continue
        when (data.text("status")) {
            "running" -> latest = ChatExecution(id, target, "running", true, steer, stop, JsonPrimitive("group_steer_media") in caps)
            "stopping", "stopped", "failed", "completed", "unavailable" -> ended += id
        }
    }
    return latest?.takeUnless { it.runId in ended }
}

val ChatMessage.runId: String? get() = content.obj("org.agentteams.run")?.text("run_id") ?: content.text("org.agentteams.run_id")
val ChatMessage.blocks: List<JsonObject> get() {
    val run = content.obj("org.agentteams.run") ?: return emptyList()
    if (run.text("version") !in setOf(null, "0", "1")) return emptyList()
    return (run["blocks"] as? JsonArray).orEmpty().mapNotNull { it as? JsonObject }
}

fun visibleTimeline(messages: List<ChatMessage>): List<ChatMessage> {
    val finals = messages.filter { it.runId != null && it.content["org.agentteams.progress_only"] != JsonPrimitive(true) &&
        it.content["org.agentteams.answer_preview"] != JsonPrimitive(true) && it.body.isNotBlank() &&
        it.blocks.none { block -> block.text("type") != "text" } }.map { it.sender to it.runId }.toSet()
    return messages.filterNot { message ->
        val execution = message.content.obj("com.agentteams.execution")
        val preview = message.content["org.agentteams.answer_preview"] == JsonPrimitive(true)
        val quiet = message.blocks.singleOrNull()?.let { it.text("type") == "error" && it.obj("payload")?.text("kind") == "quiet" } == true
        (execution != null && execution.text("status") in setOf("running", "stopping", "completed")) ||
            (preview && (message.sender to message.runId) in finals) || quiet
    }
}

fun ChatRoom.finished(execution: ChatExecution): Boolean = messages.any { message ->
    val data = message.content.obj("com.agentteams.execution")
    message.sender == execution.agentId && data?.text("run_id") == execution.runId &&
        data.text("status") in setOf("completed", "stopped", "failed")
}
