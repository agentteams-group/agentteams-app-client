package org.agentteams.mobile.core

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonPrimitive

fun MatrixState.usesGroupReadStatus(room: String, assistant: Boolean): Boolean =
    !assistant && ((rooms[room]?.members?.size ?: 0) > 2 || directRooms.values.none { room in it })

fun ChatMessage.redundantAssistantRecipient(user: String?, peer: String?): String? = when {
    user.isNullOrBlank() || peer.isNullOrBlank() || user == peer -> null
    sender == user -> peer
    sender == peer -> user
    else -> null
}

fun ChatMessage.hidingAssistantAddress(text: String, recipient: String?): String {
    if (recipient == null) return text
    val split = text.indexOfFirst { it == ' ' || it == '\t' }
    if (split < 0) return text
    val ids = (content.obj("m.mentions")?.get("user_ids") as? JsonArray).orEmpty()
        .filterIsInstance<JsonPrimitive>().filter { it.isString }.map { it.content }.toSet()
    if (recipient !in ids) return text
    val token = text.substring(0, split)
    val short = recipient.substringBefore(':')
    if (token != recipient && (token != short || ids.count { it.substringBefore(':') == short } != 1)) return text
    return text.substring(split).trimStart(' ', '\t').ifEmpty { text }
}
