package org.agentteams.wear

import android.app.Application
import android.app.NotificationManager
import android.app.job.JobScheduler
import androidx.compose.runtime.*
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.*
import kotlinx.serialization.json.*
import org.agentteams.mobile.SessionVault
import org.agentteams.mobile.core.*
import java.util.UUID

enum class Page(val label: String) {
    HOME("AgentTeams"), PENDING("待处理"), RUNS("执行中"), RECENT("消息与提醒"),
    DETAIL("详情"), TALK("语音指令"), CHOOSE("切换助手"), SETTINGS("设置")
}

fun watchClient(context: android.content.Context) = ApiClient(
    context.noBackupFilesDir.resolve("roots.json"), "AgentTeams Wear OS", allowManualIpTrust = true
)

class WatchState(private val app: Application) : AndroidViewModel(app) {
    private val vault = SessionVault(app)
    private val api = watchClient(app)
    var prompt by mutableStateOf<TrustPrompt?>(null)
        private set
    private var decision: CompletableDeferred<Boolean>? = null
    fun confirm(accept: Boolean) { decision?.complete(accept) }
    var session by mutableStateOf<AccountSession?>(null)
    var board by mutableStateOf(Board())
    var busy by mutableStateOf(false)
    var issue by mutableStateOf("")
    var page by mutableStateOf(Page.HOME)
    var origin by mutableStateOf(Page.HOME)
    var item by mutableStateOf<Item?>(null)
    var chosen by mutableStateOf<Route?>(null)
    var draft by mutableStateOf("")
    var demo by mutableStateOf(false)
    private val submitted = mutableSetOf<String>()
    private var last: Action? = null
    private var txn = ""
    val target get() = item?.route ?: chosen ?: board.routes.firstOrNull()

    fun start(example: String?) {
        if (session != null || demo || busy) return
        if (BuildConfig.DEBUG && example != null) {
            demo = true
            board = sample()
            when (example) {
                "settings" -> page = Page.SETTINGS
                "approval" -> detail(board.pending.first())
                "review" -> {
                    val item = board.pending.first()
                    detail(item.copy(title = "手表提醒验证 · 待你确认", reason = null,
                        approval = item.approval!!.copy(runtime = "task", taskId = "demo",
                            parameters = "执行节点 demo", riskDetails = "队长验收通过后将启动后续步骤，可能产生费用。拒绝会暂停后续执行。")))
                }
                "voice" -> { draft = "查一下昨天的 PR 通过测试了吗？"; page = Page.TALK }
                "pending" -> page = Page.PENDING
                "run" -> detail(board.active.first())
                "recent" -> page = Page.RECENT
            }
        } else work {
            session = vault.load()
            session?.let { update(api.board(it)) }
        }
    }

    private fun work(block: suspend () -> Unit) {
        if (busy) return
        busy = true
        issue = ""
        viewModelScope.launch {
            try { block() }
            catch (e: CancellationException) { throw e }
            catch (e: Exception) { issue = e.localizedMessage ?: "请求失败，请重试" }
            finally { busy = false }
        }
    }

    fun login(address: String, name: String, password: String) = work {
        val s = api.login(address, address, name, password) { challenge ->
            val answer = CompletableDeferred<Boolean>()
            decision = answer
            prompt = challenge
            try { answer.await() } finally { prompt = null; decision = null }
        }
        try { vault.save(s) } catch (e: Exception) {
            runCatching { api.logout(s) }
            throw e
        }
        session = s
        update(api.board(s))
    }

    fun logout() = work {
        val old = session
        if (!demo) {
            app.getSystemService(JobScheduler::class.java).cancel(Reminders.ID)
            vault.clear()
            app.getSystemService(NotificationManager::class.java).cancelAll()
            app.getSharedPreferences("alerts", 0).edit().clear().apply()
        }
        session = null
        demo = false
        board = Board()
        chosen = null
        submitted.clear()
        home()
        if (old != null) runCatching { api.logout(old) }.onFailure { issue = "本机已退出，服务端注销未确认" }
    }

    private fun update(value: Board) {
        board = value.copy(items = value.items.filterNot { it.key in submitted })
        if (chosen !in board.routes) chosen = null
    }

    suspend fun loadIdentity(account: AccountSession, onName: (String) -> Unit): ByteArray {
        val profile = api.ownProfile(account)
        val name = profile["displayname"]?.jsonPrimitive?.contentOrNull?.trim()
        onName(watchDisplayName(account.userId, name))
        val user = watchDisplayName(account.userId)
        return api.avatar(account, AvatarKey("human", user, profile["avatar_url"]?.jsonPrimitive?.contentOrNull))
    }

    fun refresh() = work { session?.let { update(api.board(it)) } }

    fun home() {
        item = null
        draft = ""
        page = Page.HOME
        issue = ""
        last = null
    }

    fun back() {
        when {
            page == Page.TALK && item != null -> { draft = ""; page = Page.DETAIL }
            page == Page.DETAIL -> { item = null; page = origin }
            else -> home()
        }
    }

    fun detail(value: Item) {
        origin = page
        item = value
        page = Page.DETAIL
    }

    fun submit(action: Action) = work {
        val s = session ?: return@work run { issue = "预览模式，未提交" }
        if (action != last) { last = action; txn = UUID.randomUUID().toString() }
        update(api.board(s))
        api.perform(s, board, action, txn)
        when (action) {
            is Action.Decision -> submitted.add(action.item.key)
            is Action.Answer -> submitted.add(action.item.key)
            is Action.Control -> if (action.text == null) submitted.add(action.item.key)
            else -> Unit
        }
        update(board)
        home()
        issue = "已提交"
    }
}

internal fun sample(): Board {
    val manager = Route("!manager", "Manager", "@manager:test")
    val bot = Route("!dev", "Engineer", "@dev:test")
    val a = Approval(bot.room, "approval", bot.agent, "openclaw", "read", "", "read_file", "test-report.md", null, severity = "low")
    val q = QuestionRequest("choose", manager.room, "question", manager.agent,
        listOf(HumanQuestion("platform", "需要测试哪些端？",
            listOf("Web", "iOS", "Android").map { QuestionOption(it, it) }, true)), null)
    return Board(listOf(manager, bot), listOf(
        Item("审批", bot, a.eventId, "读取测试报告", "核对登录失败的测试用例，定位报错原因。", approval = a),
        Item("提问", manager, q.eventId, "选择测试范围", question = q),
        Item("执行中", bot, "run", "排查登录失败的原因", run = ChatExecution("run", bot.agent, "running")),
        Item("提醒", manager, "reminder", "周报已整理好，请确认。")
    ))
}
