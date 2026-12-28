package org.agentteams.mobile.core

import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.decodeFromString
import kotlinx.serialization.json.*
import okhttp3.*
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.IOException
import java.io.OutputStream
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resumeWithException

class ApiException(val status: Int, detail: String, val errcode: String? = null, val retryAfterMs: Long? = null) :
    IOException(when {
        retryAfterMs != null -> "请求过于频繁，请在 ${(retryAfterMs + 999) / 1000} 秒后重试"
        status == 401 -> "登录已失效，请退出后重新登录。"
        status == 403 -> "当前账号没有访问权限：$detail"
        status == 404 -> "服务未提供此接口，请确认地址和 AT 版本。$detail"
        else -> "请求失败（$status）：$detail"
    })

enum class LoginField { MATRIX, CONTROLLER, CREDENTIALS, RATE_LIMIT }

class LoginFailure(val field: LoginField, reason: String, cause: Exception) : IOException(reason, cause)

private fun loginFailure(service: LoginField, error: Exception): LoginFailure {
    if (error is kotlinx.coroutines.CancellationException) throw error
    val name = if (service == LoginField.MATRIX) "Matrix" else "Controller"
    if (error is ApiException && error.retryAfterMs != null) return LoginFailure(LoginField.RATE_LIMIT, "$name ${error.message}", error)
    val status = (error as? ApiException)?.status
    if (status == 401 || status == 403) {
        return if (service == LoginField.MATRIX)
            LoginFailure(LoginField.CREDENTIALS, "登录被拒绝，请核对账号、密码和登录权限", error)
        else LoginFailure(service, "Controller 未授权，请核对服务地址及当前 Human 的访问权限", error)
    }
    val reason = when {
        status != null -> "$name 请求失败（$status），请检查服务地址和路径前缀"
        error is javax.net.ssl.SSLException -> "无法建立与 $name 的安全连接，请核对 HTTPS 地址和服务证书"
        error is IOException -> "无法连接 $name，请检查网络和服务地址"
        else -> "$name 返回格式异常，请核对服务地址和路径前缀"
    }
    return LoginFailure(service, reason, error)
}

class PreviewLimit internal constructor(val mime: String, val size: Long, val download: suspend (OutputStream) -> Unit) :
    IOException("文件过大，无法直接预览")

@kotlinx.serialization.Serializable
data class ReportingTimezone(val timezone: String, val defaultTimezone: String, val effectiveTimezone: String)

class ApiClient(rootFile: java.io.File? = null, private val deviceName: String = "AgentTeams Android",
                allowManualIpTrust: Boolean = false) {
    private val lanTrust = LanTrust(rootFile, allowManualIpTrust)
    private val client = OkHttpClient.Builder()
    .followRedirects(false).followSslRedirects(false).retryOnConnectionFailure(false)
        .connectTimeout(15, TimeUnit.SECONDS).readTimeout(45, TimeUnit.SECONDS).callTimeout(60, TimeUnit.SECONDS).build()

    // A document picker may outlive a pooled connection. Only GET may reconnect before headers.
    private val reads = client.newBuilder().retryOnConnectionFailure(true).build()

    // Limit preview memory separately from the duration of disk-backed transfers.
    internal val fileReads = reads.newBuilder().readTimeout(5, TimeUnit.MINUTES).callTimeout(15, TimeUnit.MINUTES).build()

    // The Controller can spend up to 90 seconds collecting all authorized Trace pages.
    private val traces = client.newBuilder().readTimeout(100, TimeUnit.SECONDS).callTimeout(120, TimeUnit.SECONDS).build()

    suspend fun taskTraces(s: AccountSession, task: BoardTask): TaskTraceBundle = withContext(Dispatchers.Default) {
        val main = task.kind == "main" || task.kind == "execution" || task.projectId.isEmpty()
        val path = if (main) listOf("tasks", task.traceTaskId, "traces")
            else listOf("projects", task.projectId, "tasks", task.taskId, "traces")
        val query = if (main) task.scope else task.scope + ("includeRelated" to "true")
        val response = transfer(ServerAddress(s.controller), listOf("api", "v1") + path, s.accessToken,
            query = query, transport = traces)
        json.decodeFromString<TaskTraceBundle>(response.bytes.decodeToString())
    }

    suspend fun networkChanged() = withContext(Dispatchers.IO) {
        client.connectionPool.evictAll()
    }

    suspend fun request(server: ServerAddress, path: List<String>, token: String? = null,
                        method: String = "GET", query: Map<String, String> = emptyMap(), body: JsonObject? = null,
                        noStore: Boolean = false): String {
        val content = body?.toString()?.toRequestBody("application/json; charset=utf-8".toMediaType())
        val response = transfer(server, path, token, method, query, content, noStore = noStore)
        return if (response.bytes.isEmpty()) "{}" else response.bytes.toString(Charsets.UTF_8)
    }

    internal suspend fun squadManifest(url: String,timeoutMs: Long): String =
        transfer(ServerAddress(url),emptyList(),null,
            transport = client.newBuilder().callTimeout(timeoutMs,TimeUnit.MILLISECONDS).build(),
            noStore = true).bytes.decodeToString()

    internal suspend fun transfer(server: ServerAddress, path: List<String>, token: String?, method: String = "GET",
        query: Map<String, String> = emptyMap(), content: RequestBody? = null, file: Boolean = false,
        cookie: String? = null, maxBytes: Long = 64L * 1024 * 1024, output: OutputStream? = null,
        transport: OkHttpClient = if (method == "GET") reads else client, noStore: Boolean = false,
        createOnly: Boolean = false, expectedDigest: String? = null,
        onHeaders: (Headers) -> Unit = {}): FilePayload = withContext(Dispatchers.IO) {
        val request = Request.Builder().url(server.url(path, query)).header("Accept", if (file) "*/*" else "application/json")
            .apply {
                if (token != null) header("Authorization", "Bearer $token")
                if (cookie != null) header("Cookie", cookie)
                if (createOnly) header("If-None-Match", "*")
                if (expectedDigest != null) header("X-File-SHA256", expectedDigest)
                if (noStore) cacheControl(CacheControl.Builder().noCache().noStore().build())
            }.method(method, content).build()
        val response = suspendCancellableCoroutine { continuation ->
            val call = lanTrust.transport(server.base, transport).newCall(request)
            if (output != null) call.timeout().clearTimeout()
            continuation.invokeOnCancellation { call.cancel() }
            call.enqueue(object : Callback {
                override fun onFailure(call: Call, e: IOException) {
                    if (continuation.isActive) continuation.resumeWithException(e)
                }
                override fun onResponse(call: Call, response: Response) {
                    continuation.resume(response) { _, value, _ -> value.close() }
                }
            })
        }
        response.use {
            if (file && it.isSuccessful && it.code != 200 && (output != null || path.take(4) == listOf("_matrix", "client", "v1", "media"))) {
                throw IOException("附件下载不完整")
            }
            if (!it.isSuccessful) {
                if (noStore) throw ApiException(it.code,"安全输入请求失败")
                val raw = it.peekBody(8192).string()
                val error = runCatching { json.parseToJsonElement(raw) as? JsonObject }.getOrNull()
                val code = error?.text("errcode")
                val retry = if (it.code == 429 || code == "M_LIMIT_EXCEEDED") {
                    // Dashboard getRateLimitRetryDelay uses a 30 s fallback and a five-minute cap.
                    val ms = (error?.get("retry_after_ms") as? JsonPrimitive)?.longOrNull
                    val seconds = it.header("Retry-After")?.toLongOrNull()
                    ms?.takeIf { value -> value > 0 }?.coerceAtMost(300_000)
                        ?: seconds?.takeIf { value -> value > 0 }?.coerceAtMost(300)?.times(1000)
                        ?: 30_000L
                } else null
                throw ApiException(it.code, error?.text("error") ?: error?.text("message") ?: it.message, code, retry)
            }
            onHeaders(it.headers)
            val body = it.body ?: return@use FilePayload(ByteArray(0), "application/octet-stream")
            val mime = body.contentType()?.toString() ?: "application/octet-stream"
            if (output != null) {
                var remaining = maxBytes
                val input = body.byteStream()
                val buffer = ByteArray(32 * 1024)
                while (true) {
                    coroutineContext.ensureActive()
                    val count = input.read(buffer)
                    if (count < 0) break
                    remaining -= count
                    if (remaining < 0) throw IOException("下载超过文件大小限制")
                    output.write(buffer, 0, count)
                }
                return@use FilePayload(ByteArray(0), mime)
            }
            val size = body.contentLength()
            if (noStore && body.source().request(32L * 1024 + 1)) throw IOException("响应超出限制")
            if (file && (size > maxBytes || body.source().request(maxBytes + 1))) {
                throw PreviewLimit(mime, size) { stream ->
                    transfer(server, path, token, query = query, file = true, cookie = cookie, maxBytes = Long.MAX_VALUE, output = stream, transport = transport)
                }
            }
            FilePayload(body.bytes(), mime)
        }
    }

    suspend fun login(matrix: String, controller: String, username: String, password: String,
                      expectedRoot: String? = null, confirm: suspend (TrustPrompt) -> Boolean = { false }): AccountSession {
        val matrixAddress = ServerAddress(matrix)
        val controllerAddress = ServerAddress(controller)
        try { lanTrust.prepare(matrixAddress.base, expectedRoot, confirm) }
        catch (failure: LoginFailure) { throw failure }
        catch (error: Exception) { throw loginFailure(LoginField.MATRIX, error) }
        val body = buildJsonObject {
            put("type", "m.login.password")
            putJsonObject("identifier") { put("type", "m.id.user"); put("user", username.trim()) }
            put("password", password); put("initial_device_display_name", deviceName)
        }
        val login = try {
            json.decodeFromString<LoginResponse>(request(matrixAddress, listOf("_matrix", "client", "v3", "login"), method = "POST", body = body))
        } catch (error: Exception) { throw loginFailure(LoginField.MATRIX, error) }
        val session = AccountSession(matrixAddress.base.toString(), controllerAddress.base.toString(), login.access_token, login.user_id)
        try { me(session) }
        catch (error: Exception) {
            withContext(NonCancellable) { withTimeoutOrNull(3000) { runCatching { logout(session) } } }
            throw loginFailure(LoginField.CONTROLLER, error)
        }
        return session
    }

    internal suspend fun controller(s: AccountSession, path: List<String>, query: Map<String, String> = emptyMap(),
        method: String = "GET", body: JsonObject? = null): String =
        request(ServerAddress(s.controller), listOf("api", "v1") + path, s.accessToken, method, query, body)
    internal suspend fun matrix(s: AccountSession, path: List<String>, method: String = "GET",
                               query: Map<String, String> = emptyMap(), body: JsonObject? = null): String =
        request(ServerAddress(s.matrix), listOf("_matrix", "client", "v3") + path, s.accessToken, method, query, body)

    suspend fun reportingTimezone(s: AccountSession, update: String? = null): ReportingTimezone =
        json.decodeFromString(controller(s, listOf("chat", "timezone"),
            method = if (update == null) "GET" else "PUT",
            body = update?.let { buildJsonObject { put("timezone", it) } }))

    suspend fun ownProfile(s: AccountSession): JsonObject =
        json.decodeFromString(matrix(s, listOf("profile", s.userId)))

    suspend fun profileAvatar(s: AccountSession): String? = try {
        json.decodeFromString<JsonObject>(matrix(s, listOf("profile", s.userId, "avatar_url"))).text("avatar_url")
    } catch (error: ApiException) {
        if (error.status == 404) null else throw error
    }

    suspend fun decideTask(s: AccountSession, card: Approval, allow: Boolean) {
        val task = requireNotNull(card.taskId)
        require(card.runtime == "task" && task.matches(Regex("[A-Za-z0-9_.-]+")) && task != "." && task != "..")
        val result = controller(s, listOf("tasks", task, "review-decision"), method = "POST", body = buildJsonObject {
            put("submissionId", card.contextId)
            put("requestId", card.requestId)
            put("eventId", card.eventId)
            put("decision", if (allow) "approved" else "rejected")
        })
        check(json.parseToJsonElement(result).jsonObject.text("status") == "submitted")
    }

    suspend fun me(s: AccountSession): Profile = json.decodeFromString(controller(s, listOf("me")))
    // Scoped Humans can join their teams without permission to enumerate platform Managers.
    suspend fun managers(s: AccountSession): List<Assistant> = try {
        json.decodeFromString<ManagerList>(controller(s, listOf("managers"))).managers
    } catch (error: ApiException) {
        if (error.status == 403) emptyList() else throw error
    }
    suspend fun workers(s: AccountSession): List<Assistant> = json.decodeFromString<WorkerList>(controller(s, listOf("workers"))).workers
    suspend fun projects(s: AccountSession): List<Project> = json.decodeFromString<ProjectList>(controller(s, listOf("projects"))).projects
    suspend fun workflow(s: AccountSession, project: Project): Workflow {
        val workflow = json.decodeFromString<Workflow>(
            controller(s, listOf("projects", project.project_id, "workflow"), project.scope + ("includeTasks" to "true")))
        if (workflow.project_id != project.project_id || (workflow.team_id.isNotEmpty() && workflow.team_id != project.team_id)) {
            throw IOException("任务所属团队或项目不匹配")
        }
        return if (workflow.team_id.isEmpty()) workflow.copy(team_id = project.team_id) else workflow
    }
    suspend fun attention(s: AccountSession, project: Project): List<AttentionItem> =
        json.decodeFromString<AttentionResponse>(controller(s, listOf("projects", project.project_id, "attention"), project.scope)).items
    suspend fun watchSnapshot(s: AccountSession): SyncResponse {
        val filter = """{"room":{"timeline":{"limit":50},"state":{"types":["m.room.name","m.room.member","m.room.encryption","m.room.power_levels"]}},"presence":{"types":[]}}"""
        return json.decodeFromString(matrix(s, listOf("sync"), query = mapOf("timeout" to "0", "filter" to filter)))
    }

    suspend fun sync(s: AccountSession, since: String?, catchUp: Boolean = false): SyncResponse {
        val query = mutableMapOf("timeout" to if (since == null || catchUp) "0" else "30000",
            "filter" to """{"room":{"timeline":{"limit":50},"state":{"lazy_load_members":true}},"presence":{"types":[]}}""")
        since?.let { query["since"] = it }
        return json.decodeFromString(matrix(s, listOf("sync"), query = query))
    }
    suspend fun roomState(s: AccountSession, room: String): List<MatrixEvent> = json.decodeFromString(matrix(s, listOf("rooms", room, "state")))
    suspend fun searchRoom(s: AccountSession, room: String, term: String, cursor: String? = null): RoomSearchPage? {
        val body = buildJsonObject {
            putJsonObject("search_categories") {
                putJsonObject("room_events") {
                    put("search_term", term)
                    put("order_by", "recent")
                    putJsonObject("filter") {
                        putJsonArray("rooms") { add(room) }
                        putJsonArray("types") { add("m.room.message") }
                        put("limit", 50)
                    }
                }
            }
        }
        val query = if (cursor == null) emptyMap() else mapOf("next_batch" to cursor)
        val response = try { matrix(s, listOf("search"), "POST", query, body) }
        catch (e: ApiException) {
            if (e.status == 404 || e.status in setOf(400, 405) &&
                e.errcode in setOf(null, "M_SEARCH_DISABLED", "M_UNRECOGNIZED", "M_INVALID_PARAM", "M_UNKNOWN")) return null
            throw e
        }
        val result = json.parseToJsonElement(response).jsonObject.obj("search_categories")?.obj("room_events")
            ?: throw IOException("未收到房间搜索结果")
        val events = result["results"]?.jsonArray.orEmpty().mapNotNull { hit ->
            val entry = hit.jsonObject.obj("result") ?: return@mapNotNull null
            json.decodeFromJsonElement<MatrixEvent>(entry).takeIf { it.room_id == room && it.event_id.isNotBlank() &&
                it.type == "m.room.message" && it.unsigned?.obj("redacted_because") == null }
        }
        return RoomSearchPage(events, result.text("next_batch")?.takeIf { it.isNotBlank() && it != cursor })
    }

    suspend fun roomEvent(s: AccountSession, room: String, event: String): MatrixEvent? =
        json.decodeFromString<MatrixEvent>(matrix(s, listOf("rooms", room, "event", event)))
            .takeIf { it.event_id == event && it.room_id == room }
    suspend fun messages(s: AccountSession, room: String, from: String?, limit: Int = 50): MessagePage =
        json.decodeFromString(matrix(s, listOf("rooms", room, "messages"), query = buildMap {
            put("dir", "b")
            put("limit", limit.toString())
            if (from != null) put("from", from)
        }))
    suspend fun join(s: AccountSession, room: String) { matrix(s, listOf("join", room), "POST", body = buildJsonObject {}) }

    suspend fun secureInput(s: AccountSession, id: String): SecureInputTicket = secureInput(s,id,null,null)

    suspend fun submitSecureInput(s: AccountSession,id: String,envelope: SecureInputEnvelope): SecureInputTicket =
        secureInput(s,id,"submit",buildJsonObject {
            put("iv",envelope.iv); put("ciphertext",envelope.ciphertext); put("wrappedKey",envelope.wrappedKey)
        })

    suspend fun deviceLogin(s: AccountSession, ticket: SecureInputTicket, action: DeviceLoginAction): DeviceLoginState {
        val provider = requireNotNull(ticket.deviceProvider)
        require(ticket.pending())
        return accountAction(s, ticket, action.path).deviceLoginState(action, provider)
    }

    private suspend fun antigravityAction(s: AccountSession, ticket: SecureInputTicket, action: String): JsonObject {
        require(ticket.isAntigravity && ticket.canEnter())
        return accountAction(s, ticket, action)
    }

    private suspend fun accountAction(s: AccountSession, ticket: SecureInputTicket, action: String): JsonObject {
        val server = ServerAddress(s.controller)
        require(server.acceptsSecureInput && secureInputId.matches(ticket.id))
        ticket.check(ticket.id, s.userId)
        val response = request(server, listOf("api", "v1", "secure-inputs", ticket.id, action),
            s.accessToken, "POST", body = buildJsonObject {}, noStore = true)
        return json.decodeFromString<JsonObject>(response)
    }

    suspend fun startAntigravity(s: AccountSession, ticket: SecureInputTicket): String {
        val link = requireNotNull(antigravityAction(s, ticket, "start").text("url"))
        require(googleAccountLink(link, "/o/oauth2/"))
        return link
    }

    suspend fun antigravitySignedIn(s: AccountSession, ticket: SecureInputTicket): Boolean =
        when (antigravityAction(s, ticket, "status")["authenticated"]) {
            JsonPrimitive(true) -> true
            JsonPrimitive(false) -> false
            else -> throw IOException("无法确认登录状态")
        }

    suspend fun logoutAntigravity(s: AccountSession, ticket: SecureInputTicket) {
        check(antigravityAction(s, ticket, "logout")["authenticated"] == JsonPrimitive(false))
    }

    suspend fun cancelSecureInput(s: AccountSession,id: String): SecureInputTicket =
        secureInput(s,id,"cancel",buildJsonObject {})

    private suspend fun secureInput(s: AccountSession,id: String,action: String?,body: JsonObject?): SecureInputTicket {
        val server = ServerAddress(s.controller)
        require(server.acceptsSecureInput && secureInputId.matches(id))
        val response = request(server,listOf("api","v1","secure-inputs",id) + listOfNotNull(action),s.accessToken,
            if (action == null) "GET" else "POST",body = body,noStore = true)
        return json.decodeFromString<SecureInputTicket>(response).also { it.check(id,s.userId) }
    }

    suspend fun deploySquad(s: AccountSession,room: String,manager: String,prompt: String,requestId: String): String {
        val current = managers(s).firstOrNull { it.name == "default" }
        if (current?.roomID != room || current.matrixUserID != manager || current.phase != "Running") {
            throw ApiException(403,"默认 Manager 未就绪")
        }
        val joined = (json.parseToJsonElement(matrix(s,listOf("joined_rooms"))) as? JsonObject)?.get("joined_rooms") as? JsonArray
        if (JsonPrimitive(room) !in joined.orEmpty()) throw ApiException(403,"当前账号未加入 Manager 私聊")
        return send(s,room,prompt,requestId,mention = manager)
    }
    suspend fun rejectInvite(s: AccountSession, room: String) { matrix(s, listOf("rooms", room, "leave"), "POST", body = buildJsonObject {}) }
    suspend fun createDirectRoom(s: AccountSession, user: String): String {
        val response = matrix(s, listOf("createRoom"), "POST", body = buildJsonObject {
            put("is_direct", true); put("preset", "trusted_private_chat"); putJsonArray("invite") { add(user) }
        })
        return (json.parseToJsonElement(response) as JsonObject).text("room_id") ?: throw IOException("服务响应缺少房间编号。")
    }
    suspend fun setDirectRooms(s: AccountSession, rooms: Map<String, List<String>>) {
        matrix(s, listOf("user", s.userId, "account_data", "m.direct"), "PUT", body = buildJsonObject {
            rooms.forEach { (user, ids) -> putJsonArray(user) { ids.forEach { add(it) } } }
        })
    }
    suspend fun send(s: AccountSession, room: String, text: String, transactionId: String,
                     mention: String? = null, extra: JsonObject = buildJsonObject {}, messageType: String = "m.text"): String {
        val group = extra.obj(GROUP_CONTROL_EVENT)
        val eventType = if (group == null) "m.room.message" else GROUP_CONTROL_EVENT
        val txn = if (group == null) transactionId else {
            val id = transactionId.replace("-", "")
            require(group.text("transaction_id") == id && id.matches(Regex("[a-f0-9]{32}")))
            require("com.agentteams.control" !in extra && "com.agentteams.answer" !in extra && "m.new_content" !in extra)
            require(messageType == "m.text" || (group.text("action") == "steer" && messageType in setOf("m.image", "m.file")))
            "agentteams_group_$id"
        }
        val response = matrix(s, listOf("rooms", room, "send", eventType, txn), "PUT", body = buildJsonObject {
            extra.forEach { (key, value) -> if (key != GROUP_CONTROL_EVENT) put(key, value) }
            group?.forEach { (key, value) -> if (key != "transaction_id") put(key, value) }
            put("msgtype", messageType); put("body", text)
            mention?.let { putJsonObject("m.mentions") { putJsonArray("user_ids") { add(it) } } }
        })
        return (json.parseToJsonElement(response) as JsonObject).text("event_id") ?: throw IOException("服务响应缺少消息编号。")
    }
    suspend fun redact(s: AccountSession, room: String, event: String, transactionId: String) {
        matrix(s, listOf("rooms", room, "redact", event, transactionId), "PUT", body = buildJsonObject {})
    }

    suspend fun markRead(s: AccountSession, room: String, event: String, receipt: String = event) {
        matrix(s, listOf("rooms", room, "read_markers"), "POST", body = buildJsonObject { put("m.fully_read", event); put("m.read", receipt) })
    }
    suspend fun logout(s: AccountSession) { matrix(s, listOf("logout"), "POST", body = buildJsonObject {}) }
}
