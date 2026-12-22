package org.agentteams.mobile.core

import kotlinx.serialization.json.*
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.MultipartBody
import okhttp3.RequestBody.Companion.toRequestBody

// The embedded Dashboard authenticates collaborative storage independently of /api/v1.
@kotlinx.serialization.Serializable class DashboardSession(val userId: String, val controller: String, val cookie: String, val deviceToken: String)
private val dashboard = listOf("dashboard", "api")
private val filesRoute = dashboard + listOf("agentteams", "collaboration-files", "")

suspend fun ApiClient.dashboardLogin(s: AccountSession, password: String): DashboardSession {
    var cookie: String? = null
    val body = buildJsonObject {
        put("username", s.userId.removePrefix("@").substringBefore(':'))
        put("password", password)
    }
    val response = transfer(ServerAddress(s.controller), dashboard + listOf("auth", "login", ""), null,
        "POST", content = body.toString().toRequestBody("application/json".toMediaType())) { headers ->
        cookie = headers.values("Set-Cookie").firstOrNull { it.startsWith("at_dash_sess=") }?.substringBefore(';')
    }
    val result = json.parseToJsonElement(response.bytes.decodeToString()).jsonObject
    val matrix = result.obj("matrix")
    require(matrix?.text("userId") == s.userId && result["success"] == JsonPrimitive(true)) { "Dashboard 身份与当前 Matrix 账号不一致" }
    return DashboardSession(s.userId, s.controller, requireNotNull(cookie) { "Dashboard 未返回会话" },
        requireNotNull(matrix?.text("accessToken")) { "Dashboard 未返回用户凭据" })
}

suspend fun ApiClient.dashboardLogout(s: AccountSession, view: DashboardSession) {
    try {
        transfer(ServerAddress(s.controller), dashboard + listOf("auth", "logout", ""), null, "POST",
            content = byteArrayOf().toRequestBody(), cookie = view.cookie)
    } finally {
        if (view.deviceToken != s.accessToken) logout(s.copy(accessToken = view.deviceToken))
    }
}

class StorageLoginRequired : java.io.IOException("团队文件连接已过期，请在我的文件中重新连接。")

internal suspend fun ApiClient.teamRequest(s: AccountSession, view: DashboardSession, team: String,
                                          path: List<String>, download: Boolean = false, preview: Boolean = false,
                                          upload: AttachmentDraftFile? = null, output: java.io.OutputStream? = null): FilePayload {
    require(s.userId == view.userId && s.controller == view.controller)
    require((path + team).all { it.isNotBlank() && it != "." && it != ".." && '/' !in it && '\\' !in it })
    val key = path.joinToString("/")
    val query = if (download) mapOf("team" to team, "key" to key)
        else mapOf("team" to team, "prefix" to if (key.isEmpty()) "" else "$key/")
    val body = upload?.let {
        MultipartBody.Builder().setType(MultipartBody.FORM).addFormDataPart("file", safeFilename(it.name),
            it.payload.bytes.toRequestBody(it.payload.mime.toMediaTypeOrNull())).build()
    }
    return try {
        transfer(ServerAddress(s.controller), filesRoute, null, if (body == null) "GET" else "POST",
            query, body, download, view.cookie, output = output,
            maxBytes = if (output != null) Long.MAX_VALUE else if (preview) previewBytes(path.last(), workspace = true) else 64L shl 20)
    } catch (error: ApiException) {
        if (error.status == 401) throw StorageLoginRequired()
        throw error
    }
}

data class AttachmentDraftFile(val name: String, val payload: FilePayload)

suspend fun ApiClient.teamFiles(s: AccountSession, view: DashboardSession, team: String, directory: List<String>, markers: Boolean = false): List<WorkspaceFile> {
    val body = teamRequest(s, view, team, directory)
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

suspend fun ApiClient.teamFile(s: AccountSession, view: DashboardSession, team: String, path: List<String>, preview: Boolean = false) =
    teamRequest(s, view, team, path, download = true, preview = preview)

suspend fun ApiClient.saveTeamFile(s: AccountSession, view: DashboardSession, team: String, file: AttachmentDraftFile): List<String> {
    val response = teamRequest(s, view, team, listOf("聊天附件"), upload = file)
    val path = json.parseToJsonElement(response.bytes.decodeToString()).jsonObject.text("key")?.split('/')
    if (path == null || path.size != 2 || path.first() != "聊天附件" ||
        path.last().isBlank() || path.last() in listOf(".", "..") || '\\' in path.last()) {
        throw java.io.IOException("未能确认保存位置，请在团队文件中核对")
    }
    return path
}
