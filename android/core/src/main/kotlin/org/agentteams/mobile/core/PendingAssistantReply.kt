package org.agentteams.mobile.core

fun ChatRoom.awaitingAssistantReply(messages: List<ChatMessage>, user: String, agents: Set<String>): ChatMessage? {
    val index = messages.indexOfLast { it.sender == user }
    val outgoing = messages.getOrNull(index) ?: return null
    if (outgoing.content.text("msgtype") != "m.text" || outgoing.content["com.agentteams.answer"] != null) return null
    val acknowledged = readMembers(outgoing, agents).filter { it.read && it.id in agents }.mapTo(mutableSetOf(), ReadMember::id)
    if (events[outgoing.id]?.content?.obj(READ_AUDIENCE) == null) {
        timeline.sessionReceipts[outgoing.revisionId].orEmpty()
            .filter { it.sender in agents && it.content.text("status") == "read" }
            .mapTo(acknowledged, MatrixEvent::sender)
    }
    if (acknowledged.isEmpty()) return null
    val started = messages.drop(index + 1).any {
        it.sender in acknowledged && it.threadId == outgoing.threadId && (it.replyId == null || it.replyId == outgoing.id) &&
            (it.executionNotice != null || it.stopped || it.runId != null || it.blocks.isNotEmpty() ||
                it.content.text("msgtype") == "m.text" && it.body.isNotEmpty())
    }
    if (started) return null
    // The displayed process can absorb or hide its execution notices.
    val received = this.messages.any {
        val run = it.executionNotice?.text("run_id") ?: return@any false
        it.sender in acknowledged && (run == outgoing.id || run == outgoing.revisionId)
    }
    return outgoing.takeUnless { received }
}

val ChatMessage.assistantWaitDeadline get() = timestamp + 30_000
