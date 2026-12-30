package org.agentteams.mobile.core

import kotlinx.serialization.Serializable
import kotlinx.serialization.decodeFromString
import kotlinx.serialization.json.*
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.RequestBody
import okio.BufferedSink
import java.io.IOException
import java.io.OutputStream
import java.security.MessageDigest
import java.text.Collator
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

@Serializable data class Team(
    val name: String, val teamName: String? = null, val admin: Member? = null,
    val humanMembers: List<Member> = emptyList(), val members: List<Member> = emptyList(),
    val workerMembers: List<Member> = emptyList(), val leaderName: String = "",
    val teamRoomID: String = "", val leaderDMRoomID: String = "",
    val description: String = "", val leaderResponsibilities: String = "", val workerNames: List<String> = emptyList(),
) {
    @Serializable data class Member(val name: String, val role: String? = null, val matrixUserID: String? = null, val matrixUserId: String? = null,
        val runtime: String = "", val skills: List<String> = emptyList())
    val title: String get() = teamName?.takeIf(String::isNotEmpty) ?: name
    fun matches(teamId: String?) = teamId != null && (name == teamId || teamName == teamId)
    fun isAdmin(profile: Profile?, userId: String?): Boolean {
        val owner = admin ?: return false
        val matrix = (owner.matrixUserId ?: owner.matrixUserID)?.takeIf(String::isNotEmpty)
        return if (matrix != null && userId != null) matrix == userId else owner.name == profile?.name
    }
}

@Serializable data class TeamList(val teams: List<Team> = emptyList())

@Serializable data class PersistWatch(
    val mode: String, val state: String, val generation: String, val goal: String = "",
    val checkedAt: String? = null, val details: Details? = null,
    val deadline: String? = null, val maxTokens: Long? = null, val tokensUsed: Long? = null,
) {
    @Serializable data class Details(val done: Int = 0, val total: Int = 0)
    val expired get() = state == "expired" || deadline?.let { PersistLimits.instant(it)?.isAfter(Instant.now()) == false } == true
    val needsBudget get() = state == "budget_reached" || (tokensUsed != null && maxTokens != null && tokensUsed >= maxTokens)
    val paused get() = expired || state == "budget_reached"
    val canResume get() = paused && generation.isNotBlank()
    val reason: String? get() = when {
        state == "budget_reached" -> "Token 预算已用尽"
        expired -> "已到截止时间"
        state == "usage_unavailable" -> "Token 用量暂不可用"
        else -> null
    }
    val limitSummary get() = listOfNotNull(
        deadline?.let {
            val local = PersistLimits.instant(it)?.atZone(ZoneId.systemDefault())
            "截止 " + (local?.format(DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm z")) ?: it)
        },
        maxTokens?.let { "Token 已用 ${tokensUsed ?: "未知"} / $it" },
    ).joinToString(" · ")
    val label get() = if (paused) "已暂停" else when (state) {
        "usage_unavailable" -> "用量暂不可用"
        "pending" -> "等待首次巡检"
        "checking" -> "核对目标"
        "unavailable" -> "暂时不可用"
        else -> details?.takeIf { it.total > 0 }?.let { "步骤 ${it.done}/${it.total}" } ?: "跟进中"
    }
}

object PersistLimits {
    internal fun instant(value: String) = runCatching { Instant.parse(value) }.getOrNull()

    fun validate(watch: PersistWatch?, deadline: String?, maxTokens: Long?): String? {
        if (watch != null && watch.generation.isBlank()) return "请刷新任务后重试"
        val end = deadline ?: watch?.deadline
        if ((watch?.expired == true && deadline == null) ||
            (end != null && instant(end)?.isAfter(Instant.now()) != true)) return "请选择未来的截止时间"
        val total = maxTokens ?: watch?.maxTokens
        if (total != null && total !in 1L..9_007_199_254_740_991L) return "请输入有效的正整数 Token 总预算"
        val used = watch?.tokensUsed ?: if (watch?.needsBudget == true) watch.maxTokens else null
        if ((watch?.needsBudget == true && maxTokens == null) ||
            (total != null && used != null && total <= used)) return "Token 总预算必须大于已用量"
        return null
    }
}

@Serializable data class TaskList(val tasks: List<Record> = emptyList(), val complete: Boolean = true,
    val next_from: Int? = null, val has_more: Boolean = false) {
    val history get() = tasks.filter { it.task_kind == "history" && it.main_task_id == it.task_id }
    @Serializable data class Record(
        val task_id: String, val title: String, val status: String, val assigned_to: String = "",
        val project_id: String = "", val team_id: String = "", val main_task_id: String? = null,
        val parent_task_id: String? = null, val task_kind: String? = null, val depends_on: List<String>? = null,
        val room_id: String? = null, val source_room_id: String? = null, val spec: String? = null,
        val created_at: String = "", val run_id: String = "", val revision_of: String? = null,
        val completed_at: String? = null, val cancelled_at: String? = null, val persist: PersistWatch? = null,
        val workbenches: List<String>? = null, val legacy_status: String? = null,
    ) {
        fun boardTask(project: Project?, previous: BoardTask?): BoardTask {
            val room = matrixRoomId(room_id) ?: previous?.executionRoomId
            val source = matrixRoomId(source_room_id) ?: previous?.sourceRoomId
            val parent = listOfNotNull(parent_task_id, main_task_id).firstOrNull { it.isNotEmpty() && it != task_id }
            return BoardTask("$team_id/$project_id/$task_id", task_id, project_id, team_id, title,
                project?.title ?: project_id.ifEmpty { "独立任务" }, if (task_kind == null) previous?.status ?: status else status,
                assigned_to.ifEmpty { previous?.assignee ?: "未分配" },
                room ?: source, previous?.summary ?: spec, room, source, parent ?: previous?.parentTaskId,
                depends_on ?: previous?.dependencies.orEmpty(), task_kind, created_at, run_id, main_task_id?.takeIf { it.isNotBlank() }, revision_of,
                previous?.workflowRooms.orEmpty(), completed_at ?: cancelled_at, persist)
        }
    }
}

enum class TaskWorkbench(val key: String, val title: String, private vararg val extensions: String) {
    DEVELOPMENT("development", "研发", "patch","diff","zip","tar","gz","go","py","rs","swift","kt","java","js","jsx","ts","tsx","vue","html","css","json","yaml","yml","sh","sql"),
    PPT("ppt", "PPT 审稿", "ppt","pptx","pdf"),
    VIDEO("video", "视频审片", "mp4","mov","m4v","webm"),
    MUSIC("music", "音乐制作", "mp3","wav","flac","m4a","ogg","aac");

    fun accepts(file: TaskFile) = !file.sensitive && file.displayName.substringAfterLast('.', "").lowercase() in extensions

    companion object {
        private val hints = mapOf(
            DEVELOPMENT to Regex("""研发|开发|编程|代码|重构|单元测试|前端|后端|修复.{0,10}(问题|缺陷|故障|报错|崩溃)|\b(bugfix|bug|coding|refactor|implement|github|git|repository|pull request|fix (a |the )?(crash|regression))\b|\.(tsx?|jsx?|go|py|rs|java|vue|swift|kt|patch|diff)\b"""),
            PPT to Regex("""ppt|演示稿|演示文稿|幻灯片|slides?|powerpoint"""),
            VIDEO to Regex("""视频|短剧|分镜|成片|剪辑|审片|video|storyboard"""),
            MUSIC to Regex("""音乐|配乐|一首歌|写歌|改歌|歌曲|作曲|编曲|音轨|\b(song|music|soundtrack)\b"""),
        )

        fun suggested(tags: List<String>?, title: String, spec: String?, files: List<TaskFile> = emptyList()): List<TaskWorkbench> {
            if (tags != null) return selected(tags)
            val text = (title + "\n" + spec.orEmpty()).lowercase()
            return entries.filter { desk ->
                hints.getValue(desk).containsMatchIn(text) || files.any {
                    desk.accepts(it) && it.displayName.substringAfterLast('.').lowercase() !in
                        setOf("pdf", "zip", "tar", "gz", "json", "yaml", "yml")
                }
            }
        }

        fun selected(tags: List<String>?) = entries.filter { it.key in tags.orEmpty() }
    }
}

fun BoardTask.withMetadata(detail: TaskMetadata?): BoardTask {
    if (detail == null || kind == null) return this
    val phase = detail.status?.takeUnless { TaskStage.from(it) == TaskStage.UNKNOWN } ?: status
    val paused = kind == "main" && detail.persist?.paused == true &&
        phase in setOf("planned", "assigned", "in_progress", "submitted", "paused")
    return copy(status = if (paused) "paused" else phase, persist = detail.persist)
}

@Serializable data class TaskMetadata(
    val status: String? = null, val spec: String? = null, val summary: String? = null,
    val result_summary: String? = null, val history: List<Transition> = emptyList(), val room_id: String? = null,
    val created_at: String? = null, val completed_at: String? = null, val result_status: String? = null,
    val task_origin: JsonObject? = null,
    val requester: String? = null,
    val task_id: String? = null, val main_task_id: String? = null, val team_id: String = "", val project_id: String = "",
    val title: String? = null, val assigned_to: String? = null,
    val submission_id: String? = null, val submitted_at: String? = null, val reviewed_at: String? = null,
    val task_review: JsonObject? = null, val cancelled_at: String? = null, val cancel_reason: String? = null,
    val persist: PersistWatch? = null,
    val workbenches: List<String>? = null,
) {
    @Serializable data class Transition(val ts: String? = null, val actor: String? = null, val action: String? = null,
        val to: String? = null, val note: String? = null, val from: String? = null, val seq: Int? = null)
    val cancellationReason get() = cancel_reason?.takeIf { status == "cancelled" && it.isNotBlank() }
    val reviewNote get() = task_review?.takeIf {
        !submission_id.isNullOrBlank() && it.text("submissionId") == submission_id && status != null && it.text("status") == status
    }?.text("note")?.takeIf(String::isNotBlank)
    val initiatedBy get() = task_origin?.text("requester")?.takeIf(String::isNotBlank) ?: requester
    val originRoomId: String? get() = matrixRoomId(task_origin?.text("room_id"))
    fun originEvent(room: String) = task_origin?.takeIf { originRoomId == room }
        ?.text("event_id")?.takeIf(String::isNotBlank)
    val executionRoomId: String? get() = matrixRoomId(room_id)
}

@Serializable data class TaskTraceBundle(
    val traces: List<Trace> = emptyList(), val gaps: List<String> = emptyList(), val retrieval_complete: Boolean = true,
) {
    @Serializable data class Trace(val task_id: String? = null, val trace: JsonObject, val observations: List<JsonObject> = emptyList())
}

@Serializable data class ArchiveStatus(val archived: Boolean = false, val is_task_room: Boolean = false, val can_archive: Boolean = false, val can_delete: Boolean = false)
@Serializable data class ArchivedRoom(val room_id: String, val name: String? = null, val can_archive: Boolean = false, val room_meta: JsonObject? = null, val can_delete: Boolean = false)
@Serializable data class ArchivedRooms(val rooms: List<ArchivedRoom> = emptyList())
@Serializable data class WorkspaceFile(val name: String, val type: String = "file", val size: Long? = null,
    @kotlinx.serialization.Transient val reference: FileReference? = null) {
    val isDirectory: Boolean get() = type == "directory"
}
@Serializable data class WorkspaceFiles(val entries: List<WorkspaceFile> = emptyList())
@Serializable data class TaskFile(val name: String, val artifactId: String? = null, val version: String? = null,
    val size: Long? = null, val sensitive: Boolean = false, val kind: String? = null) {
    val displayName get() = name.substringAfterLast('/')
    val directory get() = name.substringBeforeLast('/', "")
}
@Serializable data class TaskFiles(val files: List<TaskFile> = emptyList())
data class FilePayload(val bytes: ByteArray, val mime: String)

// Some servers assign video/mp2t to TypeScript. Keep binary transport streams in the player.
fun FilePayload.previewAsVideo(name: String): Boolean {
    if (isVideoFile(name)) return true
    if (!mime.startsWith("video/", ignoreCase = true)) return false
    if (!name.endsWith(".ts", ignoreCase = true)) return true
    val sample = bytes.decodeToString(endIndex = minOf(bytes.size, 8192))
    val prefix = if (bytes.size > 8192) sample.removeSuffix("\uFFFD") else sample
    return prefix.any { it == '\uFFFD' || (it.isISOControl() && !it.isWhitespace()) }
}

// Harness common/task_native.py emits the Dashboard collaboration hash in acceptance messages.
private val collaboration = Regex("""\[[^\]]+\]\(#workbench/tasks/([^/]+)/collaboration\?room=([^)]*)\)""")
data class TaskLink(val id: String, val room: String, val markdown: String) {
    fun resolve(source: String, tasks: List<BoardTask>) = tasks.singleOrNull {
        it.taskId == id && it.executionRoomId == room && (it.sourceRoomId == source || source == room)
    }
}
internal val artifactDigest = Regex("[a-f0-9]{64}")
private val artifactTask = Regex("[a-zA-Z0-9][a-zA-Z0-9._-]*")
private val ChatMessage.warning get() = content.obj("org.agentteams.task_artifact")?.takeIf {
    it["sensitive"] == JsonPrimitive(true) ||
        (it["referenceOnly"] == JsonPrimitive(true) && it.text("kind") == "output" &&
            content.text("msgtype") == "m.notice" && it.text("sha256") == it.text("version"))
}

val ChatMessage.flaggedArtifact: TaskFile? get() {
    val data = warning ?: return null
    if (data.text("team").isNullOrBlank() || !artifactTask.matches(data.text("taskId").orEmpty())) return null
    if ("kind" in data && data.text("kind") != "output") return null
    val name = data.text("name") ?: return null
    if ('\\' in name || name.any(Char::isISOControl) || name.split('/').any { it.isBlank() || it == "." || it == ".." }) return null
    val id = data.text("artifactId")?.takeIf(artifactDigest::matches) ?: return null
    val version = data.text("version")?.takeIf(artifactDigest::matches) ?: return null
    if ("sha256" in data && data.text("sha256") != version) return null
    return TaskFile(name, id, version, (data["size"] as? JsonPrimitive)?.longOrNull, sensitive = data["sensitive"] == JsonPrimitive(true))
}

val ChatMessage.hasFile get() = attachment != null || flaggedArtifact != null

fun ChatMessage.artifactOwner(room: String, tasks: List<BoardTask>): BoardTask? {
    val artifact = content.obj("org.agentteams.task_artifact") ?: return null
    val id = artifact.text("taskId") ?: return null
    if (flaggedArtifact == null && (attachment == null || artifact.text("kind") != "output")) return null
    val team = artifact.text("team")
    return tasks.singleOrNull {
        it.taskId == id && (team == null || team == it.teamId) && (room == it.sourceRoomId || room == it.executionRoomId)
    }
}

fun taskLink(body: String): TaskLink? {
    if ("#workbench/tasks/" !in body) return null
    val match = collaboration.find(body) ?: return null
    return try {
        val id = java.net.URLDecoder.decode(match.groupValues[1], "UTF-8")
        val room = java.net.URLDecoder.decode(match.groupValues[2], "UTF-8")
        TaskLink(id, room, match.value)
    } catch (_: IllegalArgumentException) { null }
}

fun SyncResponse.hasTaskDispatch(agents: Set<String>) = rooms.join.values.any { room ->
    room.timeline.events.any { event ->
        if (event.type != "m.room.message" || event.sender !in agents) false
        else {
            val notification = event.content.obj("org.agentteams.coordination")?.obj("channel_meta")?.obj("teamharness_coordination")
            (!notification?.text("task_id").isNullOrBlank() && notification?.text("kind") in setOf("task_submitted", "task_assigned")) ||
                taskLink(event.content.text("body").orEmpty()) != null
        }
    }
}

val ChatMessage.quotedBody: String get() {
    val text = displayBody
    val link = taskLink(text) ?: return text
    return text.replace(link.markdown, "").trim().ifEmpty { "查看任务" }
}

fun taskTopology(task: BoardTask, tasks: List<BoardTask>): List<List<BoardTask>> {
    val scope = tasks.filter { it.teamId == task.teamId && it.projectId == task.projectId }
    val indexed = scope.associateBy { it.taskId }
    var parent = task
    val visited = mutableSetOf<String>()
    while (visited.add(parent.taskId)) parent = indexed[parent.parentTaskId] ?: break
    val included = parent.subtasks(scope).mapTo(mutableSetOf(parent.taskId)) { it.taskId }
    val remaining = indexed.values.filter { it.taskId in included }.toMutableList()
    val placed = mutableSetOf<String>()
    val rows = mutableListOf<List<BoardTask>>()
    while (remaining.isNotEmpty()) {
        val row = remaining.filter { item ->
            (item.dependencies + listOfNotNull(item.parentTaskId)).all { it !in included || it in placed }
        }.ifEmpty { remaining.toList() }
        rows += row
        placed += row.map { it.taskId }
        remaining.removeAll(row)
    }
    return rows
}

fun safeFilename(filename: String) = displayFilename(filename).take(150)

fun displayFilename(filename: String): String {
    val name = filename.replace('\\', '/').substringAfterLast('/').filterNot(Char::isISOControl)
    return name.takeUnless { it.isEmpty() || it == "." || it == ".." } ?: "附件"
}

val ChatMessage.attachment: String? get() = content.text("url")?.takeIf {
    warning == null && it.startsWith("mxc://") && content.text("msgtype") in setOf("m.file", "m.image", "m.audio", "m.video")
}

val ChatMessage.videoAttachment: Boolean get() = attachment != null && (
    content.text("msgtype") == "m.video" ||
        (content.text("msgtype") == "m.file" && content.obj("info")?.text("mimetype")?.startsWith("video/", ignoreCase = true) == true)
    )

suspend fun ApiClient.teams(s: AccountSession): List<Team> =
    json.decodeFromString<TeamList>(controller(s, listOf("teams"))).teams
        .sortedWith(compareBy(Collator.getInstance(), Team::title).thenBy(Team::name))
suspend fun ApiClient.taskHistory(s: AccountSession): List<TaskList.Record> {
    val result = mutableListOf<TaskList.Record>()
    var from = 0
    while (true) {
        val page = json.decodeFromString<TaskList>(controller(s, listOf("tasks"), mapOf(
            "scope" to "archived", "limit" to "200", "from" to from.toString())))
        result += page.history
        if (!page.has_more) return result
        from = page.next_from?.takeIf { it > from } ?: error("历史任务分页信息无效")
    }
}

suspend fun ApiClient.tasks(s: AccountSession): TaskList = json.decodeFromString(controller(s, listOf("tasks")))
suspend fun ApiClient.taskMeta(s: AccountSession, task: BoardTask): TaskMetadata =
    json.decodeFromString(controller(s, listOf("tasks", task.taskId, "meta"), task.scope))
suspend fun ApiClient.setPersist(
    s: AccountSession, task: BoardTask, mode: String, goal: String = "",
    generation: String? = null, deadline: String? = null, maxTokens: Long? = null,
): PersistWatch? {
    require(task.kind == "main" && mode in setOf("off", "follow_up"))
    require(generation == null || generation.isNotBlank()) { "请刷新任务后重试" }
    task.persist?.let { watch ->
        require(generation == watch.generation && (mode == "off" || goal == watch.goal)) { "目标已变化，请刷新任务" }
    }
    if (mode == "follow_up") PersistLimits.validate(task.persist, deadline, maxTokens)?.let { error(it) }
    val response = controller(s, listOf("tasks", task.taskId, "persist"), task.scope, "POST",
        buildJsonObject {
            put("mode", mode)
            generation?.let { put("generation", it) }
            if (mode == "follow_up") {
                put("goal", goal)
                deadline?.let { put("deadline", it) }
                maxTokens?.let { put("maxTokens", it) }
            }
        })
    val saved = json.parseToJsonElement(response).jsonObject.getValue("task").jsonObject
    val watch = saved["persist"]?.takeUnless { it is JsonNull }?.let { json.decodeFromJsonElement<PersistWatch>(it) }
    check(saved.text("id") == task.taskId && saved.text("team") == task.teamId &&
        (watch?.mode ?: "off") == mode && (mode == "off" || (
            (goal.isEmpty() || watch?.goal == goal) && (maxTokens == null || watch?.maxTokens == maxTokens) &&
            (deadline == null || watch?.deadline?.let(PersistLimits::instant) == PersistLimits.instant(deadline))))) { "无法确认持续模式，请刷新" }
    return watch
}

suspend fun ApiClient.cancelTask(s: AccountSession, task: BoardTask, reason: String): String? {
    require(reason.isNotBlank() && task.canCancel) { "请填写取消原因并确认任务尚未结束" }
    val path = listOf("tasks", task.taskId, "cancel")
    val response = controller(s, path, task.scope, "POST", buildJsonObject { put("reason", reason) })
    return (json.parseToJsonElement(response) as? JsonObject)?.text("projection")
}
suspend fun ApiClient.archiveStatus(s: AccountSession, room: String): ArchiveStatus =
    json.decodeFromString(controller(s, listOf("task-rooms", room, "archive")))
suspend fun ApiClient.archivedRooms(s: AccountSession): List<ArchivedRoom> =
    json.decodeFromString<ArchivedRooms>(controller(s, listOf("task-rooms", "archived"))).rooms
suspend fun ApiClient.deleteArchived(s: AccountSession, room: String): Int {
    val status = archiveStatus(s, room)
    check(status.is_task_room && status.archived && status.can_delete) { "房间状态或权限已变化，无法删除" }
    val response = controller(s, listOf("task-rooms", room, "delete"), method = "POST", body = buildJsonObject {})
    val result = json.parseToJsonElement(response) as? JsonObject
    check(result?.get("deleted") == JsonPrimitive(true)) { "服务端未确认删除，请刷新归档列表" }
    return (result["failed_to_kick_users"] as? JsonArray)?.size ?: 0
}
suspend fun ApiClient.setArchived(s: AccountSession, room: String, archived: Boolean) {
    controller(s, listOf("task-rooms", room, if (archived) "archive" else "unarchive"), method = "POST", body = buildJsonObject {})
    val status = json.parseToJsonElement(controller(s, listOf("task-rooms", room, "archive"))) as? JsonObject
    check(status?.get("is_task_room") == JsonPrimitive(true) && status["archived"] == JsonPrimitive(archived)) { "房间归档状态未更新，请刷新后重试" }
}
// Dashboard document-preview.ts, preview-limit.ts and files/file-detail.tsx use separate inline limits.
fun isVideoFile(name: String) = name.substringAfterLast('.', "").lowercase() in setOf("mp4", "mov", "m4v", "webm")
fun isAudioFile(name: String) = name.substringAfterLast('.', "").lowercase() in setOf("mp3", "wav", "flac", "m4a", "ogg", "aac")

internal fun previewBytes(name: String, workspace: Boolean = false): Long {
    val ext = name.substringAfterLast('.', "").lowercase()
    val mib = when {
        ext in setOf("pdf", "ppt", "pptx") -> 50L
        isVideoFile(name) || isAudioFile(name) || ext in setOf("jpg", "jpeg", "png", "gif", "webp") -> 64L
        ext == "html" || ext == "htm" -> 5L
        workspace -> 1L
        else -> 5L
    }
    return mib shl 20
}

suspend fun ApiClient.taskFiles(s: AccountSession, task: BoardTask): List<TaskFile> =
    json.decodeFromString<TaskFiles>(controller(s, listOf("tasks", task.taskId, "files"), task.scope)).files
        .filterNot { it.kind == "input" }
private fun TaskFile.query(task: BoardTask) = task.scope + buildMap {
    put("name", name)
    artifactId?.let { put("artifactId", it) }
    version?.let { put("version", it) }
}

suspend fun ApiClient.taskFileSensitive(s: AccountSession, task: BoardTask, file: TaskFile): Boolean {
    if (file.sensitive) return true
    // Older task records only report content sensitivity on the bounded text view.
    if (file.name.substringAfterLast('.').lowercase() in setOf("jpg", "jpeg", "png", "gif", "webp", "bmp", "avif", "pdf", "ppt", "pptx")) return false
    val text = try {
        controller(s, listOf("tasks", task.taskId, "files"), file.query(task) + ("view" to "text"))
    } catch (e: ApiException) {
        if (e.status == 415) return false
        throw e
    }
    return json.parseToJsonElement(text).jsonObject["sensitive"] == JsonPrimitive(true)
}

suspend fun ApiClient.taskFile(s: AccountSession, task: BoardTask, file: TaskFile, output: OutputStream? = null): FilePayload =
    transfer(ServerAddress(s.controller), listOf("api", "v1", "tasks", task.taskId, "files"), s.accessToken,
        query = file.query(task), file = true, output = output, transport = fileReads,
        maxBytes = if (output == null) previewBytes(file.name) else file.size?.takeIf { it >= 0 } ?: Long.MAX_VALUE)
suspend fun ApiClient.workspaceFiles(s: AccountSession, human: String, directory: List<String>): List<WorkspaceFile> =
    json.decodeFromString<WorkspaceFiles>(controller(s, listOf("humans", human, "files") + directory,
        if (directory.isEmpty()) emptyMap() else mapOf("list" to "1"))).entries
suspend fun ApiClient.workspaceFile(s: AccountSession, human: String, path: List<String>, preview: Boolean = false,
                                    output: OutputStream? = null): FilePayload =
    transfer(ServerAddress(s.controller), listOf("api", "v1", "humans", human, "files") + path, s.accessToken, file = true,
        output = output, maxBytes = if (output != null) Long.MAX_VALUE else if (preview) previewBytes(path.last(), workspace = true) else 64L shl 20)
suspend fun ApiClient.attachment(s: AccountSession, mxc: String, thumbnail: Boolean = false): FilePayload {
    val parts = mxc.removePrefix("mxc://").split('/')
    require(mxc.startsWith("mxc://") && parts.size == 2 && parts.none { it.isEmpty() || it == "." || it == ".." }) { "附件地址无效" }
    return transfer(ServerAddress(s.matrix), listOf("_matrix", "client", "v1", "media", "download") + parts, s.accessToken, file = true,
        maxBytes = (if (thumbnail) 4L else 64L) * 1024 * 1024)
}
suspend fun ApiClient.saveAttachment(s: AccountSession, human: String, message: ChatMessage,
    original: FilePayload? = null): List<String> {
    val url = message.attachment ?: throw IOException("附件地址无效")
    val file = original ?: attachment(s, url)
    val id = MessageDigest.getInstance("SHA-256").digest(message.id.toByteArray()).take(8).joinToString("") { "%02x".format(it) }
    val path = listOf("api", "v1", "humans", human, "files", "聊天附件", "$id-${safeFilename(message.content.text("filename") ?: message.body)}")
    val response = transfer(ServerAddress(s.controller), path, s.accessToken, "PUT",
        content = file.bytes.toRequestBody(file.mime.toMediaTypeOrNull()))
    val receipt = json.parseToJsonElement(response.bytes.decodeToString()) as? JsonObject
    if (receipt?.text("path") != path.takeLast(3).joinToString("/") ||
        (receipt["size"] as? JsonPrimitive)?.intOrNull != file.bytes.size) {
        throw IOException("保存结果与原文件不符，请在我的文件中核对")
    }
    return path.takeLast(2)
}

class AttachmentDraft(val name: String, val file: FilePayload) {
    internal data class Upload(val sessionId: String, val room: String, val uri: String)
    internal var uploaded: Upload? = null
}

private suspend fun ApiClient.uploadFile(s: AccountSession, name: String, file: FilePayload, onProgress: (Int) -> Unit): String {
    require(file.bytes.size <= 64 * 1024 * 1024) { "文件超过 64 MB" }
    val upload = object : RequestBody() {
        override fun contentType() = file.mime.toMediaTypeOrNull()
        override fun contentLength() = file.bytes.size.toLong()
        override fun writeTo(sink: BufferedSink) {
            var offset = 0
            var last = 0
            while (offset < file.bytes.size) {
                val count = minOf(file.bytes.size - offset, 64 * 1024)
                sink.write(file.bytes, offset, count)
                offset += count
                val percent = (offset * 100L / file.bytes.size).toInt()
                if (percent > last) onProgress(percent)
                last = percent
            }
        }
    }
    val response = transfer(ServerAddress(s.matrix), listOf("_matrix", "media", "v3", "upload"), s.accessToken,
        "POST", mapOf("filename" to name), upload)
    return (json.parseToJsonElement(response.bytes.toString(Charsets.UTF_8)) as? JsonObject)?.text("content_uri")
        ?.takeIf { it.startsWith("mxc://") } ?: throw IOException("上传响应缺少附件地址")
}

suspend fun ApiClient.sendFile(s: AccountSession, room: String, draft: AttachmentDraft, transactionId: String, mention: String?,
                               caption: String = "", fields: JsonObject = buildJsonObject {},
                               canSend: () -> Boolean = { true }, onProgress: (Int) -> Unit = {}): Boolean {
    require("m.new_content" !in fields && fields.obj("m.relates_to")?.text("rel_type") != "m.replace") {
        "编辑文字消息时不能附带文件"
    }
    val name = safeFilename(draft.name)
    val file = draft.file
    val uri = draft.uploaded?.takeIf { it.sessionId == s.id && it.room == room }?.uri
        ?: uploadFile(s, name, file, onProgress).also { draft.uploaded = AttachmentDraft.Upload(s.id, room, it) }
    val extra = buildJsonObject {
        fields.forEach { (key, value) -> put(key, value) }
        put("url", uri); put("filename", name)
        putJsonObject("info") { put("size", file.bytes.size); put("mimetype", file.mime) }
    }
    if (!canSend()) return false
    send(s, room, caption.ifBlank { name }, transactionId, mention, extra, if (file.mime.startsWith("image/")) "m.image" else "m.file")
    return true
}

@Serializable data class ReminderSettings(val owner: String, val revision: String, val roomId: String, val context: Context) {
    @Serializable data class Context(val enabled: Boolean, val everySeconds: Int, val lastMessageId: String? = null)
}

suspend fun ApiClient.reminder(s: AccountSession, scope: Map<String, String>, room: String): ReminderSettings {
    val settings = json.decodeFromString<ReminderSettings>(controller(s, listOf("assistant", "context"), scope))
    require(settings.roomId == room) { "助手会话已更新，请刷新" }
    return settings
}

suspend fun ApiClient.saveReminder(s: AccountSession, scope: Map<String, String>, view: ReminderSettings, enabled: Boolean, seconds: Int) {
    require(seconds in 30..31536000)
    controller(s, listOf("assistant", "context"), scope, "PUT", buildJsonObject {
        put("owner", view.owner); put("revision", view.revision)
        put("enabled", enabled); put("everySeconds", seconds)
    })
}
