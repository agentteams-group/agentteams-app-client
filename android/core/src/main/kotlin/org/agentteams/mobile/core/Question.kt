package org.agentteams.mobile.core

import kotlinx.serialization.json.*

data class QuestionOption(val id: String, val label: String, val description: String? = null, val recommended: Boolean = false)
data class HumanQuestion(val id: String, val text: String, val options: List<QuestionOption>, val multiSelect: Boolean)
data class QuestionRequest(val requestId: String, val roomId: String, val eventId: String, val sender: String,
                           val questions: List<HumanQuestion>, val expiresAt: Long?, val requestedOf: String? = null) {
    val id: String get() = "$roomId/$sender/$requestId"
    fun expired(now: Long = System.currentTimeMillis()): Boolean = expiresAt?.let { it <= now } ?: false
    fun allows(user: String) = requestedOf.isNullOrBlank() || requestedOf == user
    fun initialChoices() = questions.mapNotNull { q ->
        q.options.firstOrNull { it.recommended }?.let { q.id to setOf(it.id) }
    }.toMap()
    fun submissions(user: String, messages: List<ChatMessage>) = messages.asSequence().mapNotNull { other ->
        if (other.sender != user || other.decisionTarget != eventId) return@mapNotNull null
        other.content.obj("com.agentteams.answer")?.takeIf {
            ("actor" !in it || it["actor"] == JsonPrimitive(user)) &&
                it.text("confirmation_id") == requestId && it.text("agent_id") == sender && it.text("kind") == "ask_user"
        }
    }.distinctBy { it["responses"] ?: it["answer"] }

    fun sentBy(user: String, messages: List<ChatMessage>) = submissions(user, messages).any()
    fun receipt(messages: List<ChatMessage>) = messages.asReversed().firstNotNullOfOrNull(::receiptStatus)
    internal fun receiptStatus(message: ChatMessage): String? {
        if (message.sender != sender) return null
        return message.blocks.firstNotNullOfOrNull { raw ->
            val block = raw.obj("payload") ?: raw
            block.text("status")?.takeIf {
                raw.text("type") == "confirmation" && block.text("confirmation_id") == requestId &&
                    it in setOf("answered", "cancelled", "expired")
            }
        }
    }
    fun resolved(messages: List<ChatMessage>) = receipt(messages) != null
    fun response(selected: Map<String, Set<String>>, custom: Map<String, String>, actor: String): Pair<String, JsonObject>? {
        if (expired() || !allows(actor)) return null
        val lines = mutableListOf<String>()
        val responses = questions.map { q ->
            val choices = selected[q.id].orEmpty()
            val text = custom[q.id].orEmpty().trim()
            if ((choices.isNotEmpty() && text.isNotEmpty()) || (!q.multiSelect && choices.size > 1) || choices.any { choice -> q.options.none { it.id == choice } } ||
                (choices.isEmpty() && text.isEmpty())) return null
            val ordered = q.options.filter { it.id in choices }
            lines += (ordered.map { it.label } + listOf(text).filter { it.isNotEmpty() }).joinToString("；")
            buildJsonObject {
                put("id", q.id); put("selected", JsonArray(ordered.map { JsonPrimitive(it.id) })); put("custom", text)
            }
        }
        val body = "【干预答复】\n" + lines.joinToString("\n")
        return body to buildJsonObject {
            putJsonObject("com.agentteams.answer") {
                put("kind", "ask_user"); put("confirmation_id", requestId); put("agent_id", sender)
                put("actor", actor); put("answer", body); put("responses", JsonArray(responses))
            }
            putJsonObject("m.relates_to") { putJsonObject("m.in_reply_to") { put("event_id", eventId) } }
        }
    }
    companion object {
        fun parse(message: ChatMessage, roomId: String): List<QuestionRequest> {
            val run = message.content.obj("org.agentteams.run") ?: return emptyList()
            if (run.text("version") != "1") return emptyList()
            return (run["blocks"] as? JsonArray).orEmpty().mapNotNull { raw ->
                val itemBlock = raw as? JsonObject ?: return@mapNotNull null
                val block = itemBlock.obj("payload") ?: itemBlock
                if (itemBlock.text("type") != "confirmation" || block.text("status") in listOf("answered", "cancelled", "expired")) return@mapNotNull null
                val request = block.text("confirmation_id")?.takeIf { it.isNotBlank() } ?: return@mapNotNull null
                val source = (block["questions"] as? JsonArray)?.toList() ?: listOf(block)
                val questions = source.mapIndexedNotNull { index, item ->
                    val q = item as? JsonObject ?: return@mapIndexedNotNull null
                    val text = q.text("question")?.takeIf { it.isNotBlank() } ?: return@mapIndexedNotNull null
                    val options = (q["options"] as? JsonArray).orEmpty().map { option ->
                        val value = option as? JsonObject ?: return@mapIndexedNotNull null
                        val id = value.text("id")?.takeIf { it.isNotBlank() } ?: return@mapIndexedNotNull null
                        val label = value.text("label")?.takeIf { it.isNotBlank() } ?: return@mapIndexedNotNull null
                        QuestionOption(id, label, value.text("description")?.takeIf { it.isNotBlank() },
                            value["recommended"] == JsonPrimitive(true))
                    }
                    HumanQuestion(q.text("id") ?: index.toString(), text, options, (q["multi_select"] as? JsonPrimitive)?.booleanOrNull == true)
                }
                if (questions.any { q -> q.options.map { it.id }.distinct().size != q.options.size }) return@mapNotNull null
                if (questions.isEmpty() || questions.size != source.size || questions.map { it.id }.distinct().size != questions.size) return@mapNotNull null
                // Dashboard's default window starts at the original event, even after an edit or reconnect.
                val deadline = (block["expires_at"] as? JsonPrimitive)?.longOrNull?.takeIf { it > 0 }
                    ?: (message.timestamp + 30 * 60_000L)
                QuestionRequest(request, roomId, message.id, message.sender, questions, deadline, block.text("requested_of"))
            }
        }
    }
}

/** Keep the source event reachable when the card already displays this user's answer. */
fun List<ChatMessage>.compactAnsweredQuestions(user: String, agents: Set<String>, history: List<ChatMessage>): List<ChatMessage> {
    if (user.isBlank() || none { it.sender == user && "com.agentteams.answer" in it.content }) return this
    val rows = mutableListOf<ChatMessage>()
    for (item in this) {
        val card = rows.lastOrNull()
        if (item.sender == user && card != null && item.questionAnswerTo(card, agents) != null &&
            !item.hasFile && item.relatedFiles.isEmpty() && item.fileRefs.isEmpty() && item.blocks.isEmpty() &&
            "url" !in item.content && "org.agentteams.task_artifact" !in item.content) {
            val question = QuestionRequest.parse(card, "").single()
            if (question.receipt(history) == "answered" &&
                question.submissions(user, history).singleOrNull()?.text("answer") == item.content.obj("com.agentteams.answer")?.text("answer")) {
                rows[rows.lastIndex] = card.copy(sourceIds = card.sourceIds + item.sourceIds + item.id + item.revisionId)
                continue
            }
        }
        rows += item
    }
    return rows
}

/** Shorten only a generated answer immediately following its original question. */
fun ChatMessage.questionAnswerTo(previous: ChatMessage?, agents: Set<String>): String? {
    val answer = content.obj("com.agentteams.answer") ?: return null
    if (answer.text("kind") != "ask_user" || answer.text("actor") != sender || previous == null ||
        previous.sender !in agents || previous.id != replyId || previous.threadId != threadId) return null
    val text = answer.text("answer") ?: return null
    if (!text.startsWith("【干预答复】\n") || (body != text && body != "${previous.sender.substringBefore(':')} $text")) return null
    val question = QuestionRequest.parse(previous, "").singleOrNull() ?: return null
    if (!question.allows(sender) || !question.sentBy(sender, listOf(this))) return null
    return text.substringAfter('\n').takeIf { it.isNotBlank() }
}
