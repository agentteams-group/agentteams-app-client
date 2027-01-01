package org.agentteams.mobile.core

import kotlinx.serialization.json.*

const val GROUP_CONTROL_EVENT = "com.agentteams.group_control"

data class ChatExecution(
    val runId: String, val agentId: String, val status: String,
    val group: Boolean = false, val steer: Boolean = true, val stop: Boolean = true, val media: Boolean = false,
    val messageRunId: String? = null, val startedAt: Long = 0,
) {
    fun canRelease(queued: ChatExecution, lastReleased: String?) =
        status == "completed" && runId != lastReleased && agentId == queued.agentId && group == queued.group &&
            (runId == queued.runId || startedAt > queued.startedAt)

    fun appliesTo(message: ChatMessage): Boolean {
        if (agentId != message.sender || message.stopped || message.ended) return false
        if (messageRunId != null) return message.runId == messageRunId || message.containsEvent(messageRunId)
        return !group && (message.replyId?.let { it == runId } ?: (message.timestamp >= startedAt))
    }

    fun control(action: String, transaction: String = ""): JsonObject = buildJsonObject {
        require((action == "steer" && steer) || (action == "stop" && stop))
        if (group) putJsonObject(GROUP_CONTROL_EVENT) {
            put("version", 1)
            put("action", action)
            put("transaction_id", transaction.replace("-", ""))
            putJsonArray("targets") { addJsonObject { put("run_id", runId); put("agent_id", agentId) } }
        } else putJsonObject("com.agentteams.control") {
            put("action", action); put("run_id", runId); put("agent_id", agentId)
        }
    }
}

fun ChatExecution?.supplementFor(text: String, hasAttachment: Boolean, editing: Boolean): ChatExecution? =
    this?.takeIf { it.status == "running" && it.steer && !editing && !text.trimStart().startsWith("/") &&
        (!hasAttachment || it.media) }

fun messageRelations(reply: String?, thread: String?): JsonObject = buildJsonObject {
    if (reply != null || thread != null) putJsonObject("m.relates_to") {
        thread?.let { put("rel_type", "m.thread"); put("event_id", it) }
        putJsonObject("m.in_reply_to") { put("event_id", reply ?: thread) }
    }
}

// Only a retry with the same control, recipient and relations may reuse a Matrix transaction.
fun JsonObject?.draftRoute(target: String, reply: String?, thread: String?, edit: String?, file: String?) =
    listOf(target, reply, thread, edit, file, this?.toString())

data class RejectedSupplement(val reason: String?, val replyId: String?, val target: String?, val text: String)

fun ChatRoom.rejectedSupplement(id: String, user: String, agents: Set<String>): RejectedSupplement? {
    val request = events[id]?.takeIf { it.sender == user && it.groupSteer }?.content ?: return null
    val ack = groupAck(id, agents)?.takeIf { it.content.text("status") == "rejected" } ?: return null
    // The execution control ID can differ from the Harness message run ID.
    val reply = messages.lastOrNull { message ->
        message.sender == ack.sender && message.replyId == id &&
            message.content.obj("org.agentteams.run")?.text("supplement_event_id") == id &&
            !message.streaming && message.isAnswerText
    }
    val target = ack.sender.takeIf { (request["targets"] as? JsonArray)?.size == 1 && it in members }
    val mentioned = (request.obj("m.mentions")?.get("user_ids") as? JsonArray)?.singleOrNull()
    val text = request.text("body").orEmpty()
    val draft = if (mentioned == JsonPrimitive(target) && target != null) text.removePrefix("${target.substringBefore(':')} ") else text
    return RejectedSupplement(ack.content.text("reason"), reply?.id, target, draft)
}

data class PendingDecision(val label: String, val expiresAt: Long?)

fun ChatExecution.pendingDecisions(roomId: String, messages: List<ChatMessage>, user: String, submitted: Set<String>): List<PendingDecision> {
    if (status != "running") return emptyList()
    val pending = mutableListOf<PendingDecision>()
    var lastReceipt = Long.MIN_VALUE
    var progress = Long.MIN_VALUE
    fun settled(matches: (ChatMessage) -> String?): Boolean {
        val receipt = messages.lastOrNull { matches(it) != null } ?: return false
        lastReceipt = maxOf(lastReceipt, receipt.editedAt ?: receipt.timestamp)
        return true
    }
    for (message in messages) {
        if (!appliesTo(message)) continue
        if (message.blocks.any { it.text("type") in setOf("tool_call", "thinking", "text", "error", "end") } ||
            (message.streaming && message.runId != null)) {
            progress = maxOf(progress, message.editedAt ?: message.timestamp)
        }
        Approval.parse(message, roomId)?.let { request ->
            if (!settled(request::receiptStatus)) {
                val sent = request.id in submitted || request.sentBy(user, messages)
                pending += PendingDecision(if (sent) "等待回执" else "等待审批", request.expiresAt)
            }
        }
        for (request in QuestionRequest.parse(message, roomId)) {
            if (settled(request::receiptStatus)) continue
            val sent = request.id in submitted || request.sentBy(user, messages)
            pending += PendingDecision(if (sent) "等待回执" else "等待答复", request.expiresAt)
        }
    }
    // A receipt settles the card. Only subsequent Agent output confirms the turn continued.
    if (pending.isEmpty() && lastReceipt > progress) pending += PendingDecision("等待执行更新", null)
    return pending
}

fun ChatRoom.groupExecution(user: String, agents: Set<String>, target: String, queued: ChatExecution? = null): ChatExecution? {
    if (user !in members || target !in agents || target !in members) return null
    val ended = mutableMapOf<String, String>()
    var latest: ChatExecution? = null
    var recovered: ChatExecution? = null
    for (message in timeline.executions) {
        if (message.sender != target) continue
        val data = message.executionNotice ?: continue
        val id = data.text("run_id")?.takeIf { it.isNotBlank() } ?: continue
        if (data.text("message_run_id").isNullOrBlank() || JsonPrimitive(user) !in (data["controllers"] as? JsonArray).orEmpty()) continue
        val caps = (data["capabilities"] as? JsonArray).orEmpty()
        val steer = JsonPrimitive("group_steer") in caps
        val stop = JsonPrimitive("group_stop") in caps
        if (!steer && !stop) continue
        // A limited sync can contain the completion but omit the start seen at enqueue time.
        if (queued != null && queued.group && queued.agentId == target && queued.runId == id &&
            queued.messageRunId == data.text("message_run_id") && message.timestamp >= queued.startedAt &&
            data.text("status") == "completed") recovered = queued.copy(status = "completed")
        when (val status = data.text("status")) {
            "running" -> latest = ChatExecution(id, target, "running", true, steer, stop, JsonPrimitive("group_steer_media") in caps,
                messageRunId = data.text("message_run_id"), startedAt = message.timestamp)
            "stopping" -> ended.putIfAbsent(id, status)
            "stopped", "failed", "completed", "unavailable" -> ended[id] = status
        }
    }
    return latest?.let { it.copy(status = ended[it.runId] ?: it.status) }
        ?: recovered?.takeIf { ended[it.runId] == "completed" }
}

private fun thoughtInterval(steps: List<JsonObject>, timestamp: Long): Long? {
    fun JsonObject.fields() = obj("payload") ?: this
    val last = steps.lastOrNull()?.takeIf { it.text("type") == "tool_call" }?.fields() ?: return null
    val start = (last["started_at"] as? JsonPrimitive)?.longOrNull ?: return null
    val end = (last["finished_at"] as? JsonPrimitive)?.longOrNull ?: return null
    if (start <= 0 || end <= start || timestamp <= end) return null
    for (prior in steps.subList(0, steps.lastIndex)) {
        if (prior.text("type") != "tool_call") continue
        val fields = prior.fields()
        if (((fields["finished_at"] as? JsonPrimitive)?.longOrNull ?: 0) > start ||
            fields.text("status") in setOf("running","in_progress","pending")) return null
    }
    return timestamp - end
}

private fun collapseSteps(group: List<ChatMessage>): ChatMessage {
    val first = group.first()
    val steps = mutableListOf<JsonObject>()
    val calls = mutableMapOf<String, Int>()
    for (message in group) for (block in message.blocks) {
        val data = block.obj("payload") ?: block
        val id = data.text("tool_call_id")?.takeIf { it.isNotBlank() && block.text("type") == "tool_call" }
        val index = calls[id]
        if (index == null) {
            if (id != null) calls[id] = steps.size
            val gap = if (block.text("type") == "thinking" && message.blocks.size == 1 && data["started_at"] == null)
                thoughtInterval(steps, message.timestamp) else null
            steps += if (gap == null) block else JsonObject(block + ("step_interval_ms" to JsonPrimitive(gap)))
        } else {
            val prior = steps[index].obj("payload") ?: steps[index]
            if (prior.toolFinished && !data.toolFinished) continue
            steps[index] = buildJsonObject {
                put("type", "tool_call")
                put("payload", JsonObject(prior + data))
            }
        }
    }
    if (group.size == 1 && steps.size == first.blocks.size) return first
    val run = first.content.obj("org.agentteams.run") ?: return first
    val combined = JsonObject(run + ("blocks" to JsonArray(steps)))
    return first.copy(content = JsonObject(first.content + ("org.agentteams.run" to combined)),
        revisionId = group.last().revisionId, sourceIds = group.flatMap { it.sourceIds + it.id + it.revisionId }.toSet())
}

fun turnSeconds(rows: List<ChatMessage>, originals: List<ChatMessage>, agents: Set<String>): Map<String, Long> {
    val starts = mutableMapOf<Triple<String, String, String?>, Long>()
    val elapsed = mutableMapOf<String, Long>()
    fun ChatMessage.key() = runId?.takeIf { it.isNotBlank() && sender in agents }?.let { Triple(sender, it, threadId) }
    for (row in originals) {
        if (row.content["org.agentteams.answer_preview"] == JsonPrimitive(true) && row.timestamp > 0)
            starts.putIfAbsent(row.key() ?: continue, row.timestamp)
    }
    for (row in rows) {
        val key = row.key() ?: continue
        row.runProcess?.timestamp?.takeIf { it > 0 }?.let { start ->
            starts[key] = minOf(starts[key] ?: Long.MAX_VALUE, start)
        }
        if (row.blocks.isNotEmpty() && row.blocks.all { it.text("type") in setOf("thinking", "tool_call") }) {
            if (row.timestamp > 0) starts[key] = minOf(starts[key] ?: Long.MAX_VALUE, row.timestamp)
            continue
        }
        val start = starts[key] ?: continue
        val end = row.editedAt ?: row.timestamp
        if (end > start && row.isAnswerText && !row.streaming && !row.stopped && row.executionNotice == null &&
            row.content.text("msgtype") == "m.text" && "org.agentteams.approval" !in row.content) {
            elapsed[row.id] = (end - start) / 1000
            starts.remove(key)
        }
    }
    return elapsed
}

private val placeholderBody = Regex("处理中[.。…]*")

private val ChatMessage.processMarker: Boolean
    get() = content["org.agentteams.progress_only"] == JsonPrimitive(true) && content.text("msgtype") == "m.notice" &&
        blocks.isEmpty() && !hasFile && (placeholderBody.matches(body.trim()) ||
            (editedAt != null && runId?.startsWith("qwenpaw:") == true && body == "已完成"))

private val ChatMessage.isAnswerText: Boolean
    get() {
        val flag = JsonPrimitive(true)
        return content.obj("org.agentteams.run")?.get("supplement_ack") != flag &&
            (content["org.agentteams.progress_only"] != flag || blocks.any { it.text("type") == "text" }) &&
            content["org.agentteams.answer_preview"] != flag && body.isNotBlank() &&
            blocks.none { it.text("type") != "text" }
    }

private val ChatMessage.qwenAnswer: Boolean
    get() = replacesQwenPlaceholder && isAnswerText && content.text("msgtype") == "m.text" &&
        !hasFile && !streaming && !stopped && executionNotice == null && "org.agentteams.approval" !in content

private fun List<ChatMessage>.liveAnswer(): ChatMessage {
    val latest = last()
    fun ChatMessage.segment() = content["org.agentteams.answer_segment"] == JsonPrimitive(true)
    val segments = filter { it.segment() }
    if (segments.size == 1) return latest
    val text = buildString {
        for (part in segments) {
            if (part.body.isEmpty()) continue
            if (isNotEmpty()) {
                while (isNotEmpty() && last() in "\r\n") deleteCharAt(lastIndex)
                append('\n')
            }
            append(part.body.trimStart('\r', '\n'))
        }
    }.trim('\r', '\n')
    val run = latest.content.obj("org.agentteams.run") ?: return latest
    val blocks = buildJsonArray { addJsonObject { put("type", "text"); put("text", text) } }
    return latest.copy(body = text, content = JsonObject(latest.content +
        ("org.agentteams.run" to JsonObject(run + ("blocks" to blocks)))))
}

val JsonObject.runEndKind: String?
    get() {
        val type = text("type")
        if (type != "end" && type != "error") return null
        val kind = text("kind") ?: obj("payload")?.text("kind")
        return when (kind) {
            "completed" -> kind.takeIf { type == "end" }
            "quiet", "cancelled", "failed" -> kind
            else -> null
        }
    }

internal val ChatMessage.silentRunEnd: Boolean
    get() = when (blocks.singleOrNull()?.runEndKind) {
        "quiet", "completed" -> !hasFile
        else -> false
    }

fun JsonObject.hidesReasoningActivity(streaming: Boolean): Boolean =
    text("type") == "thinking" && (text("content")?.trim() == "推理已结束" ||
        this["activity_only"] == JsonPrimitive(true) && this["isStreaming"] != JsonPrimitive(true) && !streaming)

fun visibleTimeline(messages: List<ChatMessage>, agents: Set<String> = emptySet()): List<ChatMessage> {
    data class AnswerKey(val sender: String, val run: String?, val thread: String?, val supplement: String?)
    fun ChatMessage.answerKey() = AnswerKey(sender, runId, threadId, content.obj("org.agentteams.run")?.text("supplement_event_id"))
    val flag = JsonPrimitive(true)
    val finals = mutableMapOf<AnswerKey, ChatMessage>()
    val previews = mutableMapOf<AnswerKey, MutableList<ChatMessage>>()
    val decisions = mutableMapOf<Pair<String, String?>, String>()
    val precedingDecision = mutableMapOf<String, String>()
    for (message in messages) {
        val agent = message.sender in agents
        if (agent && (message.content.obj("org.agentteams.approval") != null ||
                message.blocks.any { it.text("type") == "confirmation" })) {
            decisions[message.sender to message.threadId] = message.id
            continue
        }
        if (message.runId.isNullOrBlank()) continue
        if (agent && message.content["org.agentteams.answer_preview"] == flag &&
            message.streaming && !message.hasFile && message.blocks.all { it.text("type") == "text" }) {
            previews.getOrPut(message.answerKey()) { mutableListOf() }.add(message)
        } else if (message.isAnswerText && !message.streaming) finals[message.answerKey()] = message
        else continue
        if (decisions.isNotEmpty()) decisions[message.sender to message.threadId]?.let { precedingDecision[message.id] = it }
    }
    val answers = mutableMapOf<String, ChatMessage>()
    val hidden = mutableSetOf<String>()
    for ((key, parts) in previews) {
        val final = finals[key]?.takeIf { it.timestamp >= parts.last().timestamp }
        // Without a durable answer or an explicit segment these can be separate outputs.
        if (final == null && parts.last().content["org.agentteams.answer_segment"] != flag) continue
        val answer = final ?: parts.liveAnswer()
        // Preserve the live slot across queue drains, but never move a resumed answer above its question.
        val first = parts.firstOrNull { precedingDecision[it.id] == precedingDecision[answer.id] }?.id
        val sources = parts.flatMap { it.sourceIds + it.id + it.revisionId }
        answers[first ?: answer.id] = answer.copy(previewId = first, sourceIds = answer.sourceIds + sources)
        for (part in parts) if (part.id != first) hidden += part.id
        if (final != null && first != null) hidden += final.id
    }
    val folded = mutableMapOf<String, MutableSet<String>>()
    val display = mutableListOf<ChatMessage>()
    val steps = mutableListOf<ChatMessage>()
    fun flush() {
        if (steps.isEmpty()) return
        val row = collapseSteps(steps)
        val previous = display.lastOrNull()
        if (previous != null && previous.sender in agents && !row.runId.isNullOrBlank() &&
            previous.answerKey() == row.answerKey() && (previous.processMarker || previous.qwenAnswer)) {
            // QwenPaw edits the placeholder into the answer in place, before its steps in timeline order.
            val sources = row.sourceIds + row.id + row.revisionId + previous.id + previous.sourceIds
            display[display.lastIndex] = if (previous.qwenAnswer) {
                previous.copy(runProcess = row.copy(previewId = previous.id), sourceIds = sources, completed = true, ended = true)
            } else row.copy(sourceIds = sources, previewId = previous.id)
        } else display += row
        steps.clear()
    }
    val stops = mutableMapOf<Pair<String, String>, ChatMessage>()
    val ended = mutableSetOf<Pair<String, String>>()
    val endKinds = mutableMapOf<AnswerKey, String>()
    val endMarkers = mutableMapOf<AnswerKey, ChatMessage>()
    val terminalMessages = mutableMapOf<String, MutableSet<String>>()
    for (event in messages) {
        if (event.id in hidden) continue
        val message = answers[event.id] ?: event
        if (message.sender in agents && message.content["org.agentteams.progress_only"] == flag &&
            message.blocks.isNotEmpty() && message.blocks.all { it.hidesReasoningActivity(message.streaming) }) continue
        val execution = message.executionNotice
        val preview = message.content["org.agentteams.answer_preview"] == flag
        val ending = message.blocks.lastOrNull()?.runEndKind
        val agentEnd = message.sender in agents && ending != null && !message.runId.isNullOrBlank()
        if (agentEnd) {
            ended += message.sender to message.runId
            endKinds[message.answerKey()] = ending
        }
        if (message.silentRunEnd || (agentEnd && ending == "cancelled" && message.blocks.size == 1 && !message.hasFile)) {
            if (agentEnd) endMarkers[message.answerKey()] = message
            continue
        }
        if (message.sender in agents) {
            if (execution != null && execution.text("status") in setOf("completed", "stopped", "failed", "unavailable")) {
                val run = execution.text("message_run_id")?.takeIf(String::isNotBlank)
                if (run != null) ended += message.sender to run
                // As in appliesTo, a group run may identify the output by its Matrix event ID.
                val targets = terminalMessages.getOrPut(message.sender) { mutableSetOf() }
                if (run != null) targets += run
                execution.text("message_id")?.takeIf(String::isNotBlank)?.let { targets += it }
            }
        }
        if (execution != null && message.sender in agents &&
            execution.text("status") in setOf("running", "stopping", "completed", "failed", "unavailable")) continue
        if (execution?.text("status") == "stopped" && message.sender in agents) {
            val id = execution.text("run_id") ?: continue
            stops.putIfAbsent(message.sender to id, message)
            continue
        }
        if (preview && message.previewId == null) {
            val final = finals[message.answerKey()]
            if (final != null) {
                // Queued replies and search hits may point to a preview or one of its edits.
                folded.getOrPut(final.id) { mutableSetOf() }.addAll(message.sourceIds + message.id + message.revisionId)
                continue
            }
        }
        val previous = steps.lastOrNull()
        val progress = message.runId != null && !message.hasFile && message.blocks.isNotEmpty() &&
            message.blocks.all { it.text("type") == "tool_call" || it.text("type") == "thinking" }
        if (!progress) {
            flush()
            display += message
            continue
        }
        // QwenPaw threads thinking under its placeholder but posts tool calls in the room.
        val root = display.lastOrNull()
        val step = if (root != null && root.id == message.threadId && root.threadId == null &&
            root.sender in agents && (root.processMarker || root.qwenAnswer) && root.runId?.startsWith("qwenpaw:") == true &&
            root.answerKey() == message.answerKey().copy(thread = null) &&
            (previous == null || previous.answerKey() == root.answerKey())) {
            message.copy(id = root.id, relation = null, sourceIds = message.sourceIds + message.id)
        } else message
        if (previous != null && previous.answerKey() != step.answerKey()) flush()
        steps += step
    }
    flush()
    if (folded.isNotEmpty()) display.forEachIndexed { index, item ->
        folded[item.id]?.let { display[index] = item.copy(sourceIds = item.sourceIds + it) }
    }
    for (ack in stops.values) {
        val data = ack.executionNotice ?: continue
        val target = data.text("message_id") ?: data.text("message_run_id")
        val index = display.indexOfLast { target != null && it.sender == ack.sender && (it.containsEvent(target) || it.runId == target) }
        if (index >= 0) {
            display[index].runId?.let { ended += ack.sender to it }
            display[index] = display[index].copy(stopped = true)
        } else if (data.text("message_run_id") == null) {
            val next = display.indexOfFirst { it.timestamp > ack.timestamp }
            display.add(if (next < 0) display.size else next, ack.copy(body = "已停止", stopped = true))
        }
    }
    if (stops.isNotEmpty()) display.removeAll { item ->
        val control = item.content.obj("com.agentteams.control") ?: return@removeAll false
        val agent = control.text("agent_id") ?: return@removeAll false
        val run = control.text("run_id") ?: return@removeAll false
        val ack = stops[agent to run] ?: return@removeAll false
        control.text("action") == "stop" && item.timestamp <= ack.timestamp
    }
    // End all live segments, but attach the marker and stop label only to the last output.
    if (ended.isNotEmpty() || terminalMessages.isNotEmpty()) for (index in display.indices.reversed()) {
        val item = display[index]
        val targets = terminalMessages[item.sender]
        val matched = targets != null && (item.id in targets || item.revisionId in targets || item.sourceIds.any { it in targets })
        if (!matched && item.sender to item.runId !in ended) continue
        val key = item.answerKey()
        val marker = endMarkers.remove(key)
        display[index] = item.copy(ended = true, completed = endKinds[key] == "completed",
            stopped = item.stopped || (marker != null && endKinds[key] == "cancelled"),
            sourceIds = if (marker == null) item.sourceIds else item.sourceIds + marker.sourceIds + marker.id + marker.revisionId)
    }
    for ((key, marker) in endMarkers) {
        if (endKinds[key] != "cancelled") continue
        val next = display.indexOfFirst { it.timestamp > marker.timestamp }
        display.add(if (next < 0) display.size else next, marker.copy(body = "已停止", stopped = true, ended = true))
    }
    val liveAnswers = mutableMapOf<AnswerKey, Int>()
    val processes = mutableMapOf<AnswerKey, MutableList<ChatMessage>>()
    val joined = mutableSetOf<String>()
    display.forEachIndexed { index, item ->
        if (item.sender !in agents || item.runId.isNullOrBlank()) return@forEachIndexed
        val key = item.answerKey()
        if (item.content["org.agentteams.progress_only"] == flag && item.blocks.isNotEmpty() &&
            item.blocks.all { it.text("type") in setOf("tool_call", "thinking") } && !item.hasFile) {
            processes.getOrPut(key) { mutableListOf() }.add(item)
            return@forEachIndexed
        }
        // A durable answer can occupy the earlier preview slot before its own steps.
        val live = item.content["org.agentteams.answer_segment"] == flag &&
            item.content["org.agentteams.answer_preview"] == flag && item.blocks.all { it.text("type") == "text" }
        if ((live || (item.previewId != null && item.isAnswerText)) && !item.hasFile &&
            item.executionNotice == null && "org.agentteams.approval" !in item.content) {
            liveAnswers[key] = index
            return@forEachIndexed
        }
        val previous = processes.remove(key) ?: return@forEachIndexed
        val txn = item.content.text("org.agentteams.reply_txn").orEmpty()
        if ((!txn.startsWith("task-reply:") && !txn.startsWith("matrix-reply:")) ||
            !item.isAnswerText || item.streaming || item.stopped || item.hasFile || item.executionNotice != null ||
            item.content.text("msgtype") != "m.text" || "org.agentteams.approval" in item.content) return@forEachIndexed
        val process = collapseSteps(previous)
        display[index] = item.copy(runProcess = process, previewId = item.previewId ?: process.id,
            sourceIds = item.sourceIds + process.sourceIds + process.id + process.revisionId)
        joined.addAll(previous.map { it.id })
    }
    // A live text segment can precede, follow or interrupt the same run's tools.
    for ((key, index) in liveAnswers) {
        val parts = processes.remove(key) ?: continue
        val answer = display[index]
        val process = collapseSteps(parts)
        display[index] = answer.copy(runProcess = process, previewId = answer.previewId ?: process.id,
            sourceIds = answer.sourceIds + process.sourceIds + process.id + process.revisionId)
        joined.addAll(parts.map { it.id })
    }
    // Legacy QwenPaw posted a threaded file URI just before the unthreaded upload.
    val markers = mutableMapOf<Pair<String, String>, ChatMessage>()
    display.forEachIndexed { index, item ->
        if (item.sender !in agents) return@forEachIndexed
        if (item.body.startsWith("[File: file:///") && item.body.endsWith("]") && '\n' !in item.body &&
            item.runId != null && item.content.text("msgtype") == "m.text" && item.blocks.isEmpty()) {
            val encoded = item.body.dropLast(1).substringAfterLast('/')
            val name = runCatching { java.net.URLDecoder.decode(encoded.replace("+", "%2B"), "UTF-8") }.getOrNull()
            if (name != null) markers[item.sender to name] = item
        } else if (item.attachment != null) {
            val marker = markers.remove(item.sender to (item.content.text("filename") ?: item.body)) ?: return@forEachIndexed
            if (item.timestamp - marker.timestamp in 0..30_000) {
                display[index] = item.copy(sourceIds = item.sourceIds + marker.sourceIds + marker.id + marker.revisionId)
                joined.add(marker.id)
            }
        }
    }
    display.removeAll { it.id in joined }
    val lastSupplement = mutableMapOf<AnswerKey, String>()
    for (item in messages) {
        val key = item.answerKey()
        val supplement = key.supplement ?: continue
        if (item.sender in agents && key.run != null) lastSupplement[key.copy(supplement = null)] = supplement
    }
    // After a group supplement, keep a single set of tools on the last
    // progress slot. Leave all messages, decisions and other agents in order.
    if (lastSupplement.isNotEmpty()) {
        val remove = mutableSetOf<Int>()
        val groups = display.indices.groupBy { display[it].answerKey().copy(supplement = null) }
        for ((turn, indices) in groups) {
            if (lastSupplement[turn]?.startsWith("$") != true) continue
            val cards = indices.filter { i ->
                val row = display[i]
                row.runProcess != null || (row.content["org.agentteams.progress_only"] == flag && !row.hasFile &&
                    row.blocks.isNotEmpty() && row.blocks.all { it.text("type") in setOf("tool_call", "thinking") })
            }
            if (cards.size < 2) continue
            val last = cards.last()
            val target = display[last]
            val sources = cards.dropLast(1).filter { display[it].runProcess == null }
            if (sources.isEmpty()) continue
            val process = collapseSteps(sources.map { display[it] } + (target.runProcess ?: target))
            val ids = target.sourceIds + process.sourceIds + process.id + process.revisionId
            display[last] = if (target.runProcess != null) target.copy(runProcess = process, sourceIds = ids)
                else target.copy(content = JsonObject(target.content + ("org.agentteams.run" to
                    JsonObject(target.content.obj("org.agentteams.run").orEmpty() + ("blocks" to JsonArray(process.blocks))))),
                    sourceIds = ids, previewId = process.id)
            remove.addAll(sources)
        }
        for (i in remove.sortedDescending()) display.removeAt(i)
    }
    display.forEachIndexed { i, item ->
        if (item.ended || item.stopped || item.sender !in agents) return@forEachIndexed
        val key = item.answerKey()
        val group = key.copy(supplement = null)
        val latest = lastSupplement[group] ?: return@forEachIndexed
        if (key.supplement != latest && finals.keys.none { it.copy(supplement = null) == group }) {
            display[i] = item.copy(continuedToolActive = true)
        }
    }
    return foldDecisionActivity(groupAttachments(display), agents)
}

private fun groupAttachments(messages: List<ChatMessage>): List<ChatMessage> {
    val byTarget = mutableMapOf<String, MutableList<ChatMessage>>()
    for (file in messages) {
        val target = file.attachmentTarget ?: continue
        if (!file.hasFile) continue
        byTarget.getOrPut(target) { mutableListOf() }.add(file)
    }
    if (byTarget.isEmpty()) return messages
    val order = messages.withIndex().associate { it.value.id to it.index }
    val grouped = mutableSetOf<String>()
    val rows = messages.map { report ->
        if (report.hasFile || (report.body.isBlank() && report.blocks.isEmpty())) return@map report
        if (report.id !in byTarget && report.revisionId !in byTarget && report.sourceIds.none { it in byTarget }) return@map report
        val files = (report.sourceIds + report.id + report.revisionId).flatMap { byTarget[it].orEmpty() }
            .filter { it.sender == report.sender }
        if (files.isEmpty()) return@map report
        val ids = files.flatMap { it.sourceIds + it.id + it.revisionId }
        grouped.addAll(ids)
        report.copy(sourceIds = report.sourceIds + ids, relatedFiles = files.sortedBy { order[it.id] }
            .distinctBy { it.attachment?.let { url -> url to (it.content.text("filename") ?: it.body) }
                ?: it.content.obj("org.agentteams.task_artifact") })
    }
    return rows.filterNot { it.id in grouped }
}

fun JsonObject.conversationNote(body: String): String? {
    val issue = reviewIssues.singleOrNull() ?: return null
    return body.takeIf {
        it.isNotBlank() && issue.text("anchor") == it && !issue.text("owner_node").isNullOrBlank() &&
            issue.text("repro").isNullOrBlank() && text("summary").isNullOrBlank() &&
            text("project_id").isNullOrBlank() && (text("title").isNullOrBlank() || text("title") == "审查报告")
    }
}

val JsonObject.reviewIssues: List<JsonObject> get() {
    val round = (get("round") as? JsonPrimitive)?.takeUnless { it.isString }?.doubleOrNull
    if (round == null || !round.isFinite() || round < 1 ||
        text("verdict") !in setOf("pass", "revision_needed", "blocked")) return emptyList()
    return (get("issues") as? JsonArray).orEmpty().filterIsInstance<JsonObject>()
        .filter { !it.text("id").isNullOrBlank() && it.text("severity") in setOf("blocker", "suggestion") }
}

fun JsonObject.reviewDraft(event: String, selected: Set<String>): String? {
    if (selected.isEmpty()) return null
    val picked = reviewIssues.filter { it.text("id") in selected }
    if (picked.size != selected.size || picked.map { it.text("id") }.toSet() != selected) return null
    val round = get("round")
    return buildString {
        append("【修复派单 · 第 $round 轮】\n请处理以下 ${picked.size} 个审查问题（原报告事件 $event）：\n")
        picked.forEachIndexed { index, issue ->
            val severity = if (issue.text("severity") == "blocker") "阻断" else "建议"
            append("\n${index + 1}. [$severity] ${issue.text("anchor")?.ifBlank { null } ?: issue.text("id")}")
            issue.text("repro")?.takeIf { it.isNotBlank() }?.let { append("\n   复现：$it") }
            issue.text("owner_node")?.takeIf { it.isNotBlank() }?.let { append("\n   责任节点：$it") }
        }
    }
}
