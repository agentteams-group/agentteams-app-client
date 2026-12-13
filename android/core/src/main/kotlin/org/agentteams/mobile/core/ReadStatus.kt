package org.agentteams.mobile.core

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*

const val READ_AUDIENCE = "com.agentteams.read_audience"
internal const val SESSION_RECEIPT = "com.agentteams.session_receipt"

data class ReadMember(val id: String, val name: String, val read: Boolean)

fun ChatRoom.withAudience(extra: JsonObject, agents: Set<String>, humans: Set<String>): JsonObject {
    if (!fullMembership || members.isEmpty() || extra.obj(GROUP_CONTROL_EVENT)?.text("action") == "stop" ||
        extra.obj("m.relates_to")?.text("rel_type") == "m.replace") return extra
    return JsonObject(extra + (READ_AUDIENCE to buildJsonObject {
        put("version", 1)
        putJsonArray("members") {
            members.forEach { (id, name) -> addJsonObject {
                put("user_id", id)
                put("display_name", name.takeUnless { it.isBlank() || it == id } ?: id.removePrefix("@").substringBefore(':'))
                put("kind", when (id) { in agents -> "agent"; in humans -> "human"; else -> "member" })
            } }
        }
    }))
}

private fun ChatMessage.targets(audience: List<JsonObject>): Set<String> {
    val mentions = content.obj("m.mentions")
    if (mentions != null) {
        if (mentions["room"] == JsonPrimitive(true)) return emptySet()
        return (mentions["user_ids"] as? JsonArray).orEmpty().mapNotNull { (it as? JsonPrimitive)?.contentOrNull }.toSet()
    }
    // Older clients sent plain @names. A partially matched list would exclude legitimate readers.
    if (!body.trimStart().startsWith('@')) return emptySet()
    val targets = mutableSetOf<String>()
    for (word in body.trimStart().split(Regex("\\s+"))) {
        if (!word.startsWith('@')) break
        if (word == "@room") return emptySet()
        val member = audience.singleOrNull {
            val id = it.text("user_id") ?: return@singleOrNull false
            word == id || word == id.substringBefore(':') || word.drop(1) == it.text("display_name")
        } ?: return emptySet()
        targets += member.text("user_id") ?: return emptySet()
    }
    return targets
}

internal fun ChatRoom.hasRead(user: String, message: ChatMessage): Boolean {
    val id = threadReceipts[user to (message.threadId ?: "main")] ?: receipts[user] ?: return false
    return id == message.revisionId || message.revisionId == message.id && (events[id]?.origin_server_ts ?: -1) > message.timestamp
}

fun ChatRoom.readMembers(message: ChatMessage, agents: Set<String>, humans: Set<String> = emptySet(),
    includeUnconfirmed: Boolean = false): List<ReadMember> {
    val root = events[message.id] ?: return emptyList()
    val snapshot = root.content.obj(READ_AUDIENCE) ?: return emptyList()
    if (snapshot["version"] != JsonPrimitive(1)) return emptyList()
    val audience = (snapshot["members"] as? JsonArray)?.filterIsInstance<JsonObject>() ?: return emptyList()
    val targets = message.targets(audience)
    val evidence = timeline.sessionReceipts[message.revisionId].orEmpty().groupBy { it.sender }
    val groupTargets = (root.content["targets"] as? JsonArray).orEmpty()
    val validTargets = groupTargets.mapNotNull { target ->
        val record = target as? JsonObject ?: return@mapNotNull null
        val agent = record.text("agent_id")?.takeIf { it.startsWith('@') && ':' in it && it != message.sender }
        agent?.takeIf { !record.text("run_id").isNullOrBlank() }
    }.toSet()
    val accepted = if (root.groupSteer && message.revisionId == message.id && validTargets.size == groupTargets.size) {
        validTargets.filterTo(mutableSetOf()) { it in agents && groupAck(message.id, setOf(it))?.content?.text("status") == "accepted" }
    } else emptySet()
    val seen = mutableSetOf<String>()
    return audience.mapNotNull { member ->
        val user = member.text("user_id") ?: return@mapNotNull null
        if (user == message.sender || !seen.add(user) || targets.isNotEmpty() && user !in targets) return@mapNotNull null
        val receipts = evidence[user]
        val read = when {
            user in accepted -> true
            receipts != null -> receipts.any { it.content.text("status") == "read" }
            user in agents || member.text("kind") == "agent" -> if (includeUnconfirmed) false else return@mapNotNull null
            user in humans || member.text("kind") == "human" -> hasRead(user, message)
            else -> if (includeUnconfirmed) false else return@mapNotNull null
        }
        ReadMember(user, member.text("display_name")?.takeIf(String::isNotBlank) ?: user.removePrefix("@").substringBefore(':'), read)
    }
}

@Serializable private data class RelationsPage(val chunk: List<MatrixEvent>, val next_batch: String? = null)

suspend fun ApiClient.sessionReceipts(s: AccountSession, room: String, revision: String): List<MatrixEvent> {
    val path = listOf("_matrix", "client", "v1", "rooms", room, "relations", revision, SESSION_RECEIPT)
    val result = mutableListOf<MatrixEvent>()
    val seen = mutableSetOf<String>()
    var from: String? = null
    do {
        val query = buildMap { put("limit", "100"); put("dir", "b"); from?.let { put("from", it) } }
        val page = json.decodeFromString<RelationsPage>(request(ServerAddress(s.matrix), path, s.accessToken, query = query))
        page.chunk.filterTo(result) { event ->
            event.type == SESSION_RECEIPT && (event.room_id.isEmpty() || event.room_id == room) &&
                event.content.obj("m.relates_to")?.text("event_id") == revision
        }
        from = page.next_batch
    } while (!from.isNullOrBlank() && seen.add(from))
    return result
}
