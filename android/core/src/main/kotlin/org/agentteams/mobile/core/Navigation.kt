package org.agentteams.mobile.core

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

@Serializable
data class NavigationAction(val action: String, val target: String = "", val scope: String = "")

suspend fun ApiClient.resolveNavigation(session: AccountSession, text: String, page: String, hasTask: Boolean): NavigationAction {
    val body = buildJsonObject {
        put("text", text)
        put("page", page)
        put("hasCurrentTask", hasTask)
    }
    return json.decodeFromString(controller(session, listOf("navigation", "resolve"), method = "POST", body = body))
}

fun localNavigation(text: String): NavigationAction? {
    val command = text.filter(Char::isLetterOrDigit).lowercase()
    return when (command) {
        "任务看板", "打开任务首页", "打开任务看板", "任务首页" -> NavigationAction("open_task_board")
        "打开我的产物", "打开产物", "我的产物", "查看产物" -> NavigationAction("open_artifacts")
        "打开agentteams助手", "agentteams助手" -> NavigationAction("open_assistant", "AgentTeams助手")
        "打开我的团队", "我的团队" -> NavigationAction("open_page", "teams")
        "打开助手首页", "助手首页" -> NavigationAction("open_page", "assistants")
        "打开工作台", "工作台" -> NavigationAction("open_page", "workbench")
        "打开我的文件", "我的文件" -> NavigationAction("open_page", "files")
        "打开我的待办", "查看待办" -> NavigationAction("open_page", "inbox")
        "查看未读消息", "哪些会话还有未读" -> NavigationAction("open_page", "unread")
        "有哪些问题等我回答" -> NavigationAction("open_page", "questions")
        "哪些审批快过期" -> NavigationAction("open_page", "expiring")
        "查看待审批", "打开待审批" -> NavigationAction("open_page", "approvals")
        "查看提到我的消息", "谁提到了我" -> NavigationAction("open_page", "mentions")
        "哪些任务卡住了", "查看受阻任务" -> NavigationAction("filter_tasks", scope = "blocked")
        "哪些任务待验收", "查看待验收任务" -> NavigationAction("filter_tasks", scope = "review")
        "看看进行中的任务", "进行中的任务" -> NavigationAction("filter_tasks", scope = "active")
        else -> null
    }
}
