package org.agentteams.mobile.core

import kotlinx.serialization.json.*
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.MultipartBody
import okhttp3.RequestBody.Companion.toRequestBody

private val filesRoute = listOf("api", "v1", "collaboration-files")

internal suspend fun ApiClient.teamRequest(s: AccountSession, team: String,
                                          path: List<String>, download: Boolean = false, preview: Boolean = false,
                                          upload: AttachmentDraftFile? = null, output: java.io.OutputStream? = null): FilePayload {
    require((path + team).all { it.isNotBlank() && it != "." && it != ".." && '/' !in it && '\\' !in it })
    val key = path.joinToString("/")
    val query = if (download) mapOf("team" to team, "key" to key)
        else mapOf("team" to team, "prefix" to if (key.isEmpty()) "" else "$key/")
    val body = upload?.let {
        MultipartBody.Builder().setType(MultipartBody.FORM).addFormDataPart("file", safeFilename(it.name),
            it.payload.bytes.toRequestBody(it.payload.mime.toMediaTypeOrNull())).build()
    }
    return transfer(ServerAddress(s.controller), filesRoute, s.accessToken, if (body == null) "GET" else "POST",
        query, body, download, output = output,
        maxBytes = if (output != null) Long.MAX_VALUE else if (preview) previewBytes(path.last(), workspace = true) else 64L shl 20)
}

data class AttachmentDraftFile(val name: String, val payload: FilePayload)

suspend fun ApiClient.teamFiles(s: AccountSession, team: String, directory: List<String>, markers: Boolean = false): List<WorkspaceFile> {
    val body = teamRequest(s, team, directory)
    val listing = json.parseToJsonElement(body.bytes.decodeToString()).jsonObject
    val root = listing.text("root")
    val objects = listing.getValue("objects").jsonArray
    return objects.mapNotNull { entry ->
        val row = entry.jsonObject
        val parts = row.text("key")?.trimEnd('/')?.split('/') ?: return@mapNotNull null
        if (parts.dropLast(1) != directory || parts.last().let { it.isBlank() || it == "." || it == ".." || '\\' in it }) return@mapNotNull null
        val prefix = row["isPrefix"] == JsonPrimitive(true)
        val size = (row["size"] as? JsonPrimitive)?.longOrNull
        val name = parts.last()
        if (!markers && !prefix && size == 0L && (name == ".keep" || name == ".agentteams-keep")) return@mapNotNull null
        val reference = if (prefix || root.isNullOrBlank()) null else
            FileReference(name, root + parts.joinToString("/"), size, FileReference.Scope("team", team))
        WorkspaceFile(name, if (prefix) "directory" else "file", size, reference)
    }
}

suspend fun ApiClient.teamFile(s: AccountSession, team: String, path: List<String>, preview: Boolean = false) =
    teamRequest(s, team, path, download = true, preview = preview)

suspend fun ApiClient.saveTeamFile(s: AccountSession, team: String, file: AttachmentDraftFile): List<String> {
    val response = teamRequest(s, team, listOf("聊天附件"), upload = file)
    val path = json.parseToJsonElement(response.bytes.decodeToString()).jsonObject.text("key")?.split('/')
    if (path == null || path.size != 2 || path.first() != "聊天附件" ||
        path.last().isBlank() || path.last() in listOf(".", "..") || '\\' in path.last()) {
        throw java.io.IOException("未能确认保存位置，请在团队文件中核对")
    }
    return path
}
