package org.agentteams.mobile

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.sync.Mutex
import kotlinx.serialization.json.*
import org.agentteams.mobile.core.*

internal fun refreshError(label: String, error: Exception): String {
    val reason = when (error) {
        is java.net.SocketTimeoutException -> "连接超时，请稍后刷新"
        is java.net.UnknownHostException, is java.net.ConnectException -> "无法连接服务，请检查网络和服务地址"
        is java.net.SocketException -> "连接已中断，请检查网络后刷新"
        else -> error.localizedMessage ?: "加载失败，请稍后刷新"
    }
    return "$label：$reason"
}

data class QueuedMessage(
    val text: String, val target: String?, val transaction: String, val execution: ChatExecution,
    val attachment: AttachmentDraft?, val extra: JsonObject, val failed: Boolean = false, val lastReleasedRun: String? = null,
    val manualOnly: Boolean = false,
) {
    fun afterInterruption(latest: ChatExecution): QueuedMessage =
        if (latest.agentId == execution.agentId && !execution.group && latest.interruptsDirectQueue() &&
            (latest.runId == execution.runId || latest.startedAt > execution.startedAt)) copy(manualOnly = true)
        else this
}

private fun ChatExecution.interruptsDirectQueue() =
    !group && (status == "stopped" || status == "failed" || status == "unavailable")

data class RoomDestination(val id: String, val name: String, val target: String? = null, val eventId: String? = null, val mention: Boolean = false)
data class AppState(
    val session: AccountSession? = null, val loadingSession: Boolean = true, val profile: Profile? = null,
    val profileAvatar: String? = null,
    val matrix: MatrixState = MatrixState(), val managers: List<Assistant> = emptyList(), val workers: List<Assistant> = emptyList(),
    val topics: Map<String,List<AssistantTopic>> = emptyMap(),
    val taskIndexComplete: Boolean = false,
    val tasks: List<BoardTask> = emptyList(), val attention: List<WorkItem> = emptyList(), val submitted: Set<String> = emptySet(),
    val loading: Boolean = false, val busy: Boolean = false, val sending: Boolean = false,
    val trustPrompt: TrustPrompt? = null,
    val error: String? = null, val syncError: String? = null, val syncReady: Boolean = false, val resourceErrors: List<String> = emptyList(),
    val voice: VoiceTarget? = null,
    val previousChat: String? = null, val priorTab: Int = 3,
    val voiceEvents: Map<String,String> = emptyMap(), val lastFile: VoiceTarget? = null,
    val selectedRoom: RoomDestination? = null, val selectedTask: String? = null,
    val teams: List<Team> = emptyList(), val archivedRooms: List<ArchivedRoom> = emptyList(),
    val upload: Pair<String, Int>? = null, val storageExpired: Boolean = false,
    val archiveLoaded: Boolean = false, val deletedRooms: Set<String> = emptySet(),
    val attachments: Map<String, AttachmentDraft> = emptyMap(),
    val queues: Map<String, List<QueuedMessage>> = emptyMap(),
    val roomProgress: RoomProgress = RoomProgress(),
    val knownPrivateRooms: Set<String> = emptySet(),
    val historyReset: Int = 0,
    val roomBeforeTask: RoomDestination? = null,
    val previousLogin: Long? = null, val selectedTab: Int = 3, val taskHistory: List<String> = emptyList(),
) {
    fun archived(room: String) = archivedRooms.any { it.room_id == room }
    private fun Assistant.privateRooms() = (listOf(roomID, leaderDMRoomID) + matrix.directRooms[matrixUserID].orEmpty())
        .filter(String::isNotBlank)

    fun topicParent(id: String): String? = topics.entries.firstOrNull { row -> row.value.any { it.roomId == id } }?.key
    fun canAccessRoom(id: String): Boolean {
        val parent = topicParent(id)
        if (parent != null) return topicParent(parent) == null && topics[parent].orEmpty().any { it.roomId == id && !it.archived } && canAccessRoom(parent)
        teams.firstOrNull { it.leaderDMRoomID == id }?.let { return it.isAdmin(profile, session?.userId) }
        if (managers.any { id in it.privateRooms() }) return profile?.isPlatformAdmin == true
        return id !in knownPrivateRooms
    }

    fun updatePrivateDirectories(managers: List<Assistant> = this.managers, teams: List<Team> = this.teams): AppState {
        val known = knownPrivateRooms + this.managers.flatMap { it.privateRooms() } + managers.flatMap { it.privateRooms() } +
            (this.teams + teams).map { it.leaderDMRoomID }.filter(String::isNotBlank)
        val updated = copy(managers = managers, teams = teams, knownPrivateRooms = known)
        return updated.copy(
            selectedRoom = selectedRoom?.takeIf { updated.canAccessRoom(it.id) },
            roomBeforeTask = roomBeforeTask?.takeIf { updated.canAccessRoom(it.id) },
            attachments = attachments.filterKeys(updated::canAccessRoom),
            queues = queues.filterKeys(updated::canAccessRoom),
        )
    }
    fun deletionBlock(id: String): String? = when {
        archivedRooms.none { it.room_id == id && it.can_delete } -> "房间状态或权限已变化，请刷新"
        !taskIndexComplete -> "任务列表尚未同步完整，请刷新后再删除"
        tasks.deletionTasks(id).any { !it.allowsRoomDeletion } -> "请先取消或完成关联任务"
        else -> null
    }

    fun writable(room: String, type: String = "m.room.message"): Boolean {
        val user = session?.userId ?: return false
        val chat = matrix.rooms[room] ?: return false
        return canAccessRoom(room) && room !in deletedRooms && !archived(room) && !chat.encrypted && chat.canSend(user, type)
    }

    fun referenceTeam(room: String): Team? {
        val owners = tasks.filter { it.executionRoomId == room }.map { it.teamId }.toSet()
        return teams.singleOrNull { it.teamRoomID == room || it.leaderDMRoomID == room || owners.any(it::matches) }
    }

    fun execution(room: String, target: String, queued: ChatExecution? = null): ChatExecution? {
        val user = session?.userId ?: return null
        val agents = agentIds
        val chat = matrix.rooms[room] ?: return null
        val direct = chat.execution(user, agents)?.takeIf { target.isEmpty() || it.agentId == target }
        if (direct?.status == "running" || direct?.status == "stopping") return direct
        val group = chat.groupExecution(user, agents, target, queued)
        return if (group != null && (direct == null || group.startedAt > direct.startedAt)) group else direct
    }
    fun controlReady(room: String, expected: ChatExecution): Boolean {
        val chat = matrix.rooms[room] ?: return false
        if (!syncReady || !chat.fullMembership || expected.status != "running" ||
            execution(room, expected.agentId) != expected) return false
        val stop = chat.latestStop(session?.userId, expected)
        return stop == null || stop.rejection != null
    }
    fun queuedExecution(room: String, item: QueuedMessage): ChatExecution? {
        if (matrix.rooms[room]?.fullMembership != true) return null
        return execution(room, item.execution.agentId, item.execution)?.takeIf {
            it.agentId == item.execution.agentId && it.group == item.execution.group
        }
    }
    val assistants: List<Assistant> by lazy { managers + workers }
    val agentIds by lazy { assistants.map { it.matrixUserID }.toSet() }
    val humanIds by lazy {
        buildSet {
            session?.userId?.let(::add)
            for (team in teams) {
                val humans = team.humanMembers + listOfNotNull(team.admin) + team.members.filter { it.role == "human" }
                humans.mapNotNullTo(this) { it.matrixUserID ?: it.matrixUserId }
            }
        }
    }
    val rooms: List<ChatRoom> get() = matrix.rooms.values.filter { canAccessRoom(it.id) }.sortedByDescending { it.lastContent?.timestamp ?: 0 }
    val invites: Map<String, String> get() = matrix.invites.filterKeys(::canAccessRoom)
    val reminders: List<Pair<String, ChatMessage>> get() = rooms.flatMap { room ->
        room.reminders(session?.userId.orEmpty()).map { room.id to it }
    }.sortedByDescending { it.second.timestamp }
    val approvals: List<Approval> get() = pendingApprovals(matrix, assistants, session?.userId.orEmpty(), submitted).filter { writable(it.roomId) }
    val assistantRooms: List<RoomDestination> get() {
        val platform = managers.mapNotNull { manager ->
            val id = manager.roomID.takeIf { it in matrix.rooms }
                ?: matrix.directRooms[manager.matrixUserID]?.firstOrNull { it in matrix.rooms && topicParent(it) == null } ?: return@mapNotNull null
            RoomDestination(id,
                if (managers.size == 1) "AgentTeams助手" else "AgentTeams助手 · ${manager.name}", manager.matrixUserID)
        }
        val leaders = teams.mapNotNull { team ->
            if (!team.isAdmin(profile, session?.userId) || team.leaderDMRoomID !in matrix.rooms) null
            else RoomDestination(team.leaderDMRoomID, "${team.title}助手", assistants.firstOrNull { it.name == team.leaderName }?.matrixUserID)
        }
        return (platform + leaders).filter { canAccessRoom(it.id) }.distinctBy { it.id }
    }
    val questions: List<QuestionRequest> get() = matrix.rooms.values.filter { writable(it.id) }.flatMap { room ->
        room.messages.asReversed().filter { it.sender != session?.userId && assistants.any { assistant -> assistant.matrixUserID == it.sender } }
            .flatMap { QuestionRequest.parse(it, room.id) }.distinctBy { it.id }
            .filter { it.allows(session?.userId.orEmpty()) && !it.expired() && it.id !in submitted &&
                !it.resolved(room.messages) && !it.sentBy(session?.userId.orEmpty(), room.messages) }
    }
}

class AppViewModel(private val vault: SessionVault, internal val api: ApiClient = ApiClient(vault.trustedRoots),
    private val messageCache: MessageCache? = null) : ViewModel() {
    internal fun images(session: AccountSession) = AccountImages(session, api) {
        session.dashboard?.let(::expireStorage)
    }
    private val mutable = MutableStateFlow(AppState())
    val state: StateFlow<AppState> = mutable.asStateFlow()
    private val refreshLock = Mutex()
    private val archiveLock = Mutex()
    private val historyRequests = mutableSetOf<Pair<String, String>>()
    private val historyWrites = mutableMapOf<String, Job>()
    private var restoredCache: String? = null
    private var cacheGeneration = 0
    private var clearingHistory = false
    private data class ReturnTo(val matrix: String, val controller: String, val user: String,
        val tab: Int, val room: RoomDestination?, val task: String?) {
        fun matches(s: AccountSession) = s.matrix == matrix && s.controller == controller && s.userId == user
    }
    private var returnTo: ReturnTo? = null

    init {
        viewModelScope.launch {
            try {
                val saved = vault.load()
                val previous = saved?.let(vault::beginVisit)
                mutable.update { it.copy(session = saved, loadingSession = false, previousLogin = previous) }
            }
            catch (error: Exception) {
                if (error is CancellationException) throw error
                mutable.update { it.copy(loadingSession = false, error = "无法恢复登录，请重新登录：${error.localizedMessage}") }
            }
        }
    }

    private fun current(s: AccountSession) = mutable.value.session?.id == s.id
    private fun updateFor(s: AccountSession, update: (AppState) -> AppState) { if (current(s)) mutable.update(update) }
    internal fun consumeVoice(target: VoiceTarget) {
        mutable.update { if (it.voice == target) it.copy(voice = null) else it }
    }

    internal suspend fun navigateByVoice(selection: VoiceTarget) {
        val before = state.value
        val session = before.session ?: return
        var target = selection
        if (selection.page == "back") {
            if (before.selectedRoom != null || before.selectedTask != null) back() else selectTab(before.priorTab)
            return
        }
        if (selection.page in setOf("open_task_chat", "open_task_source")) {
            val task = before.tasks.firstOrNull { it.id == selection.id } ?: error("任务已不可访问。")
            val source = selection.page == "open_task_source"
            val meta = if (source || task.executionRoomId == null) try {
                api.taskMeta(session, task)
            } catch (cancel: CancellationException) {
                throw cancel
            } catch (_: Exception) { null } else null
            val room = if (source) task.sourceRoomId ?: meta?.originRoomId else task.executionRoomId ?: meta?.executionRoomId
            target = if (room != null && before.rooms.any { it.id == room } && (source || !before.archived(room))) {
                VoiceTarget("room", room, event = if (source) meta?.originEvent(room) else null)
            } else VoiceTarget("task", task.id)
        }
        updateFor(session) { current ->
            var base = current.copy(selectedRoom = null, selectedTask = null, roomBeforeTask = null,
                taskHistory = emptyList(), voice = target)
            if (current.selectedRoom != null && (target.page != "room" || current.selectedRoom.id != target.id)) {
                base = base.copy(previousChat = current.selectedRoom.id)
            }
            if (target.scope.startsWith("next_") && target.event != null) {
                base = base.copy(voiceEvents = current.voiceEvents + (target.scope to target.event.orEmpty()))
            }
            if (target.page !in setOf("room","task")) base = base.copy(priorTab = current.selectedTab)
            when (target.page) {
                "room" -> {
                    val room = current.rooms.find { it.id == target.id } ?: error("会话已不可访问。")
                    val dest = current.assistantRooms.find { it.id == room.id } ?: RoomDestination(room.id, room.name)
                    base.copy(selectedRoom = dest.copy(eventId = target.event))
                }
                "task" -> {
                    check(current.tasks.any { it.id == target.id }) { "任务已不可访问。" }
                    base.copy(selectedTask = target.id)
                }
                "home" -> base.copy(selectedTab = 3)
                "team", "teams", "archived_tasks" -> base.copy(selectedTab = 1)
                "workbench", "board", "files", "artifacts" -> base.copy(selectedTab = 2)
                else -> base.copy(selectedTab = 0)
            }
        }
    }

    fun dismissError() { mutable.update { it.copy(error = null) } }
    fun openRoom(id: String, name: String? = null, eventId: String? = null, mention: Boolean = false) {
        mutable.update { state ->
            if (!state.canAccessRoom(id)) return@update state.copy(error = "当前账号无权访问此助手会话。")
            val destination = state.assistantRooms.find { it.id == id } ?: RoomDestination(id, name ?: state.matrix.rooms[id]?.name ?: "协作房间")
            state.copy(selectedRoom = destination.copy(eventId = eventId, mention = mention))
        }
    }
    fun openConversation(room: RoomDestination) {
        mutable.update { if (it.canAccessRoom(room.id)) it.copy(selectedRoom = room) else it }
    }
    fun rememberVoiceFile(team: String?, path: List<String>) {
        mutable.update { it.copy(lastFile = VoiceTarget("files",team.orEmpty(),path.joinToString("/"),"preview")) }
    }
    fun selectTab(index: Int) { mutable.update { it.copy(selectedTab = index,priorTab = it.selectedTab) } }
    fun openTask(id: String) {
        mutable.update { it.copy(selectedTask = id, taskHistory = it.taskHistory + listOfNotNull(it.selectedTask)) }
    }
    fun seeRoomTasks(room: String) {
        mutable.update { it.copy(roomProgress = it.roomProgress.read(room)) }
    }
    fun openRoomTask(id: String) {
        mutable.update { it.copy(selectedTask = id, selectedRoom = null, roomBeforeTask = it.selectedRoom, taskHistory = emptyList()) }
    }
    fun back() {
        val room = mutable.value.selectedRoom?.id
        mutable.update {
            when {
                it.selectedRoom != null -> it.copy(selectedRoom = null, previousChat = it.selectedRoom.id)
                it.taskHistory.isNotEmpty() -> it.copy(selectedTask = it.taskHistory.last(), taskHistory = it.taskHistory.dropLast(1))
                else -> it.copy(selectedTask = null, selectedRoom = it.roomBeforeTask, roomBeforeTask = null)
            }
        }
        if (room != null) scheduleHistoryWrite(room)
    }

    private var trustAnswer: CompletableDeferred<Boolean>? = null

    fun answerTrust(approved: Boolean) { trustAnswer?.complete(approved) }

    private suspend fun confirmTrust(prompt: TrustPrompt): Boolean {
        val answer = CompletableDeferred<Boolean>()
        trustAnswer = answer
        mutable.update { it.copy(trustPrompt = prompt) }
        return try { answer.await() } finally {
            trustAnswer = null
            mutable.update { it.copy(trustPrompt = null) }
        }
    }

    fun login(entry: LoginEntry, username: String, password: String, completed: (LoginFailure?) -> Unit) {
        if (mutable.value.busy) return
        mutable.update { it.copy(busy = true, error = null) }
        viewModelScope.launch {
            try {
                val session = api.login(entry.address, entry.address, username, password, entry.expectedRoot, ::confirmTrust)
                try { vault.save(session) }
                catch (error: Exception) {
                    withContext(NonCancellable) { withTimeoutOrNull(3000) { runCatching { api.logout(session) } } }
                    throw error
                }
                returnTo = returnTo?.takeIf { it.matches(session) }
                mutable.value = AppState(session = session, loadingSession = false, previousLogin = vault.beginVisit(session), selectedTab = returnTo?.tab ?: 3)
                completed(null)
            } catch (failure: LoginFailure) {
                completed(failure)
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
                clearHistory(s.id)
                coverAccount = null
                artifactCovers = ChatThumbnails()
                returnTo = null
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

    fun disconnected() {
        mutable.update { it.copy(syncReady = false, syncError = "正在重新连接…") }
    }

    private fun AppState.cacheEligible(room: String) =
        archiveLoaded && profile != null && canAccessRoom(room) && !archived(room) &&
            room !in deletedRooms && matrix.rooms[room]?.encrypted == false

    private suspend fun restoreCache(account: AccountSession) {
        val cache = messageCache ?: return
        val snapshot = mutable.value
        if (clearingHistory || !current(account) || snapshot.loading || !snapshot.archiveLoaded || snapshot.profile == null ||
            snapshot.matrix.nextBatch == null || restoredCache == account.id) return
        restoredCache = account.id
        val revision = cacheGeneration
        val values = cache.read(account.id, snapshot.matrix.rooms.keys.filter { snapshot.cacheEligible(it) }.toSet())
        if (revision != cacheGeneration) return
        updateFor(account) { state ->
            val known = values.filter { it.requiresDirectory }.map { it.room }
            val scoped = state.copy(knownPrivateRooms = state.knownPrivateRooms + known).updatePrivateDirectories()
            var matrix = scoped.matrix
            for (history in values) {
                if (scoped.cacheEligible(history.room)) matrix = matrix.updateRoom(history.room) { it.restoreHistory(history) }
            }
            scoped.copy(matrix = matrix)
        }
        if (current(account)) {
            for (history in values) if (!mutable.value.canAccessRoom(history.room)) discardHistory(account, history.room)
            mutable.value.matrix.rooms.keys.forEach(::scheduleHistoryWrite)
        }
    }

    private fun scheduleHistoryWrite(id: String) {
        val cache = messageCache ?: return
        val account = mutable.value.session ?: return
        if (clearingHistory || restoredCache != account.id || !mutable.value.cacheEligible(id) || id in historyWrites) return
        historyWrites[id] = viewModelScope.launch {
            try {
                delay(1000)
                if (!current(account) || !mutable.value.cacheEligible(id)) return@launch
                val room = mutable.value.matrix.rooms[id] ?: return@launch
                if (room.pendingHistory != null) return@launch
                val history = room.cachedHistory()
                if (history != null && mutable.value.selectedRoom?.id != id) updateFor(account) { state ->
                    state.copy(matrix = state.matrix.updateRoom(id) { if (it === room) it.trimHistory(history) else it })
                }
                cache.write(account.id, id, history?.copy(requiresDirectory = id in mutable.value.knownPrivateRooms))
            } finally {
                historyWrites.remove(id)
            }
        }
    }

    private suspend fun discardHistory(account: AccountSession, id: String) {
        historyWrites.remove(id)?.cancelAndJoin()
        updateFor(account) { state ->
            state.copy(matrix = state.matrix.updateRoom(id) { it.copy(pendingHistory = null) })
        }
        messageCache?.write(account.id, id, null)
    }

    private suspend fun clearHistory(account: String? = null): Boolean {
        clearingHistory = true
        cacheGeneration++
        if (account != null && restoredCache == account) restoredCache = null
        val writes = historyWrites.values.toList()
        writes.forEach(Job::cancel)
        return try {
            writes.joinAll()
            val cleared = vault.mediaCache.clear(account)
            (messageCache?.clear(account) ?: true) && cleared
        } finally { clearingHistory = false }
    }

    fun clearMessageCache() = operation {
        check(clearHistory()) { "无法清除本地消息缓存，请重试。" }
        restoredCache = null
        updateFor(it) { state ->
            state.copy(matrix = MatrixState(), syncReady = false, historyReset = state.historyReset + 1)
        }
    }

    private fun restorePosition(s: AccountSession) {
        val saved = returnTo?.takeIf { it.matches(s) } ?: return
        val snapshot = mutable.value
        if (snapshot.loading || snapshot.matrix.nextBatch == null || !current(s)) return
        if (snapshot.profile == null) return
        returnTo = null
        if (snapshot.selectedRoom != null || snapshot.selectedTask != null || snapshot.selectedTab != saved.tab) return
        val room = saved.room?.takeIf { snapshot.canAccessRoom(it.id) && (it.id in snapshot.matrix.rooms || snapshot.archived(it.id)) }
        val task = saved.task?.takeIf { id -> snapshot.tasks.any { it.id == id } }
        mutable.update { it.copy(selectedRoom = room, selectedTask = task) }
    }

    suspend fun runForeground(networkChanged: Boolean) {
        mutable.update { it.copy(syncReady = false) }
        if (networkChanged) api.networkChanged()
        state.map { it.session to it.historyReset }.distinctUntilChanged().collectLatest { (s, _) ->
            if (s != null) coroutineScope {
                val dispatch = Channel<Unit>(Channel.CONFLATED)
                val avatarUpdates = Channel<Unit>(Channel.CONFLATED)
                avatarUpdates.trySend(Unit)
                launch {
                    for (update in avatarUpdates) {
                        try {
                            val avatar = api.profileAvatar(s)
                            updateFor(s) { it.copy(profileAvatar = avatar) }
                        } catch (failure: CancellationException) {
                            throw failure
                        } catch (_: Exception) { /* Keep the previous profile offline. */ }
                    }
                }
                launch {
                    var catchUp = true
                    while (isActive && current(s)) {
                        try {
                            val response = withContext(Dispatchers.Default) {
                                val cursor = mutable.value.matrix.nextBatch
                                val response = api.sync(s, cursor, catchUp)
                                if (response.avatarChanged(s.userId, mutable.value.profileAvatar)) avatarUpdates.trySend(Unit)
                                if (cursor != null && response.hasTaskDispatch(mutable.value.agentIds)) {
                                    dispatch.trySend(Unit)
                                }
                                mutable.update { snapshot ->
                                    if (snapshot.session?.id != s.id) snapshot
                                    else {
                                        val matrix = snapshot.matrix.apply(response)
                                        val open = snapshot.selectedRoom?.id
                                        if (open != null && open in response.rooms.join) {
                                            matrix.rooms[open]?.timeline?.visibleMessages(snapshot.agentIds)
                                        }
                                        snapshot.copy(matrix = matrix, syncReady = true, syncError = null)
                                    }
                                }
                                response
                            }
                            restoreCache(s)
                            for ((id, change) in response.rooms.join) {
                                if (mutable.value.matrix.rooms[id]?.encrypted == true) discardHistory(s, id)
                                else if (change.timeline.events.isNotEmpty()) scheduleHistoryWrite(id)
                            }
                            for (id in response.rooms.leave.keys) discardHistory(s, id)
                            catchUp = false
                            restorePosition(s)
                        } catch (error: Exception) {
                            if (error is CancellationException) throw error
                            if ((error as? ApiException)?.status == 401) {
                                if (current(s) && !mutable.value.busy) {
                                    val previous = mutable.value
                                    returnTo = ReturnTo(s.matrix, s.controller, s.userId, previous.selectedTab,
                                        previous.selectedRoom, previous.selectedTask)
                                    updateFor(s) { it.copy(busy = true) }
                                    withContext(NonCancellable) {
                                        val cleared = runCatching { vault.clear() }.isSuccess
                                        clearHistory(s.id)
                                        if (current(s)) mutable.value = AppState(loadingSession = false,
                                            error = if (cleared) "登录已过期，请重新登录。" else "登录已过期，本地凭据清除失败。")
                                    }
                                    break
                                }
                            }
                            catchUp = true
                            val retry = (error as? ApiException)?.retryAfterMs
                            val reason = when {
                                retry != null -> "同步请求过于频繁，${(retry + 999) / 1000} 秒后自动重试"
                                else -> "正在重新连接…"
                            }
                            updateFor(s) { it.copy(syncReady = false, syncError = reason) }
                            delay(retry ?: 3000)
                        }
                    }
                }
                launch {
                    state.map { snapshot ->
                        if (!snapshot.syncReady || snapshot.session?.id != s.id) emptySet()
                        else snapshot.queues.filter { (room, items) ->
                            items.isNotEmpty() && room != snapshot.selectedRoom?.id && snapshot.writable(room) &&
                                snapshot.matrix.rooms[room]?.fullMembership == false
                        }.keys
                    }.distinctUntilChanged().collect { rooms ->
                        for (room in rooms) {
                            if (!mutable.value.writable(room)) continue
                            try { loadRoom(room) }
                            catch (error: Exception) {
                                if (error is CancellationException) throw error
                                // Keep the queue paused until reconnect or the user reopens this room.
                            }
                        }
                    }
                }
                launch {
                    state.collect { snapshot ->
                        if (snapshot.sending || !snapshot.syncReady || snapshot.session?.id != s.id) return@collect
                        for ((room, queue) in snapshot.queues) {
                            val first = queue.firstOrNull() ?: continue
                            if (!snapshot.archiveLoaded || !snapshot.writable(room)) continue
                            val latest = snapshot.queuedExecution(room, first) ?: continue
                            if (latest.interruptsDirectQueue()) {
                                // A later completion must not deliver messages left over from this run.
                                val held = queue.map { it.afterInterruption(latest) }
                                if (held != queue) mutable.compareAndSet(snapshot, snapshot.copy(queues = snapshot.queues + (room to held)))
                            } else if (!first.manualOnly && !first.failed && latest.canRelease(first.execution, first.lastReleasedRun)) {
                                dispatchQueued(room, first, automatic = true)
                                break
                            }
                        }
                    }
                }
                launch {
                    while (isActive && current(s)) {
                        refreshNow()
                        withTimeoutOrNull(15_000) { dispatch.receive() }
                    }
                }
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
            catch (error: Exception) { if (error is CancellationException) throw error; errors += refreshError(label, error); null }
        try {
            load("账号") { api.me(s) }?.let { value ->
                updateFor(s) { state ->
                    state.copy(profile = value).updatePrivateDirectories(managers = if (value.isPlatformAdmin) state.managers else emptyList())
                }
            }
            if (mutable.value.profile?.isPlatformAdmin == true) {
                load("Manager") {
                    try { api.managers(s) }
                    catch (error: ApiException) { if (error.status == 403) emptyList() else throw error }
                }?.let { value -> updateFor(s) { it.updatePrivateDirectories(managers = value) } }
            }
            load("助手") { api.workers(s) }?.let { value -> updateFor(s) { it.copy(workers = value) } }
            load("我的团队") {
                try { api.teams(s) }
                catch (error: ApiException) { if (error.status == 403) emptyList() else throw error }
            }?.let { value -> updateFor(s) { it.updatePrivateDirectories(teams = value) } }
            load("归档房间") { loadArchived() }
            load("任务") { api.projects(s) }?.let { projects ->
                val tasks = mutableListOf<BoardTask>()
                val attention = mutableListOf<WorkItem>()
                projects.forEach { project ->
                    val workflow = load("任务 ${project.title}") { api.workflow(s, project) }
                    tasks += workflow?.boardTasks ?: mutable.value.tasks.filter { it.teamId == project.team_id && it.projectId == project.project_id }
                    load("待办 ${project.title}") { api.attention(s, project) }?.let { items -> attention += items.filter { !it.resolved }.map { WorkItem(project, it) } }
                    if (!current(s)) return
                }
                val merged = tasks.associateBy { it.id }.toMutableMap()
                val catalog = load("任务索引") {
                    try { api.tasks(s) } catch (error: ApiException) {
                        if (error.status == 404) TaskList() else throw error
                    }
                }
                if (catalog != null) {
                    if (!catalog.complete) errors += "部分任务暂未同步"
                    catalog.tasks.forEach { record ->
                        val project = projects.firstOrNull { it.project_id == record.project_id && it.team_id == record.team_id }
                        val key = "${record.team_id}/${record.project_id}/${record.task_id}"
                        merged[key] = record.boardTask(project, merged[key])
                    }
                }
                updateFor(s) { state ->
                    val index = merged.values.filterNot { it.executionRoomId in state.deletedRooms }.sortedBy { it.id }
                    val progress = if (catalog?.complete == true && errors.isEmpty() && state.archiveLoaded)
                        state.roomProgress.refresh(index, state.archivedRooms.map { it.room_id }.toSet()) else state.roomProgress
                    state.copy(taskIndexComplete = catalog?.complete == true, tasks = index, roomProgress = progress,
                        attention = attention.filterNot { it.item.room_id in state.deletedRooms })
                }
            }
            updateFor(s) { it.copy(resourceErrors = errors) }
        } finally {
            updateFor(s) { it.copy(loading = false) }
            refreshLock.unlock()
        }
        for (id in mutable.value.knownPrivateRooms.filterNot(mutable.value::canAccessRoom)) discardHistory(s, id)
        restoreCache(s)
        restorePosition(s)
        for (parent in mutable.value.assistantRooms.filter { it.id in mutable.value.topics }) {
            if (!current(s)) return
            try { loadTopics(parent) } catch (e: Exception) { if (e is CancellationException) throw e }
        }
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

    suspend fun prepareSpeech(dir: java.io.File, progress: (Int) -> Unit) = api.speechModel(activeSession(), dir, progress)
    suspend fun reminder(scope: Map<String, String>, room: String) = api.reminder(activeSession(), scope, room)
    suspend fun saveReminder(scope: Map<String, String>, view: ReminderSettings, enabled: Boolean, seconds: Int) =
        api.saveReminder(activeSession(), scope, view, enabled, seconds)

    suspend fun setPersist(task: BoardTask, mode: String, target: String, generation: String?, deadline: String?, maxTokens: Long?) =
        api.setPersist(activeSession(), task, mode, target, generation, deadline, maxTokens)
    suspend fun taskMeta(task: BoardTask) = api.taskMeta(activeSession(), task)
    suspend fun taskTraces(task: BoardTask) = api.taskTraces(activeSession(), task)
    suspend fun artifactLibrary(session: AccountSession, scope: String, save: ArtifactLibrary? = null): ArtifactLibrary {
        check(session.id == activeSession().id)
        return api.artifactLibrary(session, scope, save)
    }
    suspend fun uploadArtifact(session: AccountSession, name: String, file: FilePayload): String {
        check(session.id == activeSession().id)
        return api.uploadArtifact(session, humanName(session), name, file)
    }
    suspend fun artifactLocations(session: AccountSession, task: BoardTask, files: List<TaskFile>): Map<TaskFile, ArtifactLocations> {
        check(current(session))
        val teams = mutable.value.teams
        val result = api.artifactLocations(session, humanName(session), teams, task, files)
        check(current(session) && mutable.value.teams == teams && mutable.value.session?.dashboard == session.dashboard) {
            "文件区已变化，请重新查找"
        }
        return result
    }
    suspend fun taskFiles(task: BoardTask) = api.taskFiles(activeSession(), task)
    private var artifactCovers = ChatThumbnails()
    private var coverAccount: AccountSession? = null
    internal fun taskCovers(): ChatThumbnails {
        val account = mutable.value.session
        if (coverAccount != account) {
            coverAccount = account
            artifactCovers = ChatThumbnails()
        }
        return artifactCovers
    }
    internal suspend fun taskCover(task: BoardTask, file: TaskFile): ByteArray {
        val session = activeSession()
        check(!api.taskFileSensitive(session, task, file) && current(session))
        val payload = api.taskFile(session, task, file)
        check(current(session))
        return payload.bytes
    }
    internal fun taskPreview(task: BoardTask, file: TaskFile): PreviewRequest {
        val session = activeSession()
        return PreviewRequest(file.name, { api.taskFileSensitive(session, task, file) }, task.title) {
            check(current(session))
            api.taskFile(session, task, file)
        }
    }
    suspend fun downloadArtifact(message: ChatMessage, task: BoardTask, output: java.io.OutputStream) {
        val snapshot = mutable.value
        val session = snapshot.session ?: throw ApiException(401, "")
        val room = snapshot.selectedRoom ?: throw ApiException(403, "")
        if (message.sender !in snapshot.agentIds || message.artifactOwner(room.id, snapshot.tasks)?.id != task.id)
            throw ApiException(403, "")
        api.taskFile(session, task, requireNotNull(message.flaggedArtifact), output)
    }
    suspend fun cancelTask(task: BoardTask, reason: String): String? {
        val s = activeSession()
        val projection = api.cancelTask(s, task, reason)
        if (current(s)) refreshNow()
        return projection
    }
    suspend fun archiveStatus(room: String) = api.archiveStatus(activeSession(), room)
    suspend fun loadArchived() {
        val s = activeSession()
        archiveLock.lock()
        try {
            val rooms = api.archivedRooms(s)
            updateFor(s) { state -> state.copy(archivedRooms = rooms.filterNot { it.room_id in state.deletedRooms }, archiveLoaded = true) }
            for (room in rooms) discardHistory(s, room.room_id)
        } finally { archiveLock.unlock() }
    }
    suspend fun deleteArchived(id: String): String {
        val s = activeSession()
        mutable.value.deletionBlock(id)?.let { error(it) }
        val missed = api.deleteArchived(s, id)
        discardHistory(s, id)
        updateFor(s) { state ->
            val removed = state.tasks.deletionTasks(id).toSet()
            state.copy(
                deletedRooms = state.deletedRooms + id,
                archivedRooms = state.archivedRooms.filterNot { it.room_id == id },
                matrix = state.matrix.copy(rooms = state.matrix.rooms - id, invites = state.matrix.invites - id),
                tasks = state.tasks.filterNot { it in removed },
                attention = state.attention.filterNot { it.item.room_id == id },
                attachments = state.attachments - id, queues = state.queues - id,
            )
        }
        if (current(s)) refresh()
        return if (missed == 0) "已永久删除房间和关联任务文件"
            else "房间和关联任务文件已删除，$missed 名成员未能移出"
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
        val view = try { api.dashboardLogin(s, password) }
        catch (failure: ApiException) {
            if (failure.status == 401) error("团队文件登录失败，请检查 Dashboard 密码")
            throw failure
        }
        val updated = s.copy(dashboard = view)
        try {
            check(current(s))
            vault.save(updated)
            updateFor(s) { it.copy(session = updated, storageExpired = false, error = null) }
        } catch (error: Exception) {
            withContext(NonCancellable) { runCatching { api.dashboardLogout(s, view) } }
            throw error
        }
        s.dashboard?.takeIf { it.deviceToken != view.deviceToken && it.cookie != view.cookie }?.let { old ->
            withTimeoutOrNull(3000) { runCatching { api.dashboardLogout(s, old) } }
        }
    }

    internal suspend fun avatarSaved(s: AccountSession) {
        val avatar = try { api.profileAvatar(s) } catch (e: Exception) {
            if (e is CancellationException) throw e
            null
        }
        updateFor(s) { it.copy(profileAvatar = avatar) }
    }

    internal fun expireStorage(view: DashboardSession) {
        mutable.update { if (it.session?.dashboard === view) it.copy(storageExpired = true) else it }
    }

    private suspend fun <T> storage(s: AccountSession, request: suspend (DashboardSession) -> T): T {
        val view = requireNotNull(s.dashboard) { "请在我的文件中连接团队文件区" }
        try {
            return request(view)
        } catch (expired: StorageLoginRequired) {
            expireStorage(view)
            throw expired
        }
    }

    suspend fun fileIndex(team: String?, previous: FileIndex?): FileIndex {
        val s = activeSession()
        return if (team == null) api.personalIndex(s, humanName(s), previous)
        else storage(s) { api.teamIndex(s, it, team, previous) }
    }

    suspend fun editFiles(team: String?, operation: suspend FileEditor.() -> Unit) {
        val s = activeSession()
        val owner = humanName(s)
        if (team == null) FileEditor(api, s, owner, null, null).operation()
        else storage(s) { FileEditor(api, s, owner, team, it).operation() }
    }

    suspend fun workspaceFiles(directory: List<String>, team: String? = null): List<WorkspaceFile> {
        val s = activeSession()
        if (team != null) return storage(s) { api.teamFiles(s, it, team, directory) }
        return api.workspaceFiles(s, humanName(s), directory)
    }
    suspend fun workspaceFile(path: List<String>, team: String? = null, preview: Boolean = true): FilePayload {
        val s = activeSession()
        if (team != null) return storage(s) { api.teamFile(s, it, team, path, preview) }
        return api.workspaceFile(s, humanName(s), path, preview)
    }
    suspend fun saveAttachment(message: ChatMessage, team: String? = null, original: FilePayload? = null): List<String> {
        val s = activeSession()
        val file = original ?: vault.mediaCache.attachment(api, s, requireNotNull(message.attachment))
        return if (team == null) api.saveAttachment(s, humanName(s), message, file)
        else {
            val name = message.content.text("filename") ?: message.body
            storage(s) { api.saveTeamFile(s, it, team, AttachmentDraftFile(name, file)) }
        }
    }
    suspend fun attachment(url: String, thumbnail: Boolean = false, expectedSize: Long? = null) = vault.mediaCache.attachment(api, activeSession(), url, thumbnail, expectedSize)
    fun attach(room: String, file: AttachmentDraft?) {
        mutable.update { it.copy(attachments = if (file == null) it.attachments - room else it.attachments + (room to file)) }
    }

    fun enqueue(room: String, item: QueuedMessage) {
        mutable.update { it.copy(queues = it.queues + (room to (it.queues[room].orEmpty() + item))) }
    }

    fun removeQueued(room: String, item: QueuedMessage) {
        mutable.update { it.copy(queues = it.queues + (room to (it.queues[room].orEmpty() - item))) }
    }

    suspend fun dispatchQueued(room: String, item: QueuedMessage, automatic: Boolean = false) {
        val snapshot = mutable.value
        val s = snapshot.session ?: return
        val queue = snapshot.queues[room].orEmpty()
        if (snapshot.sending || !snapshot.writable(room) || item !in queue) return
        val latest = snapshot.queuedExecution(room, item) ?: return
        if (automatic && (item != queue.first() || item.manualOnly || item.failed || !latest.canRelease(item.execution, item.lastReleasedRun))) return
        val sent = send(room, item.text, item.target, item.transaction, item.extra, item.attachment)
        updateFor(s) { state ->
            val remaining = state.queues[room].orEmpty().mapNotNull {
                when {
                    it == item -> if (sent) null else item.copy(failed = true)
                    // One completion releases one item, even when several were queued during the same run.
                    latest.status == "completed" && it.execution.agentId == latest.agentId -> it.copy(lastReleasedRun = latest.runId)
                    else -> it
                }
            }
            state.copy(queues = state.queues + (room to remaining))
        }
    }

    private val topicRevisions = mutableMapOf<String, String>()

    private fun topicApi(s: AccountSession, parent: RoomDestination): TopicApi {
        val state = mutable.value
        check(current(s) && parent in state.assistantRooms)
        val team = state.teams.firstOrNull { it.leaderDMRoomID == parent.id }
        val scope = if (team != null) mapOf("team" to team.name)
            else mapOf("manager" to state.managers.first { it.roomID == parent.id }.name)
        return TopicApi(api,s,parent.id,scope)
    }

    suspend fun loadTopics(parent: RoomDestination) {
        val s = activeSession()
        val revision = java.util.UUID.randomUUID().toString()
        topicRevisions[parent.id] = revision
        val entries = topicApi(s,parent).list()
        if (!current(s) || topicRevisions[parent.id] != revision || parent !in mutable.value.assistantRooms) return
        val previous = mutable.value.topics[parent.id].orEmpty()
        val gone = previous.map { it.roomId }.toSet() - entries.map { it.roomId }.toSet()
        updateFor(s) { state ->
            val selected = state.selectedRoom
            val replacement = if (previous.none { it.roomId == selected?.id }) selected
                else entries.find { !it.archived && it.roomId == selected?.id }?.let { RoomDestination(it.roomId,it.title,parent.target) } ?: parent
            state.copy(topics = state.topics + (parent.id to entries),
                knownPrivateRooms = state.knownPrivateRooms + entries.map { it.roomId },
                matrix = state.matrix.copy(rooms = state.matrix.rooms - gone),
                queues = state.queues - gone, attachments = state.attachments - gone,
                selectedRoom = replacement)
        }
        gone.forEach { discardHistory(s,it) }
    }

    suspend fun changeTopic(parent: RoomDestination, topic: AssistantTopic, patch: JsonObject?) {
        val s = activeSession()
        check(topic in mutable.value.topics[parent.id].orEmpty())
        val service = topicApi(s,parent)
        if (patch == null) service.delete(topic)
        else check(service.edit(topic.id,patch).roomId == topic.roomId)
        if (current(s)) loadTopics(parent)
    }

    suspend fun openTopic(parent: RoomDestination, item: AssistantTopic?, draft: String, message: String) {
        val s = activeSession()
        val service = topicApi(s,parent)
        val topic = item ?: service.edit(draft,buildJsonObject { put("message",message.take(300)) },true)
        check(current(s))
        if (item == null) loadTopics(parent)
        val id = topic.roomId
        fun valid() = current(s) && mutable.value.topicParent(id) == parent.id && mutable.value.canAccessRoom(id)
        check(valid())
        if (id !in mutable.value.matrix.rooms) api.join(s,id)
        check(valid())
        loadRoom(id)
        check(valid())
        if (mutable.value.matrix.rooms[id]?.messages?.isEmpty() == true) {
            val page = api.messages(s,id,null)
            updateFor(s) { state -> state.copy(matrix = state.matrix.updateRoom(id) {
                if (it.messages.isEmpty()) it.copy(previousBatch = page.end).ingest(page.chunk.asReversed()) else it
            }) }
        }
        check(valid())
        if (item == null) check(send(id,message,parent.target,draft))
        if (valid()) openConversation(RoomDestination(id,topic.title,parent.target))
    }

    fun join(id: String) = operation { s ->
        api.join(s, id)
        updateFor(s) { state ->
            val name = state.teams.find { it.teamRoomID == id }?.title ?: state.matrix.invites[id]?.substringBefore(" · @") ?: id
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
        if (mutable.value.archived(id)) {
            val history = api.messages(s, id, null)
            updateFor(s) { state ->
                if (!state.archived(id)) state else {
                    val room = (state.matrix.rooms[id] ?: ChatRoom(id)).copy(previousBatch = history.end)
                        .ingest(history.chunk.asReversed())
                    state.copy(matrix = state.matrix.copy(rooms = state.matrix.rooms + (id to room)))
                }
            }
            return
        }
        val wasJoined = id in mutable.value.matrix.rooms
        val events = api.roomState(s, id)
        updateFor(s) { state ->
            if (wasJoined && id !in state.matrix.rooms) return@updateFor state
            val room = (state.matrix.rooms[id] ?: ChatRoom(id)).copy(members = emptyMap(), memberAvatars = emptyMap(), fullMembership = true).ingest(events)
            state.copy(matrix = state.matrix.copy(rooms = state.matrix.rooms + (id to room)))
        }
    }
    suspend fun loadReceipts(room: String, revision: String) {
        val s = activeSession()
        val receipts = api.sessionReceipts(s, room, revision)
        if (receipts.isEmpty()) return
        updateFor(s) { state ->
            state.copy(matrix = state.matrix.updateRoom(room) { it.ingest(receipts) })
        }
    }
    suspend fun searchRoom(room: String, term: String, cursor: String?) = api.searchRoom(activeSession(), room, term, cursor)

    suspend fun recoverEdits(id: String, roots: Set<String>) {
        val s = activeSession()
        val room = mutable.value.matrix.rooms[id] ?: return
        // A limited sync can consist entirely of snapshots of an older message.
        if (room.pendingHistory == null && room.messages.isEmpty() && room.previousBatch != null) older(id)
        for (root in roots) {
            if (!current(s) || mutable.value.matrix.rooms[id]?.missingRoots?.contains(root) != true) continue
            val event = try { api.roomEvent(s, id, root) }
            catch (e: ApiException) { if (e.status == 404 || e.status == 403) continue else throw e }
            if (event != null) {
                updateFor(s) { it.copy(matrix = it.matrix.updateRoom(id) { room -> room.withRoot(event) }) }
                scheduleHistoryWrite(id)
            }
        }
    }
    suspend fun older(id: String, limit: Int = 50, skipInvisiblePages: Boolean = false, topic: String? = null) {
        val s = mutable.value.session ?: return
        val request = s.id to id
        if (!historyRequests.add(request)) return
        try {
            fun readableIds(state: AppState): List<String> {
                val messages = state.matrix.rooms[id]?.timeline?.visibleMessages(state.agentIds).orEmpty()
                return (topic?.let { messages.topic(it).messages } ?: messages)
                    .filter { it.readableHistoryItem() }.map { it.id }.distinct()
            }
            val visible = if (skipInvisiblePages) readableIds(mutable.value).toSet() else emptySet()
            val seen = mutableSetOf<String>()
            do {
                if (!current(s) || !mutable.value.canAccessRoom(id)) return
                if (skipInvisiblePages && mutable.value.selectedRoom?.id != id) return
                val from = mutable.value.matrix.rooms[id]?.previousBatch ?: return
                if (!seen.add(from)) return
                val page = api.messages(s, id, from, if (seen.size > 1) 200 else limit)
                updateFor(s) { state ->
                    if (state.canAccessRoom(id)) state.copy(matrix = state.matrix.updateRoom(id) { it.withHistory(from, page) }) else state
                }
                scheduleHistoryWrite(id)
                if (skipInvisiblePages && readableIds(mutable.value).takeWhile { it !in visible }.size >= HISTORY_PAGE_TARGET) return
            } while (skipInvisiblePages)
        } finally {
            historyRequests.remove(request)
        }
    }
    suspend fun send(room: String, text: String, target: String?, transactionId: String, extra: JsonObject = buildJsonObject {},
                     attachment: AttachmentDraft? = null, controlRun: ChatExecution? = null): Boolean {
        val snapshot = mutable.value
        val s = snapshot.session ?: return false
        val type = if (extra.obj(GROUP_CONTROL_EVENT) != null) GROUP_CONTROL_EVENT else "m.room.message"
        if (snapshot.sending || !snapshot.writable(room, type)) return false
        val refs = (extra.obj("m.new_content") ?: extra).fileReferences()
        if (refs.isNotEmpty()) {
            val team = snapshot.referenceTeam(room) ?: return false
            if (refs.any { !it.belongsTo(team) }) return false
        }
        if (controlRun != null && !snapshot.controlReady(room, controlRun)) return false
        val chat = snapshot.matrix.rooms.getValue(room)
        val fields = chat.withAudience(extra, snapshot.agentIds, snapshot.humanIds)
        mutable.update { it.copy(sending = true) }
        try {
            val directWorker = if (controlRun == null && type == "m.room.message" &&
                "m.new_content" !in fields && "m.mentions" !in fields && "com.agentteams.control" !in fields &&
                "com.agentteams.answer" !in fields) chat.workerRecipient(s.userId, snapshot.workers) else null
            val recipient = target ?: directWorker
            val body = addressedBody(text, target, directWorker, attachment != null)
            if (attachment == null) api.send(s, room, body, transactionId, recipient, fields)
            else {
                val sent = api.sendFile(s, room, attachment, transactionId, recipient, body, fields, canSend = {
                    val latest = mutable.value
                    current(s) && latest.writable(room, type) &&
                        (controlRun == null || latest.controlReady(room, controlRun))
                }) { percent ->
                    mutable.update { state ->
                        if (state.session?.id == s.id && state.sending) state.copy(upload = room to percent) else state
                    }
                }
                if (!sent) return false
            }
            return current(s)
        } catch (error: Exception) {
            if (error is CancellationException) throw error
            if (error !is java.io.IOException || error is ApiException) updateFor(s) { it.copy(error = error.localizedMessage) }
            return false
        } finally { updateFor(s) { it.copy(sending = false, upload = null) } }
    }
    suspend fun answer(question: QuestionRequest, selected: Map<String, Set<String>>, custom: Map<String, String>, transactionId: String): Boolean {
        val s = mutable.value.session ?: return false
        if (mutable.value.questions.none { it == question } || question.id in mutable.value.submitted) return false
        val response = question.response(selected, custom, s.userId) ?: return false
        val sent = send(question.roomId, response.first, question.sender, transactionId, response.second)
        if (sent) updateFor(s) { it.copy(submitted = it.submitted + question.id) }
        return sent
    }
    suspend fun answer(approval: Approval, approve: Boolean, transactionId: String): Boolean {
        val s = mutable.value.session ?: return false
        if (mutable.value.approvals.none { it == approval }) {
            updateFor(s) { it.copy(error = "请求已过期或已处理，请刷新房间。") }
            return false
        }
        if (approval.expired()) { updateFor(s) { it.copy(error = "这个审批请求已超时，请刷新房间。") }; return false }
        if (approval.taskId != null) {
            try {
                api.decideTask(s, approval, approve)
                updateFor(s) { it.copy(submitted = it.submitted + approval.id) }
                return true
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                updateFor(s) { it.copy(error = "未确认审批结果，请刷新任务后重试。") }
                return false
            }
        }
        val sent = send(approval.roomId, approval.command(approve), approval.sender, transactionId, approval.answerContent(approve, s.userId))
        if (sent) updateFor(s) { it.copy(submitted = it.submitted + approval.id) }
        return sent
    }
    fun redact(room: String, event: String) = operation { s ->
        require(mutable.value.writable(room, "m.room.redaction")) { "当前没有撤回权限" }
        require(mutable.value.matrix.rooms[room]?.events?.get(event)?.sender == s.userId)
        api.redact(s, room, event, java.util.UUID.randomUUID().toString())
    }

    suspend fun markRead(id: String, mention: String? = null) {
        val state = mutable.value
        val s = state.session ?: return
        val room = state.matrix.rooms[id] ?: return
        if (state.selectedRoom?.id != id || !state.canAccessRoom(id) || room.encrypted) return
        val event = if (mention != null) {
            room.unreadMentions(s.userId).firstOrNull { it.revisionId == mention }?.revisionId
        } else room.latestRevision
        if (event == null || event == room.fullyRead) return
        try {
            api.markRead(s, id, event, room.receiptThrough(event) ?: return)
            updateFor(s) { current ->
                current.copy(matrix = current.matrix.updateRoom(id) { updated ->
                    if (updated.fullyRead != room.fullyRead) updated
                    else updated.afterRead(s.userId, event, mention != null)
                })
            }
        } catch (error: Exception) { if (error is CancellationException) throw error }
    }
}
