package org.agentteams.mobile.core

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.put

fun offlineAssistantSummary(assistants: List<Assistant>): String {
    val (sleeping, others) = assistants.partition { it.phase == "Sleeping" || it.state == "Sleeping" }
    val offline = others.filter { it.phase != "Running" || it.state == "Stopped" }
    val summary = if (offline.isEmpty()) "暂无离线助手" else "离线助手：" + offline.joinToString("、") { it.name }
    return if (sleeping.isEmpty()) summary else summary + "。休眠中：" + sleeping.joinToString("、") { it.name }
}

@Serializable
data class NavigationAction(val action: String, val target: String = "", val scope: String = "",
                            val correctedText: String? = null)

fun ChatRoom.chineseSpeechContext(user: String, task: String?): JsonObject? {
    if (encrypted) return null
    val title = task ?: name.takeUnless { it == id }.orEmpty()
    val recent = messages.takeLast(12).filter {
        it.sender == user && it.relation == null && it.content.text("msgtype") == "m.text" && it.body.isNotBlank()
    }.takeLast(2)
    if (title.isBlank() && recent.isEmpty()) return null
    return buildJsonObject {
        put("language", "zh")
        put("task", title.take(160))
        putJsonArray("recent") { recent.forEach { add(JsonPrimitive(it.body.take(80))) } }
    }
}

suspend fun ApiClient.resolveNavigation(session: AccountSession, text: String, page: String, hasTask: Boolean,
                                        continuousRun: Boolean? = null, fromComposer: Boolean = false,
                                        context: JsonObject? = null, assistantChat: Boolean = false): NavigationAction {
    val body = buildJsonObject {
        put("text", text)
        put("page", page)
        put("hasCurrentTask", hasTask)
        if (continuousRun != null) {
            put("mode", if (fromComposer) "composer" else "continuous")
            put("running", continuousRun)
            if (fromComposer) {
                put("conversation", if (assistantChat) "assistant" else "task")
                if (context != null) put("context", context)
            }
        }
    }
    return json.decodeFromString(controller(session, listOf("navigation", "resolve"), method = "POST", body = body))
}

// A non-null result is draft-only, including an incomplete request with no safe payload.
private val draftPrefix = Regex("""^(?:请你?|麻烦你?)?(?:帮我|给我)?(?:在|往|向)?(?:(?:当前)?(?:助手|聊天|消息)?输入框(?:里|中)?\s*[，,：:]?\s*)?(?:填入|填写|输入(?!框|法)|写入|填上|写上)(?:一下)?(?:以下内容|这段话)?[\s，,：:]*""")
private val draftSuffix = Regex("""^(?:请你?|麻烦你?)?(?:帮我|给我)?把(.+?)(?:填入|填到|写入|写到|放到|输入到)(?:当前)?(?:助手|聊天|消息)?输入框(?:里|中)?[。！!]*$""")
private val draftMarker = Regex("""输入框[里中]?(?:写上|写入|填写|填上|输入)|(?:放到|写到|输入到)(?:当前)?(?:助手|消息|聊天)?输入框|填入|填到|只填|仅填|只输入|只写草稿|不要发送|别发送|先别发|不要发出去|不发送|别发出去""")

fun voiceDraftContent(words: String): String? {
    val text = words.trim()
    draftPrefix.find(text)?.let { return text.substring(it.range.last + 1) }
    draftSuffix.matchEntire(text)?.let { return it.groupValues[1] }
    return if (draftMarker.containsMatchIn(text)) "" else null
}

private fun spokenTarget(command: String): String? {
    val clean = command.removePrefix("麻烦").removePrefix("请").removePrefix("你").removePrefix("帮我")
    val verb = listOf("打开", "进入", "进一下", "带我去", "带我回到", "带我到", "我想去", "转到", "跳转到", "跳到", "切换到", "切到", "切回", "前往", "返回到", "返回", "回到", "回", "导航到", "查看", "看一下", "去看", "看看", "去")
        .firstOrNull { clean.startsWith(it) } ?: return null
    val target = clean.removePrefix(verb).removePrefix("一下")
    return if (target.endsWith("吧") || target.endsWith("啊") || target.endsWith("呀")) target.dropLast(1) else target
}

private val commandPrefix = Regex("^(?:请你?|麻烦你?)?(?:帮我|给我|我想|我要|带我)?(?:打开|进入|跳转到|跳到|前往|返回到|返回|回到|回|转到|切换到|切到|导航到|带我去|去看看|去看|去|查找|查一下|找一下|找|看一下|查看|看看|看|显示|定位到|切回|进一下|帮我去|带我回到)?(?:一下)?")
private val commandSuffix = Regex("(吧|啊|呀|好吗|可以吗|行吗)$")
private val namedCommands = listOf(
    "all_messages" to Regex("^(?:全局搜索|跨会话搜(?:索)?|搜索所有会话(?:里的)?|搜全部消息)(.+)$"),
    "team_members" to Regex("^(.+?)团队的?成员$"),
    "team_tasks" to Regex("^(.+?)团队的?任务$"),
    "project_tasks" to Regex("^(.+?)项目(?:的?任务)?$"),
    "topic" to Regex("^(?:名为|叫)?(.+?)(?:独立会话|子会话)$"),
    "folder" to Regex("^(.+?)(?:文件夹|目录)$"),
    "artifact_type" to Regex("^(?:所有|生成的|最近的)?(pdf|pptx?|docx?|xlsx?|word|excel|图片|视频)(?:格式的?|类型的?)?(?:文件|产物|文档)?$"),
    "mention" to Regex("^(?:艾特|提及)(.+)$")
)
private fun shortcut(key: String): NavigationAction? {
    fun scope(name: String): String? = when (name) {
        "返回", "上一步", "上一页", "返回上一页", "回上一页", "回到上一页", "退回去", "返回上一级", "回到刚才的页面", "关闭预览", "关掉预览", "返回刚才的页面", "back", "goback" -> "back"
        "上一个会话", "上次聊天的地方", "刚才的对话", "刚才那个会话", "刚才聊天的地方", "上一个聊天", "上一个对话" -> "previous_chat"
        "新建对话", "新建会话", "新建独立会话", "新开一个会话", "新开一个对话", "开个新对话", "重新聊", "另起一个对话", "newchat" -> "new_chat"
        "主会话", "主对话", "原来的对话", "默认会话", "回到原来的会话" -> "main_chat"
        "回到底部", "底部", "最下面", "滚到底", "最后面", "最新消息", "最新一条消息", "跳到最后一条消息", "回到最新", "最新的位置" -> "latest_message"
        "第一条未读", "第一条未读消息", "未读的第一条", "从没看过的地方开始", "定位第一条未读消息", "未读起点" -> "first_unread"
        "最新回复", "最后一条回复", "助手最新回复", "最近一条助手回复", "上一条助手回复", "助手刚才怎么说的", "助手刚才说了什么" -> "latest_reply"
        "下一条审批", "下一个审批", "下一项审批", "下一个待审批", "下一条待审批", "还有什么要确认的" -> "next_approval"
        "下一个问题", "下一条待回答问题", "下一条待回答", "谁在等我回复", "下一个待回答的问题" -> "next_question"
        "下一条提醒", "下一个提醒", "下条提醒" -> "next_reminder"
        "最近的任务", "最新的任务", "最新任务", "最近创建的任务", "刚才那个任务", "上一个任务", "刚才的任务", "最后创建的任务" -> "recent_task"
        "已完成任务", "已完成的任务", "完成的任务", "做完的任务", "结束的任务", "哪些任务已经做完了", "哪些任务完成了" -> "completed"
        "今天的任务", "今日任务", "今天创建的任务", "今天做了什么" -> "today"
        "今天完成的任务", "今天做完的任务", "今天完成了哪些任务", "今日已完成任务" -> "today_completed"
        "昨天的任务", "昨日任务", "昨天创建的任务" -> "yesterday"
        "待开始任务", "待开始的任务", "未开始的任务", "还没开始的任务", "未开始任务", "哪些任务还没开始", "还有哪些任务没开始" -> "pending"
        "失败任务", "失败的任务", "执行失败的任务", "失败了的任务", "哪些任务执行失败了", "出错的任务" -> "failed"
        "已取消任务", "取消的任务", "已取消的任务", "被取消的任务" -> "cancelled"
        "按项目", "按项目展示", "按项目分组", "按项目查看任务", "项目视图", "按项目显示" -> "by_project"
        "按状态", "按状态展示", "按状态分组", "按状态查看任务", "状态视图", "按状态显示" -> "by_status"
        "清除筛选", "清空筛选", "清除筛选条件", "取消筛选", "重置筛选", "显示全部任务", "全部任务", "所有任务" -> "reset_board"
        "父任务", "主任务", "上一级任务", "当前任务的父任务" -> "parent_task"
        "当前节点", "当前执行节点", "正在执行的节点", "现在执行到哪一步了", "执行到哪一步了", "当前步骤" -> "active_node"
        "失败节点", "失败的节点", "出错的节点", "哪一步出错了", "哪一步失败了", "出错的步骤" -> "failed_node"
        "节点产物", "当前节点的产物", "这个节点的产物" -> "node_outputs"
        "最新产物", "最新的产物", "最近的产物", "刚生成的文件", "刚生成的产物", "最新的结果", "最新的成果" -> "latest_artifact"
        "最近文件", "最近使用的文件", "刚才那个文档", "上次打开的文件", "刚才的文件" -> "recent_file"
        "上级目录", "上一层目录", "上层目录", "上一级文件夹", "往上一层", "上一层文件夹" -> "up_folder"
        "根目录", "文件根目录", "顶层目录" -> "root_folder"
        "离线助手", "不在线的助手", "哪些助手不在线", "离线的助手" -> "offline"
        "排队消息", "发送队列", "待发送消息", "排队中的消息", "消息队列" -> "queue"
        "阅读状态", "消息阅读状态", "已读状态", "消息已读状态", "谁读了这条消息" -> "readers"
        "话题", "线程回复", "当前话题", "最新话题" -> "thread"
        "照片图库", "会话照片", "会话相册", "相册", "聊天图片" -> "gallery"
        "会话成员", "本群成员", "群成员", "成员列表" -> "members"
        "会话活动", "群活动", "最新动态" -> "activity"
        "引用回复", "回复上一条", "引用上一条消息" -> "reply"
        "添加附件", "选择附件", "附件选择", "上传附件", "选择文件" -> "attach"
        else -> null
    }
    val title = key.replaceFirst(commandPrefix, "").replace(commandSuffix, "")
    (scope(key) ?: scope(title))?.let { return NavigationAction("locate", scope = it) }
    when (title) {
        "首页", "主页", "主界面", "主页面", "主屏幕", "首頁", "手页", "首业", "home" -> return NavigationAction("open_page", "home")
        "需要你关注", "需要我关注的", "有什么需要我关注的", "需要我处理的事情", "有什么需要我确认的", "还有什么没处理", "我的待办", "待办", "待处理与提醒" -> return NavigationAction("open_page", "inbox")
        "助手主动消息", "主动消息", "助手给我发了什么", "主动提醒", "助手提醒", "我的提醒" -> return NavigationAction("open_page", "reminders")
        "找个助手", "我的助手", "助手", "助手首页", "助手列表" -> return NavigationAction("open_page", "assistants")
        "继续对话", "接着刚才聊", "回去继续聊", "继续聊", "继续聊天" -> return NavigationAction("open_page", "recent_chat")
        "待审批", "审批列表" -> return NavigationAction("open_page", "approvals")
        "待回复", "待回答" -> return NavigationAction("open_page", "questions")
        "艾特我的消息", "提到我的消息" -> return NavigationAction("open_page", "mentions")
        "未读消息", "未读会话" -> return NavigationAction("open_page", "unread")
        "我的团队", "团队", "团队列表" -> return NavigationAction("open_page", "teams")
        "工作台" -> return NavigationAction("open_page", "workbench")
        "我的文件", "个人文件" -> return NavigationAction("open_page", "files")
        "任务动态", "任务进展", "最近有什么进展" -> return NavigationAction("open_task_board")
    }
    if (Regex("然后|并且|删除|发送|取消|不要|不是|分享|转发|批准|拒绝|归档|别打开|别去|不要去|^(搜(?!索所有会话|全部消息)|关闭|别|不)").containsMatchIn(title)) return null
    for ((kind, regex) in namedCommands) {
        val name = regex.matchEntire(title)?.groupValues?.get(1) ?: continue
        if (name !in setOf("我的","这个","当前","指定","全部","所有")) return NavigationAction("locate", name, kind)
    }
    return null
}

fun localNavigation(text: String): NavigationAction? {
    val command = text.filter(Char::isLetterOrDigit).lowercase()
    shortcut(command)?.let { action ->
        // Keep the intent checks on normalized text, but search the literal identifier.
        if (action.scope == "all_messages") {
            val prefix = Regex("全局搜索|跨会话搜索?|搜索所有会话(?:里的)?|搜全部消息|搜全部消息").find(text)
            if (prefix != null) {
                val term = text.substring(prefix.range.last + 1).trim { it.isWhitespace() || it in "：:，,。！？!?" }
                if (term.filter(Char::isLetterOrDigit).lowercase() == action.target) return action.copy(target = term)
            }
        }
        return action
    }
    if (command == "打开归档任务") return NavigationAction("open_page", "archived_tasks")
    return when (spokenTarget(command) ?: command) {
        "首页", "主页", "主页面", "手页", "首业", "应用首页", "主界面", "主屏幕", "首頁", "主頁", "home" -> NavigationAction("open_page", "home")
        "助手", "助手页", "助手首页", "助手列表" -> NavigationAction("open_page", "assistants")
        "团队", "我的团队", "团队列表", "团队首页" -> NavigationAction("open_page", "teams")
        "工作台", "工作臺" -> NavigationAction("open_page", "workbench")
        "文件", "我的文件", "个人文件", "文件区" -> NavigationAction("open_page", "files")
        "账号与连接", "帐号与连接", "账号设置" -> NavigationAction("open_page", "account")
        "我的待办", "待办", "待处理", "待处理与提醒", "待办事项" -> NavigationAction("open_page", "inbox")
        "待审批", "我的审批", "审批列表" -> NavigationAction("open_page", "approvals")
        "提醒", "我的提醒", "助手提醒" -> NavigationAction("open_page", "reminders")
        "谁了我", "谁提到了我", "提到我的消息", "艾特我的消息" -> NavigationAction("open_page", "mentions")
        "已归档任务", "已归档任务房间", "任务归档列表" -> NavigationAction("open_page", "archived_tasks")
        "已归档会话", "已归档的会话", "已归档对话", "会话归档列表" -> NavigationAction("open_page", "archived_chats")
        "继续对话", "继续聊天", "最近的助手会话", "最近会话", "上次对话", "上次的对话" -> NavigationAction("open_page", "recent_chat")
        "未读消息", "哪些会话还有未读", "未读会话" -> NavigationAction("open_page", "unread")
        "有哪些问题等我回答", "待回答", "待回答的问题" -> NavigationAction("open_page", "questions")
        "哪些审批快过期", "哪些审批马上过期", "即将过期的审批" -> NavigationAction("open_page", "expiring")
        "找刚才没发出去的消息", "发送失败的消息" -> NavigationAction("open_page", "failed_messages")
        "切换会话", "切换与管理会话", "会话列表", "管理会话", "独立会话" -> NavigationAction("open_page", "chat_topics")
        "提醒设置", "助手提醒设置" -> NavigationAction("open_page", "reminder_settings")
        "会话成员", "本群成员", "会话上下文", "当前会话上下文" -> NavigationAction("open_page", "chat_context")
        "会话照片", "会话相册", "会话文件", "当前会话文件", "本会话文件", "这个会话的文件" -> NavigationAction("open_page", "chat_files")
        "会话任务", "当前会话任务", "本会话任务", "这个会话的任务" -> NavigationAction("open_page", "chat_tasks")
        "任务", "任务首页", "任务看板", "任务列表", "任务动态", "opentaskboard" -> NavigationAction("open_task_board")
        "产物", "产物页面", "产物界面", "我的产物", "产物列表", "openartifacts" -> NavigationAction("open_artifacts")
        "agentteams助手", "平台助手" -> NavigationAction("open_assistant", "AgentTeams助手")
        "进行中的任务", "进行中任务" -> NavigationAction("filter_tasks", scope = "active")
        "哪些任务卡住了", "受阻任务" -> NavigationAction("filter_tasks", scope = "blocked")
        "哪些任务待验收", "待验收任务" -> NavigationAction("filter_tasks", scope = "review")
        "会话活动", "线程回复", "消息已读状态", "待发送消息" -> NavigationAction("open_room")
        else -> null
    }
}

fun spokenTask(text: String): String? {
    val command = spokenTarget(text.filter(Char::isLetterOrDigit).lowercase()) ?: return null
    val suffix = listOf("的任务详情","任务详情","的任务","任务").firstOrNull { command.endsWith(it) } ?: return null
    return command.removeSuffix(suffix)
        .takeIf { it.length in 2..48 && it !in setOf("当前","这个","最近","我的","所有","全部","今天","昨天") }
}

fun spokenChoice(text: String, labels: List<String>): Int? {
    val phrase = text.filter(Char::isLetterOrDigit).lowercase().removePrefix("选择").removePrefix("选").removePrefix("第").removeSuffix("个")
    val index = phrase.toIntOrNull() ?: listOf("一","二","三","四","五","六","七","八","九","十").indexOf(phrase) + 1
    if (index in 1..labels.size) return index - 1
    val key = phrase.removeSuffix("那个").removeSuffix("这个")
    return if (key.length < 2) null else labels.indices.singleOrNull { key in labels[it].filter(Char::isLetterOrDigit).lowercase() }
}
