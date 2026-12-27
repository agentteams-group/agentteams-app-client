package org.agentteams.mobile.core

import kotlinx.serialization.json.*

data class Approval(
    val roomId: String, val eventId: String, val sender: String,
    val runtime: String, val requestId: String, val contextId: String,
    val tool: String, val parameters: String, val expiresAt: Long?,
    val structuredReply: Boolean = false,
    val prompt: String? = null,
    val severity: String? = null,
    val riskDetails: String? = null,
    val taskId: String? = null,
) {
    val scopeLabel: String? get() {
        val params = runCatching { json.parseToJsonElement(parameters) as? JsonObject }.getOrNull() ?: return null
        val args = params.obj("_meta")?.obj("tool_params")
        val repo = args?.text("repo")?.let { name ->
            val path = listOfNotNull(args.text("owner"), name).joinToString("/")
            val issue = (args["issue_number"] as? JsonPrimitive)?.longOrNull
            if (issue == null) path else "$path #$issue"
        }
        return listOfNotNull(params.text("cwd"), params.text("serverName"), repo, params.text("file_path")).joinToString(" · ").ifBlank { null }
    }
    fun receipt(messages: List<ChatMessage>) = messages.asReversed().firstNotNullOfOrNull(::receiptStatus)
    internal fun receiptStatus(other: ChatMessage): String? {
        val data = other.content.obj("org.agentteams.approval")
        return data?.text("status")?.takeIf {
            other.sender == sender && data["version"] == JsonPrimitive(1) && data.text("request_id") == requestId &&
                data.text("runtime") == runtime && data.text("context_id").orEmpty() == contextId &&
                it in setOf("approved", "rejected", "cancelled", "expired")
        }
    }
    fun sentBy(user: String, messages: List<ChatMessage>) = taskId == null && messages.any { other ->
        val answer = other.content.obj("com.agentteams.answer")
        other.sender == user && other.decisionTarget == eventId && answer?.text("confirmation_id") == requestId &&
            ("actor" !in answer || answer["actor"] == JsonPrimitive(user)) &&
            (!structuredReply || (answer.text("kind") == "tool_approval" && answer.text("answer") in setOf("approved", "rejected") &&
                answer.text("agent_id") == sender && answer.text("context_id") == contextId))
    }
    val id: String get() = "$roomId/$sender/$runtime/$contextId/$requestId"
    fun expired(now: Long = System.currentTimeMillis()): Boolean = expiresAt?.let { it <= now } ?: false
    fun command(approve: Boolean): String = if (structuredReply) "${if (approve) "批准" else "拒绝"}请求 $requestId" else when (runtime) {
        "openclaw" -> "/approve $requestId ${if (approve) "allow-once" else "deny"}"
        "qwenpaw" -> "/approval ${if (approve) "approve" else "deny"} $requestId"
        "codex" -> "/${if (approve) "approve" else "reject"} $requestId $contextId"
        else -> "/agentteams-approval ${if (approve) "approve" else "deny"} $requestId $contextId"
    }
    fun answerContent(approve: Boolean, actor: String): JsonObject = buildJsonObject {
        putJsonObject("m.relates_to") { putJsonObject("m.in_reply_to") { put("event_id", eventId) } }
        putJsonObject("com.agentteams.answer") {
            put("confirmation_id", requestId); put("answer", if (approve) "approved" else "rejected")
            put("actor", actor); put("tool_name", tool)
            if (structuredReply) {
                put("kind", "tool_approval"); put("context_id", contextId); put("agent_id", sender)
            }
        }
    }
    companion object {
        fun parse(message: ChatMessage, roomId: String): Approval? {
            val data = message.content.obj("org.agentteams.approval") ?: return null
            if (data["version"] != JsonPrimitive(1) || data.text("status") != "pending") return null
            val runtime = data.text("runtime")?.takeIf(String::isNotBlank) ?: return null
            val structured = data.text("reply_format") == "com.agentteams.answer"
            if (runtime != "task" && !structured && runtime !in listOf("openclaw", "qwenpaw", "hermes", "deepseek-harness", "openhuman", "codex")) return null
            val request = data.text("request_id")?.takeIf { it.matches(Regex("[A-Za-z0-9_.:-]+")) } ?: return null
            val context = data.text("context_id") ?: ""
            val task = if (runtime == "task") {
                if (data.text("reply_format") != "task_review" || !request.startsWith("task-review-v1:") ||
                    !context.matches(Regex("[A-Za-z0-9_.-]+"))) return null
                data.text("task_id")?.takeIf { it.matches(Regex("[A-Za-z0-9_.-]+")) && it != "." && it != ".." } ?: return null
            } else {
                if (request.startsWith("task-review-v1:")) return null
                null
            }
            if (structured && !context.matches(Regex("[A-Za-z0-9_.:-]+"))) return null
            if (!structured && runtime in listOf("hermes", "deepseek-harness", "openhuman", "codex") &&
                !context.matches(Regex(if (runtime == "codex") "[A-Za-z0-9_.:-]+" else "[A-Za-z0-9_.-]+"))) return null
            val tool = data.text("tool_name")?.takeIf { it.isNotEmpty() } ?: return null
            val prompt = if (structured && runtime == "codex") {
                val prefix = "Codex needs human input ($request): "
                val suffix = "\nUse /approve $request, /reject $request, or /answer $request text."
                message.body.removeSurrounding(prefix, suffix).takeIf { it != message.body && it.isNotBlank() }
            } else null
            val severity = when (val value = data.text("severity")?.trim()?.uppercase()) {
                "WARNING", "WARN" -> "MEDIUM"
                "CRITICAL", "HIGH", "MEDIUM", "LOW", "INFO" -> value
                else -> null
            }
            val risk = data.text("risk_details")?.takeIf { it.isNotBlank() && it != prompt && it != message.body &&
                !(runtime == "qwenpaw" && message.body == "$it\n\nRequest ID: `$request`") }
            return Approval(roomId, message.id, message.sender, runtime, request, context, tool,
                data.text("parameters") ?: "", (data["expires_at"] as? JsonPrimitive)?.longOrNull,
                structured, prompt, severity, risk, task)
        }
    }
}

// Keep the original events in ChatRoom.messages for receipt checks, search and redactions.
internal fun foldDecisionActivity(messages: List<ChatMessage>, agents: Set<String>): List<ChatMessage> {
    if (agents.isEmpty() || messages.none { "org.agentteams.approval" in it.content ||
            it.blocks.singleOrNull()?.text("type") == "confirmation" }) return messages
    val questions = mutableMapOf<Pair<String, String>, Pair<Int, QuestionRequest>>()
    val cards = mutableMapOf<Triple<String, String, String>, Pair<Int, Approval>>()
    val rows = mutableListOf<ChatMessage>()
    for (item in messages) {
        val approval = item.content.obj("org.agentteams.approval")
        val answer = item.content.obj("com.agentteams.answer")
        val question = item.blocks.singleOrNull()?.takeIf {
            item.sender in agents && it.text("type") == "confirmation" && it.text("tool_name") == "ask_human" &&
                item.content.obj("org.agentteams.run")?.text("version") == "1"
        }
        var target: Int? = null
        if (question != null && approval == null && answer == null) {
            val id = question.text("confirmation_id")
            if (id != null && question.text("status") == "pending") {
                QuestionRequest.parse(item, "").singleOrNull()?.let { questions[item.sender to id] = rows.size to it }
            } else if (id != null) {
                val entry = questions[item.sender to id]
                val status = entry?.second?.receiptStatus(item)
                if (status != null && item.body == "Question $status") target = entry.first
            }
        } else if (approval != null && item.sender in agents && approval.text("status") == "pending") {
            val card = Approval.parse(item, "")
            if (card != null && card.structuredReply) {
                cards[Triple(item.sender, card.contextId, card.requestId)] = rows.size to card
            }
        } else if ((approval != null || answer != null) && item.blocks.isEmpty()) {
            val key = if (approval != null) Triple(item.sender, approval.text("context_id"), approval.text("request_id"))
                else Triple(answer?.text("agent_id"), answer?.text("context_id"), answer?.text("confirmation_id"))
            target = cards[key]?.takeIf { it.second.isProtocolActivity(item) }?.first
        }
        if (target != null && rows[target].threadId == item.threadId && item.relatedFiles.isEmpty() &&
            "url" !in item.content && "org.agentteams.task_artifact" !in item.content && !item.hasFile && item.fileRefs.isEmpty()) {
            val root = rows[target]
            rows[target] = root.copy(sourceIds = root.sourceIds + item.sourceIds + item.id + item.revisionId,
                decisionActivity = root.decisionActivity + item)
        } else rows += item
    }
    return rows
}

private fun Approval.isProtocolActivity(item: ChatMessage): Boolean {
    val answer = item.content.obj("com.agentteams.answer")
    if (answer != null) {
        if (answer.text("actor") != item.sender || answer.text("tool_name") != tool || !sentBy(item.sender, listOf(item))) return false
        val command = command(answer.text("answer") == "approved")
        return item.body == command || item.body == "${sender.substringBefore(':')} $command"
    }
    val status = receiptStatus(item) ?: return false
    if (item.body.isBlank()) return true
    if (runtime == "antigravity") {
        val receipt = item.content.obj("org.agentteams.approval") ?: return false
        return receipt.text("tool_name") == tool && item.body == "$tool · $status"
    }
    if (runtime != "codex") return false
    return when (status) {
        "approved" -> item.body == "Codex approval $requestId: accept."
        "rejected" -> item.body == "Codex approval $requestId: decline."
        "expired" -> item.body == "Codex approval $requestId expired."
        else -> false
    }
}

fun pendingApprovals(state: MatrixState, assistants: List<Assistant>, currentUser: String, submitted: Set<String>): List<Approval> {
    val knownSenders = assistants.map { it.matrixUserID }.toSet() - ""
    return state.rooms.values.flatMap { room ->
        val messages = room.messages
        messages.mapNotNull { message ->
            if (message.sender == currentUser || message.sender !in knownSenders) return@mapNotNull null
            val approval = Approval.parse(message, room.id) ?: return@mapNotNull null
            if (approval.expired() || approval.id in submitted) return@mapNotNull null
            if (approval.receipt(messages) != null || approval.sentBy(currentUser, messages)) null else approval
        }
    }.distinctBy { it.id }
}
