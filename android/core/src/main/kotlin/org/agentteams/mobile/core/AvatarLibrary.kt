package org.agentteams.mobile.core

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody

@Serializable data class AvatarSeries(val id: String, val label: String)
@Serializable data class AvatarPreset(val id: String, val label: String, val series: String) {
    val male get() = id.removePrefix("open-peeps-").toIntOrNull() in setOf(4,5,6,9,11,12,14,17,18,21,23,24)
}
@Serializable data class AvatarCatalog(val series: List<AvatarSeries>, val presets: List<AvatarPreset>) {
    init {
        require(series.isNotEmpty() && series.distinctBy { it.id }.size == series.size)
        require(presets.isNotEmpty() && presets.distinctBy { it.id }.size == presets.size)
        require(presets.all { it.id.matches(Regex("[a-zA-Z0-9_-]+")) })
    }
}

sealed interface AvatarSelection {
    data class Preset(val id: String) : AvatarSelection
    class Photo(val bytes: ByteArray, val mime: String) : AvatarSelection
}

class AvatarLibrary(private val api: ApiClient, private val session: AccountSession) {
    private val server = ServerAddress(session.controller)
    private val unified = session.unifiedAvatarGateway
    private val token = session.accessToken.takeIf { unified }
    private fun route(vararg parts: String) = if (unified) listOf("api", "v1", "avatars") + parts else listOf("dashboard", "api", "agentteams", "avatars") + parts + ""
    private val cookie get() = if (unified) null else requireNotNull(session.dashboard).also {
        require(it.userId == session.userId && it.controller == session.controller)
    }.cookie
    var cached: AvatarCatalog? = null
        private set

    suspend fun refresh(): AvatarCatalog {
        val data = api.transfer(server, route("presets"), token, query = mapOf("kind" to "human"),
            cookie = cookie, file = true, maxBytes = 1048576)
        return json.decodeFromString<AvatarCatalog>(data.bytes.decodeToString()).also { cached = it }
    }

    suspend fun image(id: String): ByteArray {
        require(cached?.presets?.any { it.id == id } == true)
        if (unified) return api.transfer(server, route("presets", "$id.png"), token, file = true, maxBytes = 2097152).bytes
        val path = listOf("dashboard", "avatars") + (if (id.startsWith("local-")) listOf("local") else emptyList())
        return api.transfer(server, path + "$id.png", null, file = true, maxBytes = 2097152).bytes
    }

    suspend fun save(name: String, choice: AvatarSelection): Boolean {
        require(name.isNotBlank() && name !in setOf(".", "..") && '/' !in name && '\\' !in name)
        val body = when (choice) {
            is AvatarSelection.Preset -> {
                require(cached?.presets?.any { it.id == choice.id } == true)
                buildJsonObject { put("preset", choice.id) }.toString().toRequestBody("application/json".toMediaType())
            }
            is AvatarSelection.Photo -> {
                require(choice.bytes.size in 1..2097152 && choice.mime in listOf("image/jpeg","image/png","image/gif","image/webp"))
                choice.bytes.toRequestBody(choice.mime.toMediaType())
            }
        }
        val bytes = api.transfer(server, route("human", name), token, "PUT", content = body, cookie = cookie).bytes
        return bytes.isEmpty() || json.parseToJsonElement(bytes.decodeToString()).jsonObject["matrixSynced"] == JsonPrimitive(true)
    }
}
