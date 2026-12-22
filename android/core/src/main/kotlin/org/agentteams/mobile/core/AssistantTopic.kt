package org.agentteams.mobile.core

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*

@Serializable data class AssistantTopic(
    val id: String, val title: String, val roomId: String, val createdAt: Long,
    val archivedAt: Long = 0, val deleting: Boolean = false,
) {
    val archived get() = archivedAt > 0
}

@Serializable data class AssistantDirectory(val mainRoomId: String, val topics: List<AssistantTopic>)

class TopicApi(private val api: ApiClient, private val s: AccountSession,
               private val parent: String, private val scope: Map<String,String>) {
    private suspend fun call(method: String, query: Map<String,String> = scope, body: JsonObject? = null) =
        api.request(ServerAddress(s.controller), listOf("api","v1","assistant","conversations"),
            s.accessToken, method, query, body, noStore = true)

    suspend fun list(): List<AssistantTopic> {
        val page = json.decodeFromString<AssistantDirectory>(call("GET"))
        check(page.mainRoomId == parent && page.topics.all { it.roomId != parent && it.roomId.startsWith("!") })
        return page.topics
    }

    suspend fun edit(id: String, value: JsonObject, create: Boolean = false): AssistantTopic {
        val raw = call(if (create) "POST" else "PATCH", body = buildJsonObject {
            value.forEach { (key, v) -> put(key, v) }
            put("mainRoomId", parent)
            put("id", id)
        })
        return json.decodeFromString<AssistantTopic>(raw).also {
            check(it.id == id && it.roomId != parent && it.roomId.startsWith("!"))
        }
    }

    suspend fun delete(topic: AssistantTopic) {
        check(topic.archived && topic.roomId != parent)
        val receipt = json.parseToJsonElement(call("DELETE",scope + mapOf("mainRoomId" to parent,"id" to topic.id))).jsonObject
        check(receipt.text("id") == topic.id && receipt["deleted"]?.jsonPrimitive?.booleanOrNull == true)
    }
}
