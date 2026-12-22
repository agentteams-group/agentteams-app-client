package org.agentteams.mobile.core

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

@Serializable
data class NavigationAction(val action: String, val target: String = "", val scope: String = "")

suspend fun ApiClient.resolveNavigation(session: AccountSession, text: String, page: String, hasTask: Boolean, continuousRun: Boolean? = null): NavigationAction {
    val body = buildJsonObject {
        put("text", text)
        put("page", page)
        put("hasCurrentTask", hasTask)
        if (continuousRun != null) {
            put("mode", "continuous")
            put("running", continuousRun)
        }
    }
    return json.decodeFromString(controller(session, listOf("navigation", "resolve"), method = "POST", body = body))
}

fun localNavigation(text: String): NavigationAction? {
    val command = text.filter(Char::isLetterOrDigit).lowercase()
    val clean = command.removePrefix("麻烦").removePrefix("请").removePrefix("你").removePrefix("帮我").removeSuffix("吧")
    val target = listOf("打开", "进入", "进一下", "跳转到", "切换到", "查看", "去看", "看看")
        .firstOrNull { clean.startsWith(it) }?.let { clean.removePrefix(it).removePrefix("一下") }
    return when (command) {
        "任务", "任务看板", "打开任务首页", "打开任务看板", "任务首页" -> NavigationAction("open_task_board")
        "打开我的产物", "打开产物", "我的产物", "查看产物" -> NavigationAction("open_artifacts")
        "打开agentteams助手", "agentteams助手" -> NavigationAction("open_assistant", "AgentTeams助手")
        "打开我的团队", "我的团队" -> NavigationAction("open_page", "teams")
        "打开助手首页", "助手首页" -> NavigationAction("open_page", "assistants")
        "打开工作台", "工作台" -> NavigationAction("open_page", "workbench")
        "文件", "打开文件", "打开我的文件", "我的文件" -> NavigationAction("open_page", "files")
        "产物" -> NavigationAction("open_artifacts")
        "打开我的待办", "查看待办" -> NavigationAction("open_page", "inbox")
        "查看未读消息", "哪些会话还有未读" -> NavigationAction("open_page", "unread")
        "有哪些问题等我回答" -> NavigationAction("open_page", "questions")
        "哪些审批快过期" -> NavigationAction("open_page", "expiring")
        "查看待审批", "打开待审批" -> NavigationAction("open_page", "approvals")
        "查看提到我的消息", "谁提到了我" -> NavigationAction("open_page", "mentions")
        "哪些任务卡住了", "查看受阻任务" -> NavigationAction("filter_tasks", scope = "blocked")
        "哪些任务待验收", "查看待验收任务" -> NavigationAction("filter_tasks", scope = "review")
        "看看进行中的任务", "进行中的任务" -> NavigationAction("filter_tasks", scope = "active")
        else -> when (target) {
            "会话文件", "当前会话文件" -> NavigationAction("open_page","chat_files")
            "会话任务", "当前会话任务" -> NavigationAction("open_page","chat_tasks")
            "任务", "任务看板", "任务首页" -> NavigationAction("open_task_board")
            "工作台" -> NavigationAction("open_page","workbench")
            "文件" -> NavigationAction("open_page","files")
            "我的团队" -> NavigationAction("open_page","teams")
            else -> null
        }
    }
}

fun spokenTask(text: String): String? {
    val command = text.filter(Char::isLetterOrDigit).lowercase().removePrefix("请").removePrefix("帮我").removeSuffix("吧")
    val verb = listOf("打开","进入","查看","跳转到","去看").firstOrNull { command.startsWith(it) } ?: return null
    val suffix = listOf("的任务详情","任务详情","的任务","任务").firstOrNull { command.endsWith(it) } ?: return null
    return command.removePrefix(verb).removePrefix("一下").removeSuffix(suffix)
        .takeIf { it.length in 2..48 && it !in setOf("当前","这个","最近","我的","所有","全部","今天","昨天") }
}

fun spokenChoice(text: String, labels: List<String>): Int? {
    val phrase = text.filter(Char::isLetterOrDigit).lowercase().removePrefix("选择").removePrefix("选").removePrefix("第").removeSuffix("个")
    val index = phrase.toIntOrNull() ?: listOf("一","二","三","四","五","六","七","八","九","十").indexOf(phrase) + 1
    if (index in 1..labels.size) return index - 1
    val key = phrase.removeSuffix("那个").removeSuffix("这个")
    return if (key.length < 2) null else labels.indices.singleOrNull { key in labels[it].filter(Char::isLetterOrDigit).lowercase() }
}
