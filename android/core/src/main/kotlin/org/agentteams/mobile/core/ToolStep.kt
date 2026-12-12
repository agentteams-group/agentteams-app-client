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
internal val JsonObject.toolFinished get() = text("status") in successes || text("status") in failures

private val taskActions = mapOf(
    "get" to "获取任务上下文", "create" to "创建任务", "plan" to "制定执行计划", "amend" to "更新执行要求",
    "begin" to "开始执行任务", "submit" to "提交任务结果", "accept" to "验收任务结果", "reject" to "退回任务结果",
    "complete" to "完结主任务", "cancel" to "取消任务", "files_list" to "查看产物列表", "files_read" to "读取产物内容",
    "files_get" to "下载产物到工作区", "files_put" to "发布任务产物",
)

class ToolStep(val data: JsonObject) {
    val name = data.text("tool_name").orEmpty()
    private val tool = name.lowercase().replace('-', '_').replace(' ', '_')
    private val task = tool == "teamharness.task" || tool == "mcp__teamharness__task"
    val arguments = data["arguments"] ?: data["args"]
    private val args = arguments.record()
    val action = when (tool) {
        "read", "read_file" -> "读取文件"
        "write", "write_file", "edit" -> "写入文件"
        "apply_patch", "applypatch" -> "应用补丁"
        "web_search", "websearch" -> "网页搜索"
        "grep", "search" -> "搜索"
        "execute_command", "executecommand", "execute_shell_command", "bash", "exec", "shell" -> "终端"
        "list_directory", "listdirectory" -> "列出目录"
        "task", "delegate" -> "派发任务"
        else -> when {
            task -> taskActions[args?.text("action")] ?: "任务操作"
            tool.startsWith("mcp__") || '.' in tool -> "外部工具"
            else -> "工具调用"
        }
    }
    val target = listOf("title", "filePath", "path", "file", "query", "command", "value")
        .firstNotNullOfOrNull { args?.text(it)?.trim()?.takeIf(String::isNotBlank) }?.substringBefore('\n')

    private val result = data["result"].record()
    private val envelope = if (result?.get("truncated") == JsonPrimitive(false)) result["preview"].record() ?: result else result
    private val text = (envelope?.get("content") as? JsonArray)?.filterIsInstance<JsonObject>()
        ?.firstOrNull { it.text("type") == "text" }?.text("text")
    private val receipt = if (task) envelope?.get("structuredContent").record() ?: text?.let { JsonPrimitive(it).record() } ?: envelope else null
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
    val durationMs: Long? get() {
        val start = (data["started_at"] as? JsonPrimitive)?.longOrNull ?: return null
        val end = (data["finished_at"] as? JsonPrimitive)?.longOrNull ?: return null
        return (end - start).takeIf { it >= 0 }
    }
    val summary: String? by lazy {
        val value = receipt ?: envelope
        sequenceOf(value?.text("message"), value?.obj("error")?.text("message"), value?.text("error"),
            value?.text("reason"), value?.obj("error")?.text("code"), data.text("error"), value?.text("output"),
            value?.obj("task")?.text("id"), text, data.text("result"), data.text("note"), value?.text("preview"))
            .filterNotNull().flatMap { it.lineSequence() }.map { it.trim() }.firstOrNull { it.isNotBlank() }?.take(160)
    }
}
