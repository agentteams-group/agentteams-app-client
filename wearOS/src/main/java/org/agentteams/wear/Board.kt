package org.agentteams.wear

import kotlinx.coroutines.*
import kotlinx.serialization.json.*
import org.agentteams.mobile.core.*

internal fun watchDisplayName(userId: String, profile: String? = null): String =
    profile?.trim()?.takeIf { it.isNotEmpty() && it != userId && !(it.startsWith("@") && ':' in it) }
        ?: userId.removePrefix("@").substringBefore(':')

data class Route(val room: String, val name: String, val agent: String)

data class Item(
    val label: String, val route: Route, val event: String, val title: String, val reason: String? = null,
    val approval: Approval? = null, val question: QuestionRequest? = null, val run: ChatExecution? = null,
    val revision: String = event, val task: TaskList.Record? = null, val mayManage: Boolean = false
) {
    val key get() = listOf(label, route.room, event, question?.id.orEmpty()).joinToString("/")
    val pending get() = approval != null || question != null
    val alert get() = pending || label in listOf("提醒", "@我", "受阻", "已暂停", "已完成")
}

fun Approval.allowed(): Boolean {
    if (expired() || parameters.length > 240) return false
    if (taskId != null) return severity == null || severity.equals("low", true)
    return severity.equals("low", true) && riskDetails.isNullOrEmpty() && parameters.isNotBlank() &&
        tool.lowercase() in setOf("read", "read_file", "list_files")
}

data class Board(val routes: List<Route> = emptyList(), val items: List<Item> = emptyList(),
                 val health: List<ModelHealthNotice> = emptyList()) {
    val pending get() = items.filter { it.pending }
    val active get() = items.filter { it.run != null }
    val recent get() = items.filter { !it.pending && it.run == null }
}

fun assemble(state: MatrixState, user: String, profile: Profile, managers: List<Assistant>,
             workers: List<Assistant>, teams: List<Team>, archived: Set<String>, tasks: List<TaskList.Record>): Board {
    val agents = (managers + workers).associateBy { it.matrixUserID } - "" - user
    val routes = mutableListOf<Route>()
    val items = mutableListOf<Item>()
    val reserved = managers.flatMap { listOf(it.roomID, it.leaderDMRoomID) } + teams.map { it.leaderDMRoomID }
    fun add(room: String, name: String, agent: String) {
        val chat = state.rooms[room] ?: return
        if (room in archived || chat.encrypted || user !in chat.members || !chat.canSend(user) ||
            agent !in agents || agent !in chat.members || routes.any { it.room == room }) return
        routes += Route(room, name, agent)
    }
    if (profile.isPlatformAdmin) for (m in managers) {
        if (teams.any { it.leaderName == m.name }) continue
        for (id in listOf(m.roomID, m.leaderDMRoomID)) if (teams.none { it.leaderDMRoomID == id }) {
            add(id, "Teami", m.matrixUserID)
        }
    }
    for (team in teams) if (team.isAdmin(profile, user)) {
        val leader = agents.values.firstOrNull { it.name == team.leaderName && (it.team == null || it.team == team.name) }
        if (leader != null) add(team.leaderDMRoomID, team.teamName ?: team.name, leader.matrixUserID)
    }
    val approvals = pendingApprovals(state, agents.values.toList(), user, emptySet()).associateBy { it.eventId }
    for (room in state.rooms.values.sortedByDescending { it.messages.lastOrNull()?.timestamp }) {
        val direct = routes.find { it.room == room.id }
        if (room.id in archived || room.encrypted || user !in room.members || !room.canSend(user) ||
            (room.id in reserved && direct == null)) continue
        fun route(sender: String): Route {
            val name = if (managers.firstOrNull()?.matrixUserID == sender) "Teami" else agents[sender]?.name
            return Route(room.id, direct?.name ?: name ?: room.members[sender] ?: sender, sender)
        }
        val reminders = room.reminders(user).map { it.id }.toSet()
        val mention = room.unreadMentions(user).lastOrNull()?.id
        for (m in room.messages.asReversed()) {
            if (m.sender == user || m.sender !in room.members) continue
            val target = route(m.sender)
            val a = approvals[m.id]
            if (a != null) {
                val recipients = (m.content["m.mentions"] as? JsonObject)?.get("user_ids") as? JsonArray
                if (if (recipients.isNullOrEmpty()) a.taskId == null else JsonPrimitive(user) in recipients) {
                    items += Item("审批", target, m.id, if (a.taskId != null) m.body else a.tool,
                        m.body.takeIf { a.taskId == null && it.isNotBlank() && it != a.tool },
                        approval = a, revision = m.revisionId)
                }
                continue
            }
            if ("org.agentteams.approval" in m.content) continue
            if (m.sender in agents) {
                val questions = QuestionRequest.parse(m, room.id)
                for (q in questions) {
                    if (!q.allows(user) || q.expired() || q.resolved(room.messages) || q.sentBy(user, room.messages) ||
                        (q.expiresAt == null && m.timestamp + 1800000 <= System.currentTimeMillis())) continue
                    items += Item("提问", target, m.id, q.questions.first().text, question = q, revision = m.revisionId)
                }
                if (questions.isNotEmpty()) continue
            }
            val label = when {
                m.id in reminders && m.sender in agents -> "提醒"
                m.id == mention -> "@我"
                direct?.agent == m.sender && m == room.messages.last() && m.body.isNotBlank() && m.executionNotice == null -> "消息"
                else -> continue
            }
            items += Item(label, target, m.id, m.body, revision = m.revisionId)
        }
        val groups = room.members.keys.intersect(agents.keys).mapNotNull { room.groupExecution(user, agents.keys, it) }
        val runs = groups.ifEmpty { listOfNotNull(room.execution(user, agents.keys)) }
        for (run in runs) {
            if (run.status != "running" || (run.group && !room.canSend(user, GROUP_CONTROL_EVENT))) continue
            val stop = room.latestStop(user, run)
            if (stop != null && stop.rejection == null) continue
            val title = room.messages.lastOrNull { run.appliesTo(it) && it.body.isNotBlank() }?.body ?: room.name
            items += Item("执行中", route(run.agentId), run.agentId + "/" + run.runId, title, run = run)
        }
    }
    for (task in tasks.take(40)) {
        if (task.task_kind == "execution") continue
        val paused = task.task_kind == "main" && task.persist?.paused == true &&
            task.status in setOf("planned", "assigned", "in_progress", "submitted")
        val label = when (if (paused) "paused" else task.status) {
            "paused" -> "已暂停"
            "failed", "error", "blocked" -> "受阻"
            "completed", "success", "done" -> "已完成"
            "running", "active", "in_progress" -> "进行中"
            "assigned", "planned" -> "待执行"
            "submitted" -> "待验收"
            else -> continue
        }
        items += Item(label, Route(task.team_id, task.assigned_to, ""), task.project_id + "/" + task.task_id, task.title,
            task = task.takeIf { it.task_kind == "main" && (label in setOf("进行中", "待执行", "待验收") || it.persist != null) },
            mayManage = profile.isPlatformAdmin || (profile.permissionLevel == 2 && task.team_id.isNotBlank() &&
                teams.singleOrNull { it.matches(task.team_id) }?.isAdmin(profile, user) == true))
    }
    return Board(routes, items.distinctBy { it.key }, managers.healthNotices(user))
}

suspend fun ApiClient.board(s: AccountSession): Board = coroutineScope {
    val profile = me(s)
    val managers = async { if (profile.isPlatformAdmin) managers(s) else emptyList() }
    val workers = async { workers(s) }
    val teams = async { teams(s) }
    val archive = async { archivedRooms(s).map { it.room_id }.toSet() }
    val tasks = async { try { tasks(s).tasks } catch (e: CancellationException) { throw e } catch (_: Exception) { emptyList() } }
    val state = MatrixState().apply(watchSnapshot(s))
    assemble(state, s.userId, profile, managers.await(), workers.await(), teams.await(), archive.await(), tasks.await())
}

sealed interface Action {
    data class Persist(val item: Item, val mode: String, val target: String = "",
                       val deadline: String? = null, val maxTokens: Long? = null): Action
    data class Message(val route: Route, val text: String, val parent: Item? = null): Action
    data class Decision(val item: Item, val allow: Boolean): Action
    data class Answer(val item: Item, val selected: Map<String, Set<String>>, val custom: Map<String, String>): Action
    data class Control(val item: Item, val text: String?): Action
}

suspend fun ApiClient.perform(s: AccountSession, fresh: Board, action: Action, txn: String) {
    fun current(item: Item) = check(item in fresh.items) { "内容或权限已变化，请返回刷新" }
    suspend fun post(route: Route, text: String, extra: JsonObject) {
        require(route.agent.isNotBlank() && text.isNotBlank())
        val name = route.agent.removePrefix("@").substringBefore(':')
        send(s, route.room, "@$name $text", txn, route.agent, extra)
    }
    when (action) {
        is Action.Persist -> {
            current(action.item)
            check(action.item.mayManage)
            val record = requireNotNull(action.item.task)
            if (action.mode == "follow_up") {
                PersistLimits.validate(record.persist, action.deadline, action.maxTokens)?.let { error(it) }
            }
            setPersist(s, record.boardTask(null, null), action.mode, record.persist?.goal ?: action.target,
                generation = record.persist?.generation, deadline = action.deadline, maxTokens = action.maxTokens)
        }
        is Action.Message -> {
            if (action.parent == null) check(action.route in fresh.routes)
            else {
                current(action.parent)
                check(action.parent in fresh.recent && action.route == action.parent.route)
            }
            post(action.route, action.text, messageRelations(action.parent?.event, null))
        }
        is Action.Decision -> {
            current(action.item)
            val a = requireNotNull(action.item.approval)
            check(a.allowed())
            if (a.taskId != null) decideTask(s, a, action.allow)
            else post(action.item.route, a.command(action.allow), a.answerContent(action.allow, s.userId))
        }
        is Action.Answer -> {
            current(action.item)
            val q = requireNotNull(action.item.question)
            val (text, body) = requireNotNull(q.response(action.selected, action.custom, s.userId)) { "请回答每个问题" }
            post(action.item.route, text, body)
        }
        is Action.Control -> {
            current(action.item)
            val run = requireNotNull(action.item.run)
            require(action.text == null || action.text.isNotBlank())
            send(s, action.item.route.room, action.text ?: "停止执行", txn,
                extra = run.control(if (action.text == null) "stop" else "steer", txn))
        }
    }
}
