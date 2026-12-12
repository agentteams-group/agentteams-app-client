package org.agentteams.mobile.core

import kotlinx.serialization.json.*

data class HumanQuestion(val id: String, val text: String, val options: List<Pair<String, String>>, val multiSelect: Boolean)
data class QuestionRequest(val requestId: String, val roomId: String, val eventId: String, val sender: String,
                           val questions: List<HumanQuestion>, val expiresAt: Long?, val requestedOf: String? = null) {
    val id: String get() = "$roomId/$sender/$requestId"
    fun expired(now: Long = System.currentTimeMillis()): Boolean = expiresAt?.let { it <= now } ?: false
    fun allows(user: String) = requestedOf.isNullOrBlank() || requestedOf == user
    fun sentBy(user: String, messages: List<ChatMessage>) = messages.any { other ->
        val answer = other.content.obj("com.agentteams.answer")
        other.sender == user && other.decisionTarget == eventId && answer?.text("confirmation_id") == requestId &&
            answer.text("agent_id") == sender && answer.text("kind") == "ask_user"
    }
    fun receipt(messages: List<ChatMessage>): String? = messages.asReversed().firstNotNullOfOrNull { message ->
        if (message.sender != sender) null else message.blocks.firstNotNullOfOrNull { raw ->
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
            if ((choices.isNotEmpty() && text.isNotEmpty()) || (!q.multiSelect && choices.size > 1) || choices.any { choice -> q.options.none { it.first == choice } } ||
                (choices.isEmpty() && text.isEmpty())) return null
            val ordered = q.options.filter { it.first in choices }
            lines += (ordered.map { it.second } + listOf(text).filter { it.isNotEmpty() }).joinToString("；")
            buildJsonObject {
                put("id", q.id); put("selected", JsonArray(ordered.map { JsonPrimitive(it.first) })); put("custom", text)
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
                    val options = (q["options"] as? JsonArray).orEmpty().mapNotNull { option ->
                        val value = option as? JsonObject ?: return@mapNotNull null
                        val id = value.text("id") ?: return@mapNotNull null
                        val label = value.text("label") ?: return@mapNotNull null
                        id to label
                    }
                    HumanQuestion(q.text("id") ?: index.toString(), text, options, (q["multi_select"] as? JsonPrimitive)?.booleanOrNull == true)
                }
                if (questions.any { q -> q.options.map { it.first }.distinct().size != q.options.size }) return@mapNotNull null
                if (questions.isEmpty() || questions.size != source.size || questions.map { it.id }.distinct().size != questions.size) return@mapNotNull null
                QuestionRequest(request, roomId, message.id, message.sender, questions, (block["expires_at"] as? JsonPrimitive)?.longOrNull, block.text("requested_of"))
            }
        }
    }
}
