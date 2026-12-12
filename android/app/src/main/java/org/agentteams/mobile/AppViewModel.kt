package org.agentteams.mobile

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.serialization.json.*
import org.agentteams.mobile.core.*

data class AttachmentDraft(val name: String, val file: FilePayload)
data class QueuedMessage(
    val text: String, val target: String?, val transaction: String, val execution: ChatExecution,
    val attachment: AttachmentDraft?, val extra: JsonObject, val failed: Boolean = false,
)

data class RoomDestination(val id: String, val name: String, val target: String? = null, val eventId: String? = null)
data class AppState(
    val session: AccountSession? = null, val loadingSession: Boolean = true, val profile: Profile? = null,
    val matrix: MatrixState = MatrixState(), val managers: List<Assistant> = emptyList(), val workers: List<Assistant> = emptyList(),
    val tasks: List<BoardTask> = emptyList(), val attention: List<WorkItem> = emptyList(), val submitted: Set<String> = emptySet(),
    val loading: Boolean = false, val busy: Boolean = false, val sending: Boolean = false,
    val error: String? = null, val syncError: String? = null, val resourceErrors: List<String> = emptyList(),
    val selectedRoom: RoomDestination? = null, val selectedTask: String? = null,
    val teams: List<Team> = emptyList(), val archivedRooms: List<ArchivedRoom> = emptyList(),
    val attachments: Map<String, AttachmentDraft> = emptyMap(),
    val queues: Map<String, List<QueuedMessage>> = emptyMap(),
    val roomBeforeTask: RoomDestination? = null,
    val selectedTab: Int = 0, val taskHistory: List<String> = emptyList(),
) {
    fun execution(room: String, target: String): ChatExecution? {
        val user = session?.userId ?: return null
        val agents = assistants.map { it.matrixUserID }.toSet()
        val chat = matrix.rooms[room] ?: return null
        return chat.execution(user, agents) ?: chat.groupExecution(user, agents, target)
    }
    val assistants: List<Assistant> get() = managers + workers
    val rooms: List<ChatRoom> get() = matrix.rooms.values.sortedByDescending { it.messages.lastOrNull()?.timestamp ?: 0 }
    val approvals: List<Approval> get() = pendingApprovals(matrix, assistants, session?.userId.orEmpty(), submitted)
    val assistantRooms: List<RoomDestination> get() {
        val platform = managers.mapNotNull { manager ->
            val id = matrix.directRooms[manager.matrixUserID]?.firstOrNull { it in matrix.rooms }
                ?: manager.roomID.takeIf { it in matrix.rooms } ?: return@mapNotNull null
            RoomDestination(id,
                if (managers.size == 1) "AgentTeams助手" else "AgentTeams助手 · ${manager.name}", manager.matrixUserID)
        }
        val leaders = teams.mapNotNull { team ->
            if (!team.isAdmin(profile, session?.userId) || team.leaderDMRoomID !in matrix.rooms) null
            else RoomDestination(team.leaderDMRoomID, "${team.title}助手", assistants.firstOrNull { it.name == team.leaderName }?.matrixUserID)
        }
        return (platform + leaders).distinctBy { it.id }
    }
    val questions: List<QuestionRequest> get() = rooms.flatMap { room ->
        room.messages.asReversed().filter { it.sender != session?.userId && assistants.any { assistant -> assistant.matrixUserID == it.sender } }
            .flatMap { QuestionRequest.parse(it, room.id) }.distinctBy { it.id }
            .filter { !it.expired() && it.id !in submitted && !it.resolved(room.messages) }
    }
}

class AppViewModel(private val vault: SessionVault, private val api: ApiClient = ApiClient()) : ViewModel() {
    internal fun images(session: AccountSession) = AccountImages(session, api)
    private val mutable = MutableStateFlow(AppState())
    val state: StateFlow<AppState> = mutable.asStateFlow()
    private val refreshLock = Mutex()

    init {
        viewModelScope.launch {
            try {
                val saved = vault.load()
                mutable.update { it.copy(session = saved, loadingSession = false) }
            }
            catch (error: Exception) {
                if (error is CancellationException) throw error
                mutable.update { it.copy(loadingSession = false, error = "无法恢复登录，请重新登录：${error.localizedMessage}") }
            }
        }
    }

    private fun current(s: AccountSession) = mutable.value.session?.id == s.id
    private fun updateFor(s: AccountSession, update: (AppState) -> AppState) { if (current(s)) mutable.update(update) }
    fun dismissError() { mutable.update { it.copy(error = null) } }
    fun openRoom(id: String, name: String? = null, eventId: String? = null) {
        mutable.update { it.copy(selectedRoom = RoomDestination(id, name ?: it.matrix.rooms[id]?.name ?: "协作房间", eventId = eventId)) }
    }
    fun openConversation(room: RoomDestination) { mutable.update { it.copy(selectedRoom = room) } }
    fun selectTab(index: Int) { mutable.update { it.copy(selectedTab = index) } }
    fun openTask(id: String) {
        mutable.update { it.copy(selectedTask = id, taskHistory = it.taskHistory + listOfNotNull(it.selectedTask)) }
    }
    fun openRoomTask(id: String) {
        mutable.update { it.copy(selectedTask = id, selectedRoom = null, roomBeforeTask = it.selectedRoom, taskHistory = emptyList()) }
    }
    fun back() {
        mutable.update {
            when {
                it.selectedRoom != null -> it.copy(selectedRoom = null)
                it.taskHistory.isNotEmpty() -> it.copy(selectedTask = it.taskHistory.last(), taskHistory = it.taskHistory.dropLast(1))
                else -> it.copy(selectedTask = null, selectedRoom = it.roomBeforeTask, roomBeforeTask = null)
            }
        }
    }

    fun login(matrix: String, controller: String, username: String, password: String, completed: () -> Unit) {
        if (mutable.value.busy) return
        mutable.update { it.copy(busy = true, error = null) }
        viewModelScope.launch {
            try {
                val session = api.login(matrix, controller, username, password)
                try { vault.save(session) }
                catch (error: Exception) {
                    withContext(NonCancellable) { withTimeoutOrNull(3000) { runCatching { api.logout(session) } } }
                    throw error
                }
                mutable.value = AppState(session = session, loadingSession = false)
                completed()
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                mutable.update { it.copy(error = error.localizedMessage ?: "登录失败") }
            } finally { mutable.update { it.copy(busy = false) } }
        }
    }

    fun logout() {
        val s = mutable.value.session ?: return
        if (mutable.value.busy) return
        mutable.update { it.copy(busy = true) }
        viewModelScope.launch {
            try {
                vault.clear()
                mutable.value = AppState(loadingSession = false)
                try {
                    try { s.dashboard?.let { api.dashboardLogout(s, it) } } finally { api.logout(s) }
                }
                catch (error: Exception) {
                    if (error is CancellationException) throw error
                    if (mutable.value.session == null && !mutable.value.busy) mutable.update { it.copy(error = "本地登录已清除，服务器注销未完成：${error.localizedMessage}") }
                }
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                mutable.update { it.copy(busy = false, error = error.localizedMessage) }
            }
        }
    }

    suspend fun runForeground() {
        state.map { it.session }.distinctUntilChanged().collectLatest { s ->
            if (s != null) coroutineScope {
                launch {
                    while (isActive && current(s)) {
                        try {
                            val response = api.sync(s, mutable.value.matrix.nextBatch)
                            updateFor(s) { it.copy(matrix = it.matrix.apply(response), syncError = null) }
                        } catch (error: Exception) {
                            if (error is CancellationException) throw error
                            updateFor(s) { it.copy(syncError = error.localizedMessage) }
                            if ((error as? ApiException)?.status == 401) break
                            delay(3000)
                        }
                    }
                }
                launch {
                    state.collect { snapshot ->
                        if (snapshot.sending || snapshot.syncError != null || snapshot.session?.id != s.id) return@collect
                        for ((room, queue) in snapshot.queues) {
                            val first = queue.firstOrNull() ?: continue
                            if (!first.failed && snapshot.matrix.rooms[room]?.finished(first.execution) == true) {
                                dispatchQueued(room, first)
                                break
                            }
                        }
                    }
                }
                launch { while (isActive && current(s)) { refreshNow(); delay(15_000) } }
            }
        }
    }

    fun refresh() { viewModelScope.launch { refreshNow() } }
    private suspend fun refreshNow() {
        val s = mutable.value.session ?: return
        if (!refreshLock.tryLock()) return
        updateFor(s) { it.copy(loading = true) }
        val errors = mutableListOf<String>()
        suspend fun <T> load(label: String, block: suspend () -> T): T? = try { block() }
            catch (error: Exception) { if (error is CancellationException) throw error; errors += "$label：${error.localizedMessage}"; null }
        try {
            load("账号") { api.me(s) }?.let { value -> updateFor(s) { it.copy(profile = value) } }
            load("Manager") { api.managers(s) }?.let { value -> updateFor(s) { it.copy(managers = value) } }
            load("助手") { api.workers(s) }?.let { value -> updateFor(s) { it.copy(workers = value) } }
            load("我的团队") { api.teams(s) }?.let { value -> updateFor(s) { it.copy(teams = value) } }
            load("任务看板") { api.projects(s) }?.let { projects ->
                val tasks = mutableListOf<BoardTask>()
                val attention = mutableListOf<WorkItem>()
                projects.forEach { project ->
                    load("任务 ${project.title}") { api.workflow(s, project) }?.let { tasks += it.boardTasks }
                    load("待办 ${project.title}") { api.attention(s, project) }?.let { items -> attention += items.filter { !it.resolved }.map { WorkItem(project, it) } }
                    if (!current(s)) return
                }
                val merged = tasks.associateBy { it.id }.toMutableMap()
                load("任务索引") {
                    try { api.tasks(s) } catch (error: ApiException) {
                        if (error.status == 404) TaskList() else throw error
                    }
                }?.let { catalog ->
                    if (!catalog.complete) errors += "部分任务暂未同步"
                    catalog.tasks.forEach { record ->
                        val project = projects.firstOrNull { it.project_id == record.project_id && it.team_id == record.team_id }
                        val key = "${record.team_id}/${record.project_id}/${record.task_id}"
                        merged[key] = record.boardTask(project, merged[key])
                    }
                }
                updateFor(s) { it.copy(tasks = merged.values.sortedBy { task -> task.id }, attention = attention) }
            }
            updateFor(s) { it.copy(resourceErrors = errors) }
        } finally { updateFor(s) { it.copy(loading = false) }; refreshLock.unlock() }
    }

    private fun operation(block: suspend (AccountSession) -> Unit) {
        val s = mutable.value.session ?: return
        if (mutable.value.busy) return
        mutable.update { it.copy(busy = true) }
        viewModelScope.launch {
            try { block(s) }
            catch (error: Exception) { if (error is CancellationException) throw error; updateFor(s) { it.copy(error = error.localizedMessage) } }
            finally { updateFor(s) { it.copy(busy = false) } }
        }
    }

    private fun activeSession(): AccountSession = mutable.value.session ?: throw ApiException(401, "")
    private suspend fun humanName(s: AccountSession): String = mutable.value.profile?.name ?: api.me(s).name

    suspend fun reminder(scope: Map<String, String>, room: String) = api.reminder(activeSession(), scope, room)
    suspend fun saveReminder(scope: Map<String, String>, view: ReminderSettings, enabled: Boolean, seconds: Int) =
        api.saveReminder(activeSession(), scope, view, enabled, seconds)

    suspend fun taskMeta(task: BoardTask) = api.taskMeta(activeSession(), task)
    suspend fun taskTraces(task: BoardTask) = api.taskTraces(activeSession(), task)
    suspend fun taskFiles(task: BoardTask) = api.taskFiles(activeSession(), task)
    suspend fun taskFile(task: BoardTask, file: TaskFile) = api.taskFile(activeSession(), task, file)
    suspend fun cancelTask(task: BoardTask, reason: String) {
        val s = activeSession()
        api.cancelTask(s, task, reason)
        if (current(s)) refreshNow()
    }
    suspend fun archiveStatus(room: String) = api.archiveStatus(activeSession(), room)
    suspend fun loadArchived() {
        val s = activeSession()
        val rooms = api.archivedRooms(s)
        updateFor(s) { it.copy(archivedRooms = rooms) }
    }
    suspend fun setArchived(rooms: List<String>, archived: Boolean) {
        val s = activeSession()
        try { rooms.forEach { api.setArchived(s, it, archived) } }
        catch (failure: Exception) {
            if (failure is CancellationException) throw failure
            if (current(s)) {
                try { loadArchived() } catch (refresh: Exception) { if (refresh is CancellationException) throw refresh }
            }
            throw failure
        }
        if (current(s)) loadArchived()
    }
    fun loginStorage(password: String) = operation { s ->
        val view = api.dashboardLogin(s, password)
        val updated = s.copy(dashboard = view)
        try {
            check(current(s))
            vault.save(updated)
            updateFor(s) { it.copy(session = updated) }
        } catch (error: Exception) {
            withContext(NonCancellable) { runCatching { api.dashboardLogout(s, view) } }
            throw error
        }
    }

    private fun storage(s: AccountSession) = requireNotNull(s.dashboard) { "请在我的文件中连接团队文件区" }

    suspend fun workspaceFiles(directory: List<String>, team: String? = null): List<WorkspaceFile> {
        val s = activeSession()
        if (team != null) return api.teamFiles(s, storage(s), team, directory)
        return api.workspaceFiles(s, humanName(s), directory)
    }
    suspend fun workspaceFile(path: List<String>, team: String? = null): FilePayload {
        val s = activeSession()
        if (team != null) return api.teamFile(s, storage(s), team, path)
        return api.workspaceFile(s, humanName(s), path)
    }
    suspend fun saveAttachment(message: ChatMessage, team: String? = null) {
        val s = activeSession()
        if (team == null) api.saveAttachment(s, humanName(s), message)
        else {
            val file = api.attachment(s, requireNotNull(message.attachment))
            val name = message.content.text("filename") ?: message.body
            api.saveTeamFile(s, storage(s), team, AttachmentDraftFile(name, file))
        }
    }
    suspend fun attachment(url: String) = api.attachment(activeSession(), url)
    fun attach(room: String, file: AttachmentDraft?) {
        mutable.update { it.copy(attachments = if (file == null) it.attachments - room else it.attachments + (room to file)) }
    }

    fun enqueue(room: String, item: QueuedMessage) {
        mutable.update { it.copy(queues = it.queues + (room to (it.queues[room].orEmpty() + item))) }
    }

    fun removeQueued(room: String, item: QueuedMessage) {
        mutable.update { it.copy(queues = it.queues + (room to (it.queues[room].orEmpty() - item))) }
    }

    suspend fun dispatchQueued(room: String, item: QueuedMessage) {
        val s = activeSession()
        if (mutable.value.sending || item !in mutable.value.queues[room].orEmpty()) return
        val sent = send(room, item.text, item.target, item.transaction, item.extra, item.attachment)
        updateFor(s) { state ->
            val remaining = state.queues[room].orEmpty().mapNotNull {
                when {
                    it != item -> it
                    sent -> null
                    else -> item.copy(failed = true)
                }
            }
            state.copy(queues = state.queues + (room to remaining))
        }
    }

    fun join(id: String) = operation { s ->
        api.join(s, id)
        updateFor(s) { state ->
            val name = state.matrix.invites[id] ?: id
            state.copy(matrix = state.matrix.copy(invites = state.matrix.invites - id,
                rooms = state.matrix.rooms + (id to (state.matrix.rooms[id] ?: ChatRoom(id, name)))), selectedRoom = RoomDestination(id, name))
        }
    }
    fun rejectInvite(id: String) = operation { s ->
        api.rejectInvite(s, id)
        updateFor(s) { it.copy(matrix = it.matrix.copy(invites = it.matrix.invites - id)) }
    }

    suspend fun loadRoom(id: String) {
        val s = mutable.value.session ?: return
        val events = api.roomState(s, id)
        updateFor(s) { it.copy(matrix = it.matrix.copy(rooms = it.matrix.rooms + (id to (it.matrix.rooms[id] ?: ChatRoom(id)).ingest(events)))) }
    }
    suspend fun older(id: String) {
        val s = mutable.value.session ?: return
        val from = mutable.value.matrix.rooms[id]?.previousBatch ?: return
        val page = api.messages(s, id, from)
        updateFor(s) { state -> state.copy(matrix = state.matrix.updateRoom(id) {
            it.withHistory(from, page)
        }) }
    }
    suspend fun send(room: String, text: String, target: String?, transactionId: String, extra: JsonObject = buildJsonObject {},
                     attachment: AttachmentDraft? = null): Boolean {
        val s = mutable.value.session ?: return false
        if (mutable.value.sending || mutable.value.matrix.rooms[room]?.encrypted != false) return false
        mutable.update { it.copy(sending = true) }
        try {
            val body = target?.let { "@${it.removePrefix("@").substringBefore(':')} $text" } ?: text
            if (attachment == null) api.send(s, room, body, transactionId, target, extra)
            else api.sendFile(s, room, attachment.name, attachment.file, transactionId, target, body, extra)
            return current(s)
        } catch (error: Exception) {
            if (error is CancellationException) throw error
            updateFor(s) { it.copy(error = error.localizedMessage) }; return false
        } finally { updateFor(s) { it.copy(sending = false) } }
    }
    suspend fun answer(question: QuestionRequest, selected: Map<String, Set<String>>, custom: Map<String, String>, transactionId: String): Boolean {
        val s = mutable.value.session ?: return false
        if (mutable.value.questions.none { it.id == question.id } || question.id in mutable.value.submitted) return false
        val response = question.response(selected, custom, s.userId) ?: return false
        val sent = send(question.roomId, response.first, question.sender, transactionId, response.second)
        if (sent) updateFor(s) { it.copy(submitted = it.submitted + question.id) }
        return sent
    }
    suspend fun answer(approval: Approval, approve: Boolean, transactionId: String): Boolean {
        val s = mutable.value.session ?: return false
        if (approval.expired()) { updateFor(s) { it.copy(error = "这个审批请求已超时，请刷新房间。") }; return false }
        val sent = send(approval.roomId, approval.command(approve), approval.sender, transactionId, approval.answerContent(approve, s.userId))
        if (sent) updateFor(s) { it.copy(submitted = it.submitted + approval.id) }
        return sent
    }
    fun redact(room: String, event: String) = operation { s ->
        require(mutable.value.matrix.rooms[room]?.events?.get(event)?.sender == s.userId)
        api.redact(s, room, event, java.util.UUID.randomUUID().toString())
    }

    suspend fun markRead(id: String) {
        val s = mutable.value.session ?: return
        val event = mutable.value.matrix.rooms[id]?.messages?.maxByOrNull { mutable.value.matrix.rooms[id]?.events?.get(it.revisionId)?.origin_server_ts ?: it.timestamp }?.revisionId ?: return
        try {
            api.markRead(s, id, event)
            updateFor(s) { it.copy(matrix = it.matrix.updateRoom(id) { room -> if (room.events.keys.lastOrNull() == event || room.messages.lastOrNull()?.revisionId == event) room.copy(unread = 0, highlights = 0, fullyRead = event) else room }) }
        } catch (error: Exception) { if (error is CancellationException) throw error }
    }
}
