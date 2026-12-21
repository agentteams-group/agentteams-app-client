package org.agentteams.mobile.core

import java.time.Instant
import java.util.Locale

private fun BoardTask.descendants(children: (BoardTask) -> List<BoardTask>): List<BoardTask> {
    val result = mutableListOf<BoardTask>()
    val visited = mutableSetOf(taskId)
    fun visit(parent: BoardTask) {
        for (child in children(parent)) {
            if (!visited.add(child.taskId)) continue
            result += child
            visit(child)
        }
    }
    visit(this)
    return result
}

fun BoardTask.subtasks(tasks: List<BoardTask>): List<BoardTask> {
    val children = tasks.filter { it.teamId == teamId && it.projectId == projectId }.groupBy { it.parentTaskId }
    return descendants { children[it.taskId].orEmpty() }
}

// Replaced executions remain readable via /meta but no longer count as steps in /tasks.
fun BoardTask.previousAttempt(): BoardTask? {
    val old = revisionOf?.takeIf { it.isNotBlank() && '/' !in it && it != "." && it != ".." && it != taskId } ?: return null
    if (kind != "execution" || mainTaskId.isNullOrBlank() || mainTaskId == old) return null
    return BoardTask("$teamId/$projectId/$old", old, projectId, teamId, old, projectTitle, "", "", null, null,
        kind = "execution", mainTaskId = mainTaskId)
}

fun List<BoardTask>.previousAttemptById(id: String?) =
    firstNotNullOfOrNull { it.previousAttempt()?.takeIf { attempt -> attempt.id == id } }

fun BoardTask.withAttemptDetails(meta: TaskMetadata): BoardTask? {
    if (meta.task_id != taskId || meta.main_task_id != mainTaskId || meta.team_id != teamId || meta.project_id != projectId) return null
    val status = meta.status?.takeIf { it == "revision" || it == "blocked" } ?: return null
    return copy(status = status, title = meta.title ?: taskId, assignee = meta.assigned_to.orEmpty())
}

fun BoardTask.currentStep(steps: List<BoardTask>): BoardTask? {
    if (stage in setOf(TaskStage.COMPLETED, TaskStage.CANCELLED, TaskStage.FAILED)) return null
    for (status in listOf(TaskStage.ACTIVE, TaskStage.REVIEW, TaskStage.REVISION, TaskStage.BLOCKED, TaskStage.FAILED, TaskStage.ASSIGNED)) {
        steps.firstOrNull { it.stage == status }?.let { return it }
    }
    val finished = steps.filter { it.stage == TaskStage.COMPLETED }.mapTo(mutableSetOf()) { it.taskId }
    return steps.firstOrNull { it.stage == TaskStage.PENDING && finished.containsAll(it.dependencies) }
}

// Controller task_room_file_cleanup.go removes direct room bindings and their main_task_id dependents.
fun List<BoardTask>.deletionTasks(room: String): List<BoardTask> {
    val bound = filter { it.executionRoomId == room }.mapTo(mutableSetOf()) { it.teamId to it.taskId }
    return filter { it.executionRoomId == room || (it.teamId to it.mainTaskId) in bound }
}

val BoardTask.allowsRoomDeletion get() = status in setOf("completed", "revision", "blocked", "cancelled")

fun Team.roomTask(tasks: List<BoardTask>, room: String) = tasks.singleOrNull {
    it.executionRoomId == room && matches(it.teamId) && it.kind != "execution" && it.parentTaskId == null
}

fun boardRows(tasks: List<BoardTask>, archived: Set<String>, search: String): Map<BoardTask, List<BoardTask>> {
    fun BoardTask.key(id: String?) = Triple(teamId, projectId, id)
    val children = tasks.groupBy { it.key(it.parentTaskId) }
    val visible = tasks.filter { task ->
        task.executionRoomId !in archived && children[task.key(task.taskId)]?.all { it.executionRoomId in archived } != true
    }
    val ids = visible.mapTo(mutableSetOf()) { it.key(it.taskId) }
    val query = search.trim()
    return visible.filter { it.key(it.parentTaskId) !in ids }.associateWith { root ->
        root.descendants { parent ->
            children[parent.key(parent.taskId)].orEmpty().filter { it.key(it.taskId) in ids }
        }
    }.filter { (root, nodes) ->
        query.isEmpty() || (nodes + root).any { t ->
            listOf(t.title, t.taskId, t.runId, t.assignee, t.projectId, t.teamId, t.projectTitle).any { it.contains(query, true) }
        }
    }
}

// One in-memory baseline per account. Partial refreshes must not create or acknowledge updates.
class RoomProgress(
    private val baseline: Map<String, Map<String, Map<String, String>>>? = null,
    val pending: Map<String, Set<String>> = emptyMap(),
) {
    fun read(room: String) = RoomProgress(baseline, pending - room)

    fun refresh(tasks: List<BoardTask>, archived: Set<String>): RoomProgress {
        val next = mutableMapOf<String, MutableMap<String, Map<String, String>>>()
        for ((task, children) in boardRows(tasks, archived, "")) {
            val statuses = (children + task).associate { it.id to it.status }
            for (room in task.workflowRooms + listOfNotNull(task.sourceRoomId)) {
                next.getOrPut(room) { mutableMapOf() }[task.id] = statuses
            }
        }
        val changed = next.mapValues { (room, rows) ->
            rows.keys.filterTo(mutableSetOf()) { id ->
                id in pending[room].orEmpty() || (baseline != null && baseline[room]?.get(id) != rows[id])
            }
        }.filterValues { it.isNotEmpty() }
        return RoomProgress(next, changed)
    }
}

private fun instant(value: String?) = value?.let { runCatching { Instant.parse(it) }.getOrNull() }

private fun elapsedBetween(start: Instant?, end: Instant?): String? {
    if (start == null || end == null || end < start) return null
    val seconds = java.time.Duration.between(start, end).seconds
    return String.format(Locale.ROOT, "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
}

fun BoardTask.boardElapsed(detail: TaskMetadata?, now: Instant): String? {
    val start = instant(created) ?: instant(detail?.created_at) ?: return null
    val end = when (stage) {
        TaskStage.ACTIVE, TaskStage.ASSIGNED, TaskStage.REVISION -> now
        TaskStage.COMPLETED -> instant(finished) ?: instant(detail?.completed_at)
        TaskStage.CANCELLED -> instant(finished) ?: instant(detail?.cancelled_at) ?: instant(detail?.completed_at)
        TaskStage.REVIEW -> instant(detail?.submitted_at)
        TaskStage.BLOCKED, TaskStage.FAILED -> null
        else -> return null
    } ?: detail?.history?.asReversed()?.firstNotNullOfOrNull {
        if (it.from != it.to && TaskStage.from(it.to.orEmpty()) == stage) instant(it.ts) else null
    } ?: return null
    if (end < start) return null
    val seconds = java.time.Duration.between(start, end).seconds
    return if (seconds >= 3600) elapsedBetween(start, end)
    else String.format(Locale.ROOT, "%d分%02d秒", seconds / 60, seconds % 60)
}

val TaskMetadata.elapsed: String? get() =
    elapsedBetween(instant(created_at), instant(if (status == "cancelled") cancelled_at ?: completed_at else completed_at))

private val TaskMetadata.started: Instant? get() = instant(history.lastOrNull { it.action == "ack_task" }?.ts)

val TaskMetadata.executionTime: String? get() = elapsedBetween(started, instant(submitted_at))

fun TaskMetadata.activeElapsed(now: Instant): String? {
    if (completed_at != null || TaskStage.from(status.orEmpty()) != TaskStage.ACTIVE) return null
    return elapsedBetween(started ?: instant(created_at), now)
}

data class TaskEvent(val task: BoardTask, val time: Instant, val order: Int, val label: String,
    val stage: TaskStage, val actor: String? = null, val note: String? = null) {
    val actorLabel get() = actor?.let { if (it.startsWith("@")) it.removePrefix("@").substringBefore(':') else it }
}

private fun TaskMetadata.Transition.label(): String = when {
    action == "create_task" || action == "task_created" -> "任务创建"
    action == "report_progress" -> "汇报进度"
    action == "request_attention" -> "请求协助"
    action?.startsWith("amend:") == true && from == to -> "补充任务"
    to == "prepared" -> "准备执行"
    to == "submitted" -> "提交结果"
    to == "revision" -> "要求返工"
    to == "completed" && action == "review_task" -> "验收通过"
    TaskStage.from(to.orEmpty()) == TaskStage.ACTIVE -> if (from == to) "更新执行状态" else "开始执行"
    else -> TaskStage.from(to.orEmpty()).takeUnless { it == TaskStage.UNKNOWN }?.label ?: "任务更新"
}

fun taskEvents(task: BoardTask, meta: TaskMetadata?, nodes: Map<BoardTask, TaskMetadata>): List<TaskEvent> {
    val events = mutableListOf<TaskEvent>()
    fun collect(source: BoardTask, detail: TaskMetadata?) {
        var creationRecorded = false
        var completionRecorded = false
        detail?.history.orEmpty().forEachIndexed { index, entry ->
            val time = instant(entry.ts) ?: return@forEachIndexed
            if (entry.action == "create_task" || entry.action == "task_created") creationRecorded = true
            if (entry.to == "completed") completionRecorded = true
            val note = entry.note ?: entry.action?.takeIf { it.startsWith("amend:") }?.removePrefix("amend:")?.trim()
                ?: detail?.cancellationReason?.takeIf { entry.action == "cancel_task" && instant(detail.cancelled_at) == time }
                ?: detail?.reviewNote?.takeIf {
                    entry.action == "review_task" && entry.to == detail.status && instant(detail.reviewed_at) == time &&
                        entry.actor == detail.task_review?.text("actor")
                }
            events += TaskEvent(source, time, entry.seq ?: index + 1, entry.label(), TaskStage.from(entry.to.orEmpty()), entry.actor, note)
        }
        val created = instant(detail?.created_at) ?: instant(source.created)
        if (created != null && !creationRecorded) events += TaskEvent(source, created, 0, "任务创建", TaskStage.PENDING)
        val completed = instant(detail?.completed_at)
        if (completed != null && !completionRecorded) events += TaskEvent(source, completed, Int.MAX_VALUE, "已完成", TaskStage.COMPLETED)
    }
    collect(task, meta)
    nodes.forEach { (node, data) -> collect(node, data) }
    return events.sortedWith(compareByDescending<TaskEvent> { it.time }.thenBy { it.task != task }
        .thenBy { it.task.id }.thenByDescending { it.order })
}
