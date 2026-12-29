package org.agentteams.mobile.core

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import java.util.UUID

val json = Json { ignoreUnknownKeys = true; coerceInputValues = true }
fun JsonObject.text(key: String): String? = (get(key) as? JsonPrimitive)?.takeIf { it.isString }?.content
fun JsonObject.obj(key: String): JsonObject? = get(key) as? JsonObject

// A login QR carries only the active HTTPS IP origin, never a path or credentials.
fun scannedEntry(raw: String): String? {
    if (!raw.matches(Regex("""https://(?:[0-9]{1,3}(?:\.[0-9]{1,3}){3}|\[[0-9a-fA-F:]+])(?::[1-9][0-9]{0,4})?"""))) return null
    val url = runCatching { ServerAddress(raw).base }.getOrNull() ?: return null
    if (':' !in url.host && !url.host.split('.').all { it.toIntOrNull() in 0..255 && it.toInt().toString() == it }) return null
    return raw
}

class ServerAddress(raw: String) {
    val base: HttpUrl
    val usesUnencryptedHttp: Boolean get() = !base.isHttps
    init {
        val input = raw.trim()
        val authority = input.substringAfter("://", "").substringBefore('/')
        val url = input.toHttpUrlOrNull()
        require(url != null && input.startsWith("${url.scheme}://", ignoreCase = true) &&
            url.username.isEmpty() && url.password.isEmpty() &&
            url.query == null && url.fragment == null && authority.isNotBlank() && '@' !in authority &&
            input.none { it == '\\' || it.isISOControl() }) {
            "请输入完整的 HTTP 或 HTTPS 服务地址，不要包含账号、密码或查询参数。"
        }
        base = url
    }
    fun url(path: List<String>, query: Map<String, String> = emptyMap()): HttpUrl = base.newBuilder().apply {
        // Preserve a reverse proxy prefix and remove only its trailing slash.
        if (base.encodedPath.endsWith('/')) removePathSegment(base.pathSize - 1)
        path.forEach(::addPathSegment)
        query.forEach { (key, value) -> addQueryParameter(key, value) }
    }.build()
}

@Serializable data class AccountSession(
    val matrix: String,
    val controller: String,
    val accessToken: String,
    val userId: String,
    val id: String = UUID.randomUUID().toString(),
)
@Serializable data class LoginResponse(val access_token: String, val user_id: String)
@Serializable data class Profile(val name: String, val permissionLevel: Int) {
    val isPlatformAdmin: Boolean get() = permissionLevel == 1
}
@Serializable data class ModelHealthReminder(val id: String, val reason: String, val at: String, val recipient: String) {
    val detail: String get() = when (reason) {
        "network" -> "网络连接失败，请检查网关连接。"
        "timeout" -> "请求超时，请检查模型服务和网关连接。"
        "authentication" -> "身份验证失败，请检查模型凭据。"
        "billing_or_quota" -> "请检查模型服务余额和配额。"
        "rate_limit_or_quota" -> "请检查模型服务限流和配额。"
        "model_or_endpoint" -> "请检查模型名称和服务地址。"
        "upstream_unavailable" -> "模型服务暂时不可用。"
        else -> "请检查模型配置和网关连接。"
    }
}

data class ModelHealthNotice(val id: String, val title: String, val detail: String, val instant: java.time.Instant)

fun List<Assistant>.healthNotices(user: String): List<ModelHealthNotice> {
    if (user.isEmpty()) return emptyList()
    return flatMap { manager ->
        manager.modelHealthReminders.mapNotNull { item ->
            if (item.recipient != user || item.id.isEmpty()) return@mapNotNull null
            val at = runCatching { java.time.Instant.parse(item.at) }.getOrNull() ?: return@mapNotNull null
            ModelHealthNotice(item.id, manager.name + " · 模型健康检查失败", item.detail, at)
        }
    }.distinctBy { it.id }.sortedByDescending { it.instant }
}

@Serializable data class Assistant(
    val name: String,
    val phase: String = "",
    val runtime: String = "",
    val matrixUserID: String = "",
    val roomID: String = "",
    val role: String = "",
    val leaderDMRoomID: String = "",
    val team: String? = null, val skills: List<String> = emptyList(),
    val state: String? = null,
    val agentStatus: String? = null,
    val runningTaskCount: Int? = null,
    val modelHealthReminders: List<ModelHealthReminder> = emptyList(),
) { val id: String get() = matrixUserID.ifEmpty { name } }
@Serializable data class ManagerList(val managers: List<Assistant> = emptyList())
@Serializable data class WorkerList(val workers: List<Assistant> = emptyList())
@Serializable data class ProjectList(val projects: List<Project> = emptyList())
@Serializable data class Project(val project_id: String, val title: String, val status: String, val team_id: String = "") {
    val id: String get() = "$team_id/$project_id"
    val scope: Map<String, String> get() = if (team_id.isEmpty()) emptyMap() else mapOf("team" to team_id)
}

enum class TaskStage(val label: String) {
    PENDING("待办"), ASSIGNED("已派发"), ACTIVE("进行中"), REVIEW("待验收"), REVISION("需修订"),
    COMPLETED("已完成"), BLOCKED("阻塞"), PAUSED("已暂停"), FAILED("失败"), CANCELLED("已取消"), UNKNOWN("未知状态");
    companion object {
        fun from(status: String): TaskStage = when (status) {
            "pending", "planned", "planning", "prepared", "waiting" -> PENDING
            "assigned", "delegated" -> ASSIGNED
            "acknowledged", "in_progress", "in-progress", "running", "active" -> ACTIVE
            "submitted" -> REVIEW
            "revision" -> REVISION
            "completed", "success", "done" -> COMPLETED
            "blocked" -> BLOCKED
            "paused" -> PAUSED
            "failed", "error" -> FAILED
            "cancelled", "canceled" -> CANCELLED
            else -> UNKNOWN
        }
    }
}
data class BoardTask(
    val id: String, val taskId: String, val projectId: String, val teamId: String,
    val title: String, val projectTitle: String, val status: String,
    val assignee: String, val roomId: String?, val summary: String?,
    val executionRoomId: String? = null, val sourceRoomId: String? = null,
    val parentTaskId: String? = null, val dependencies: List<String> = emptyList(), val kind: String? = null,
    val created: String = "", val runId: String = "", val mainTaskId: String? = null, val revisionOf: String? = null,
    val workflowRooms: Set<String> = emptySet(), val finished: String? = null,
    val persist: PersistWatch? = null,
) {
    fun fromRoom(room: String) = sourceRoomId == room || room in workflowRooms
    val stage: TaskStage get() = TaskStage.from(status)
    val scope: Map<String, String> get() = if (teamId.isEmpty()) emptyMap() else mapOf("team" to teamId)
    val canCancel: Boolean get() = stage in setOf(TaskStage.PENDING, TaskStage.ASSIGNED, TaskStage.ACTIVE, TaskStage.REVIEW, TaskStage.PAUSED) &&
        kind == "main"
    val traceTaskId: String get() = mainTaskId ?: parentTaskId ?: taskId
}

private val projectDate = Regex("20[0-9]{6}")
fun BoardTask.activityTime(rooms: Map<String, Long>): Long {
    val started = created.takeIf { it.isNotBlank() }?.let { runCatching { java.time.Instant.parse(it).toEpochMilli() }.getOrNull() }
    val date = projectDate.find(projectId)?.value?.let {
        runCatching { java.time.LocalDate.parse(it, java.time.format.DateTimeFormatter.BASIC_ISO_DATE)
            .atStartOfDay(java.time.ZoneId.systemDefault()).toInstant().toEpochMilli() }.getOrNull()
    }
    return maxOf(rooms[executionRoomId] ?: 0L, started ?: 0L, date ?: 0L)
}

@Serializable data class Workflow(
    val project_id: String, val title: String, val status: String,
    val team_id: String = "", val source_room_id: String = "",
    val reply_route: JsonObject = JsonObject(emptyMap()),
    val nodes: List<Node> = emptyList(), val tasks_detail: List<Detail> = emptyList(), val edges: List<Edge> = emptyList(),
) {
    @Serializable data class Edge(val source: String, val target: String)
    @Serializable data class Node(val id: String, val name: String, val status: String, val assignee: String = "", val parent_task_id: String? = null)
    @Serializable data class Detail(
        val task_id: String, val status: String = "", val assigned_to: String = "",
        val room_id: String = "", val source_room_id: String = "", val summary: String? = null,
        val parent_task_id: String? = null, val depends_on: List<String>? = null, val task_kind: String? = null, val project_id: String = "",
    )
    val boardTasks: List<BoardTask> get() = nodes.map { node ->
        val detail = tasks_detail.firstOrNull { it.task_id == node.id && (it.project_id.isBlank() || it.project_id == project_id) }
        val execution = matrixRoomId(detail?.room_id)
        val route = reply_route.takeIf { it.text("channel") == "matrix" }
        val rooms = listOf(detail?.source_room_id, source_room_id, route?.text("target_session"),
            reply_route.takeIf { it.text("channel") in setOf(null, "matrix") }?.text("room_id")).mapNotNull(::matrixRoomId)
        val origin = rooms.firstOrNull()
        BoardTask("$team_id/$project_id/${node.id}", node.id, project_id, team_id, node.name, title,
            detail?.status?.takeIf { it.isNotEmpty() } ?: node.status,
            listOf(detail?.assigned_to, node.assignee).firstOrNull { !it.isNullOrEmpty() } ?: "未分配",
            execution ?: origin, detail?.summary, execution, origin, detail?.parent_task_id ?: node.parent_task_id,
            detail?.depends_on ?: edges.filter { it.target == node.id }.map { it.source }, detail?.task_kind, workflowRooms = rooms.toSet())
    }
}

internal fun matrixRoomId(raw: String?): String? = raw?.removePrefix("room:")?.takeIf { it.startsWith("!") }

@Serializable data class AttentionResponse(val items: List<AttentionItem> = emptyList())
@Serializable data class AttentionItem(
    val task_id: String, val task_title: String, val room_id: String = "", val kind: String,
    val question: String, val event_id: String = "", val resolved: Boolean,
)
@Serializable internal data class TeamAttention(val items: List<Row> = emptyList()) {
    @Serializable data class Row(val taskId: String, val roomId: String? = null, val kind: String,
        val question: String, val eventId: String? = null, val resolved: Boolean)
}
data class WorkItem(val team: String, val item: AttentionItem) {
    constructor(project: Project, item: AttentionItem): this(project.title, item)
    val id: String get() = "$team/${item.task_id}/${item.event_id.ifEmpty { item.kind }}"
}
