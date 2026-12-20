package org.agentteams.mobile.core

import kotlinx.serialization.json.*

private fun JsonElement?.record(): JsonObject? = when {
    this is JsonObject -> this
    this is JsonPrimitive && isString && content.trimStart().startsWith("{") ->
        runCatching { json.parseToJsonElement(content) as? JsonObject }.getOrNull()
    else -> null
}

private val successes = setOf("succeeded", "success", "completed")
private val failures = setOf("failed", "error")
private val commandTools = setOf("execute_command", "executecommand", "execute_shell_command", "bash", "exec", "shell", "exec_command", "terminal")
private val subagentTools = setOf("spawn_agent", "send_input", "resume_agent", "wait_agent", "close_agent", "subagent")
internal val JsonObject.toolFinished get() = text("status") in successes || text("status") in failures

private val taskActions = mapOf(
    "get" to "获取任务上下文", "create" to "创建任务", "plan" to "制定执行计划", "amend" to "更新执行要求",
    "begin" to "开始执行任务", "submit" to "提交任务结果", "accept" to "验收任务结果", "reject" to "退回任务结果",
    "complete" to "完结主任务", "cancel" to "取消任务", "files_list" to "查看产物列表", "files_read" to "读取产物内容",
    "files_get" to "下载产物到工作区", "files_put" to "发布任务产物",
)

data class SubagentRow(val key: String, val indices: MutableList<Int>, var name: String = "", var avatar: Int = 0,
                       var task: String = "", var status: String = "")

private fun ToolStep.children(): List<JsonObject> {
    (data["subagents"] as? JsonArray)?.let { return it.filterIsInstance<JsonObject>() }
    if ((data.text("subagent_action") ?: name) !in subagentTools) return emptyList()
    val agents = data.obj("result")?.get("agents") as? JsonArray
    if (!agents.isNullOrEmpty()) return agents.filterIsInstance<JsonObject>()
    val label = target ?: return emptyList()
    return listOf(buildJsonObject {
        put("name", label.substringBefore(" · ", ""))
        put("task", label.substringAfter(" · "))
    })
}

fun subagentRows(calls: List<ToolStep?>): List<SubagentRow> {
    val rows = mutableListOf<SubagentRow>()
    val groups = mutableMapOf<String,SubagentRow>()
    val avatars = mutableMapOf<String,Int>()
    calls.forEachIndexed { index, call ->
        val children = call?.children().orEmpty()
        if (children.isEmpty()) rows.add(SubagentRow("step-$index", mutableListOf(index)))
        children.forEachIndexed { offset, child ->
            val name = child.text("name").orEmpty()
            val id = child.text("id").orEmpty().ifBlank { name.ifBlank { "anonymous-$index-$offset" } }
            val row = groups.getOrPut(id) {
                SubagentRow("child-$id", mutableListOf()).also { rows.add(it) }
            }
            if (name.isNotBlank()) row.name = name
            if (row.indices.lastOrNull() != index) row.indices.add(index)
            if (row.task.isEmpty()) row.task = child.text("task").orEmpty()
            row.status = when (child.text("status")) {
                "creating", "pendingInit" -> "创建中"
                "created" -> "已创建"
                "running" -> "工作中"
                "completed" -> "已完成"
                "errored", "failed" -> "失败"
                "stopped", "interrupted" -> "已停止"
                "shutdown" -> "已关闭"
                null -> if (call?.failed == true) "失败" else if (call?.running == true) "创建中" else "已创建"
                else -> "结果未确认"
            }
        }
    }
    // A later wait event may be the first one to include the child's name.
    groups.values.forEachIndexed { index, row ->
        if (row.name.isEmpty()) row.name = "子智能体 ${index + 1}"
        row.avatar = 1 + avatars.getOrPut(row.name) {
            var value = row.name.encodeToByteArray().fold(0) { n, b -> (31 * n + (b.toInt() and 255)) % 6 }
            if (avatars.size < 6) while (value in avatars.values) value = (value + 1) % 6
            value
        }
    }
    return rows
}

fun processCounts(rows: List<SubagentRow>, steps: Int, tools: Int, live: Boolean): String {
    val total = rows.count { it.name.isNotEmpty() }
    val working = if (live) rows.count { it.status == "工作中" || it.status == "创建中" } else 0
    return buildList {
        add("$steps 步")
        if (tools > 0) add("$tools 次工具")
        if (working > 0) add("$working 个子智能体工作中")
        else if (total > 0) add("$total 个子智能体")
    }.joinToString(" · ")
}

enum class ToolProduct { BOT, GITHUB, A2A, HARNESS, MCP }

class ToolStep(val data: JsonObject) {
    val name = data.text("tool_name").orEmpty()
    val arguments = data["arguments"] ?: data["args"]
    private val args = arguments.record()
    val tool = data.text("subagent_action")?.takeIf { it in subagentTools }
        ?: name.lowercase().replace('-', '_').replace(' ', '_')
    val isCommand = tool in commandTools
    private val task = tool == "teamharness.task" || tool == "mcp__teamharness__task"
    private val artifact = tool == "teamharness.artifact" || tool == "mcp__teamharness__artifact"
    private val message = tool == "teamharness.message" || tool == "mcp__teamharness__message"
    private val harness = task || artifact || message
    private val subagent = tool in subagentTools
    val shortName = name.takeUnless { harness || subagent || tool == "context_compaction" || it.isBlank() }
    private val taskAction = args?.text("action")
    private val mcp = tool.startsWith("mcp__")
    private val source = if (mcp) tool.drop(5).substringBeforeLast("__","") else tool.substringBeforeLast(".","")
    private val operation = if (mcp) tool.substringAfterLast("__") else tool.substringAfterLast(".")
    val product = when {
        subagent -> ToolProduct.BOT
        source == "github" || source == "release_github" || (source.startsWith("github_") && source.length > 7) -> ToolProduct.GITHUB
        source == "a2a" || tool in setOf("a2a_discover","a2a_invoke","teamharness.a2a","mcp__teamharness__a2a") -> ToolProduct.A2A
        source == "teamharness" -> ToolProduct.HARNESS
        mcp && source.isNotBlank() -> ToolProduct.MCP
        else -> null
    }
    private val github = if (product == ToolProduct.GITHUB) operation else ""
    val action = when (tool) {
        "context_compaction" -> "优化上下文"
        "read", "read_file", "readfile" -> "读取文件"
        "write", "write_file", "writefile" -> "写入文件"
        "edit", "edit_file", "editfile" -> "修改文件"
        "apply_patch", "applypatch", "patch" -> "应用补丁"
        "web_search", "websearch" -> "网页搜索"
        "grep", "search", "search_files" -> "搜索"
        in commandTools -> "运行命令"
        "list_directory", "listdirectory" -> "列出目录"
        "task", "delegate" -> "派发任务"
        "spawn_agent" -> "创建子智能体"
        "send_input" -> "向子智能体发送消息"
        "resume_agent" -> "恢复子智能体"
        "wait_agent" -> "等待子智能体"
        "close_agent" -> "关闭子智能体"
        "subagent" -> "子智能体操作"
        else -> when {
            product == ToolProduct.A2A -> when (if (operation == "a2a") taskAction else operation) {
                "discover", "a2a_discover" -> "发现智能体"
                "invoke", "a2a_invoke" -> "调用智能体"
                else -> operation
            }
            task -> taskActions[taskAction] ?: "任务操作"
            artifact && taskAction == "publish_file" -> "发布产物"
            message && taskAction == "send" -> "发送消息"
            github == "get_file_contents" -> if (args?.text("path") in setOf(".", "/")) "列出目录" else "读取文件"
            github == "push_files" -> "批量写入文件"
            github == "create_or_update_file" -> "写入文件"
            github == "search_code" -> "搜索代码"
            github == "search_pull_requests" -> "搜索拉取请求"
            tool.startsWith("mcp__") || '.' in tool -> "外部工具"
            else -> "工具调用"
        }
    }
    val target = when {
        isCommand -> (args?.text("command") ?: args?.text("value") ?: (arguments as? JsonPrimitive)
            ?.takeIf { it.isString && args == null }?.content)?.take(512)?.lineSequence()?.firstOrNull { it.isNotBlank() }
        product == ToolProduct.GITHUB && operation in setOf("issue_read","get_issue","pull_request_read","get_pull_request") ->
            listOf("pull_number","pullNumber","issue_number","issueNumber").firstNotNullOfOrNull {
                (args?.get(it) as? JsonPrimitive)?.longOrNull?.takeIf { number -> number > 0 }?.let { number -> "#$number" }
            } ?: args?.text("path")
        product == ToolProduct.A2A -> (args?.text("target") ?: args?.text("agent_name") ?: args?.text("agent"))
            ?.lineSequence()?.firstOrNull()?.take(120)
        subagent -> (data.text("subagent_target") ?: args?.text("target"))?.substringBefore('\n')?.takeIf(String::isNotBlank)
        task && taskAction !in setOf("files_list", "files_read", "files_get", "files_put") -> args?.text("title") ?: args?.text("taskId")
        harness -> null
        else -> listOf("title", "filePath", "file_path", "path", "file", "query", "command", "value")
            .firstNotNullOfOrNull { args?.text(it)?.trim()?.takeIf(String::isNotBlank) }?.substringBefore('\n')
    }

    private val result = data["result"].record()
    private val envelope = if (result?.get("truncated") == JsonPrimitive(false)) result["preview"].record() ?: result else result
    private val text = (envelope?.get("content") as? JsonArray)?.filterIsInstance<JsonObject>()
        ?.firstOrNull { it.text("type") == "text" }?.text("text")
    private val receipt = if (harness) envelope?.get("structuredContent").record() ?: text?.let { JsonPrimitive(it).record() } ?: envelope else null
    private val status = data.text("status")
    val failed = status in failures || result?.get("isError") == JsonPrimitive(true) ||
        envelope?.get("isError") == JsonPrimitive(true) || receipt?.get("ok") == JsonPrimitive(false)
    val running = !failed && status in setOf("running", "pending", "in_progress")
    fun statusLabel(active: Boolean) = when {
        failed -> "失败"
        status in successes -> "已完成"
        active && running -> "进行中"
        else -> "结果未确认"
    }
    val lineTitle = when {
        isCommand -> if (failed) action else target ?: action
        product == ToolProduct.A2A -> "A2A · " + listOfNotNull(action, target).joinToString(" ")
        product == ToolProduct.MCP -> listOfNotNull("MCP", operation, target).joinToString(" · ")
        product == ToolProduct.GITHUB -> "GitHub · " + listOfNotNull(
            if (action == "外部工具") operation else action, target
        ).joinToString(" ")
        else -> listOfNotNull(action, target ?: shortName).joinToString(" · ")
    }
    val startedAt = (data["started_at"] as? JsonPrimitive)?.longOrNull
    val finishedAt = (data["finished_at"] as? JsonPrimitive)?.longOrNull
    val timingEstimated = data["timing_estimated"] == JsonPrimitive(true)
    val durationMs = if (startedAt != null && finishedAt != null && startedAt >= 0 && finishedAt > startedAt)
        finishedAt - startedAt else null
    val durationLabel = durationMs?.let {
        val label = if (it < 100) "${it}ms" else "%.1fs".format(java.util.Locale.ROOT, it / 1000.0)
        if (timingEstimated) "≈$label" else label
    }
    private fun resultLabel(): String? {
        if (failed) return null
        if (result?.get("truncated") == JsonPrimitive(true)) return "结果已截断，展开查看片段"
        if (github == "push_files" || github == "create_branch") {
            val ref = text?.let { JsonPrimitive(it).record() }?.text("ref")
            if (ref != null && ref.startsWith("refs/heads/")) return "分支 · " + ref.removePrefix("refs/heads/")
        }
        if (github == "search_code" || github == "search_pull_requests") {
            val response = text?.let { JsonPrimitive(it).record() } ?: return null
            val count = (response["total_count"] as? JsonPrimitive)?.longOrNull ?: return null
            return "找到 $count 项" + if (response["incomplete_results"] == JsonPrimitive(true)) "，结果不完整" else ""
        }
        if (receipt == null || status !in successes) return null
        fun filename(path: String?) = path?.takeUnless { '\n' in it || '\r' in it }
            ?.substringAfterLast('/')?.substringAfterLast('\\')?.takeIf(String::isNotBlank)?.take(512)
        if (artifact && taskAction == "publish_file") {
            val file = receipt.obj("artifact")
            return filename(file?.text("filename")).takeIf {
                receipt["ok"] == JsonPrimitive(true) && file?.text("status") == "published" &&
                    file.text("eventId")?.startsWith('$') == true
            }
        }
        if (message && taskAction == "send") return "已发送到会话".takeIf {
            receipt["ok"] == JsonPrimitive(true) && receipt["dryRun"] != JsonPrimitive(true) &&
                receipt.text("messageId")?.startsWith('$') == true
        }
        val item = receipt.obj("task")
        val review = receipt.obj("review") ?: item?.obj("review")
        return when (taskAction) {
            "files_list" -> (receipt["files"] as? JsonArray)?.takeIf { receipt.text("taskId") == args?.text("taskId") && !args?.text("taskId").isNullOrBlank() }
                ?.let { "${it.size} 个文件" }
            "files_get", "files_read" -> filename(receipt.text("name")).takeIf {
                receipt.text("taskId") == args?.text("taskId") && !args?.text("taskId").isNullOrBlank()
            }
            "submit" -> when {
                item?.text("status") == "submitted" -> "已提交，待验收"
                item?.text("status") == "completed" && item.obj("handoff") != null -> "已提交并交接"
                else -> null
            }
            "accept" -> if (review?.get("accepted") == JsonPrimitive(true)) "验收通过" else null
            "reject" -> when {
                review?.get("accepted") != JsonPrimitive(false) -> null
                receipt.text("mainProjection") == "applied" && !receipt.text("replacementTaskId").isNullOrBlank() -> "待返工"
                else -> "已退回提交"
            }
            "complete" -> if (item?.text("status") == "completed") "主任务已完结" else null
            "cancel" -> if (item?.text("status") == "cancelled") "任务已取消" else null
            else -> null
        }
    }

    val summary: String? by lazy {
        resultLabel()?.let { return@lazy it }
        if (harness && !failed) return@lazy null
        val value = receipt ?: envelope
        sequenceOf(value?.text("message"), value?.obj("error")?.text("message"), value?.text("error"),
            value?.text("reason"), value?.obj("error")?.text("code"), data.text("error"), value?.text("output"),
            value?.obj("task")?.text("id"), text, data.text("result"), data.text("note"), value?.text("preview"))
            .filterNotNull().flatMap { it.lineSequence() }.map { it.trim() }.firstOrNull { it.isNotBlank() }?.take(160)
    }
}
