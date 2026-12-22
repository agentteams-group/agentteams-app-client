package org.agentteams.mobile.core

import java.security.MessageDigest
import java.util.UUID
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.RequestBody.Companion.toRequestBody

// Shared with iOS via private Matrix account data. Published task paths stay intact.
@Serializable
data class ArtifactLibrary(
    val folders: List<String>,
    val locations: Map<String, String>,
    val uploads: List<String>,
    val removed: Set<String> = emptySet(),
) {
    companion object {
        val empty = ArtifactLibrary(emptyList(), emptyMap(), emptyList())
        fun digest(vararg fields: String) = MessageDigest.getInstance("SHA-256")
            .digest(fields.joinToString("\u0000").toByteArray()).joinToString("") { "%02x".format(it) }
        fun child(parent: String, name: String) = if (parent.isEmpty()) name else "$parent/$name"
    }

    fun deleting(key: String): ArtifactLibrary {
        if (key.startsWith("folder:")) {
            val folder = key.removePrefix("folder:")
            if (folder !in folders) return this
            fun inside(path: String) = path == folder || path.startsWith("$folder/")
            val remaining = copy(folders = folders.filterNot(::inside))
            return locations.filterValues(::inside).keys.fold(remaining) { lib, id -> lib.deleting(id) }
        }
        return if (key.startsWith("upload:")) copy(locations = locations - key, uploads = uploads - key.removePrefix("upload:"))
        else copy(locations = locations - key, removed = removed + key)
    }

    fun adding(input: String, parent: String): ArtifactLibrary? {
        val name = input.trim()
        val path = child(parent, name)
        if (name.isBlank() || name == "." || name == ".." || name.any { it.isISOControl() || it == '/' || it == '\\' }
            || name.toByteArray().size > 150 || path in folders) return null
        return copy(folders = folders + path)
    }

    fun moving(key: String, target: String): ArtifactLibrary? {
        if (target.isNotEmpty() && target !in folders) return null
        if (!key.startsWith("folder:")) {
            if (locations[key].orEmpty() == target) return null
            return copy(locations = if (target.isEmpty()) locations - key else locations + (key to target))
        }
        val old = key.removePrefix("folder:")
        if (old !in folders || target == old || target.startsWith("$old/")) return null
        val dest = child(target, old.substringAfterLast('/'))
        if (dest in folders) return null
        fun relocate(path: String) = if (path == old || path.startsWith("$old/")) dest + path.removePrefix(old) else path
        return copy(folders = folders.map(::relocate), locations = locations.mapValues { relocate(it.value) })
    }
}

suspend fun ApiClient.artifactLibrary(s: AccountSession, scope: String, save: ArtifactLibrary? = null): ArtifactLibrary {
    val path = listOf("user", s.userId, "account_data", "org.agentteams.artifacts.v1.$scope")
    if (save != null) {
        matrix(s, path, "PUT", body = json.encodeToJsonElement(save).jsonObject)
        return save
    }
    return try { json.decodeFromString<ArtifactLibrary>(matrix(s, path)) }
    catch (e: ApiException) { if (e.status == 404) ArtifactLibrary.empty else throw e }
}

suspend fun ApiClient.uploadArtifact(s: AccountSession, human: String, name: String, file: FilePayload): String {
    val stored = "${UUID.randomUUID()}-${safeFilename(name)}"
    val path = listOf("api", "v1", "humans", human, "files", "任务文件", stored)
    val response = transfer(ServerAddress(s.controller), path, s.accessToken, "PUT",
        content = file.bytes.toRequestBody(file.mime.toMediaTypeOrNull()))
    val receipt = json.parseToJsonElement(response.bytes.decodeToString()).jsonObject
    check(receipt.text("path") == path.takeLast(3).joinToString("/") &&
        receipt["size"]?.jsonPrimitive?.intOrNull == file.bytes.size) { "保存结果与原文件不符，请在我的文件中核对" }
    return stored
}
