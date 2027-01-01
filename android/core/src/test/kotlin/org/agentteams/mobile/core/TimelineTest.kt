package org.agentteams.mobile.core

import kotlinx.serialization.json.*
import org.junit.Test
import kotlin.test.*

class TimelineTest {
    private val root = MatrixEvent("m.room.message", buildJsonObject {
        put("body", "收到")
        putJsonObject("m.relates_to") { putJsonObject("m.in_reply_to") { put("event_id", "parent") } }
    }, "root", "@bot:a", 10)

    @Test fun topicContainsBothNativeMessagesAndAgentQuotesAcrossHiddenPreviews() {
        fun row(id: String, reply: String? = null, thread: String? = null) =
            ChatMessage(id, "@user:s", 10, id, messageRelations(reply, thread))
        val native = row("native", "parent", "parent")
        val answer = row("answer", "parent").copy(sourceIds = setOf("preview", "edit"))
        val quoted = row("quote", "preview")
        val messages = listOf(row("other"), row("parent"), quoted, answer, native,
            row("response", "native"), row("more", "quote"), row("elsewhere", "answer", "other"))
        for (entry in listOf("native", "quote", "edit", "parent", "response")) {
            val topic = messages.topic(entry)
            assertEquals("parent", topic.root)
            assertEquals(listOf("parent", "quote", "answer", "native", "response", "more"), topic.messages.map { it.id })
        }
        assertEquals(listOf("other", "elsewhere"), messages.topic("other").messages.map { it.id })
        assertEquals("parent", listOf(native).topic("native").root)
        assertEquals(listOf(native), listOf(native).topic("parent").messages)
        assertEquals("quote", listOf(quoted).topic("quote").root)
        val loop = listOf(row("a", "b"), row("b", "a"))
        assertEquals(loop, loop.topic("a").messages)
    }

    private fun edit(time: Long, live: Boolean) = root.copy(event_id = "edit$time", origin_server_ts = time, content = buildJsonObject {
        put("body", "* fallback")
        putJsonObject("m.relates_to") { put("rel_type", "m.replace"); put("event_id", root.event_id) }
        putJsonObject("m.new_content") {
            put("body", "回答$time")
            if (live) put("m.streaming", true)
        }
    })

    @Test fun overlapsAnyContiguousMessageButNeverADetachedEditRoot() {
        val before = root.copy(event_id = "before", origin_server_ts = 1)
        val saved = ChatRoom("room", previousBatch = "older").ingest(listOf(before, root, edit(20, true))).cachedHistory()!!
        val fresh = ChatRoom("room", previousBatch = "gap").ingest(listOf(root, edit(30, false)))
        val joined = fresh.restoreHistory(saved)
        assertNull(joined.pendingHistory)
        assertEquals("older", joined.previousBatch)
        assertEquals(listOf("before", "root"), joined.messages.map { it.id })
        assertEquals("回答30", joined.messages.last().body)
        val detached = ChatRoom("room", previousBatch = "gap").ingest(listOf(edit(30, false))).withRoot(root)
        assertNotNull(detached.restoreHistory(saved).pendingHistory)
        assertNotNull(fresh.restoreHistory(detached.cachedHistory()!!, listOf(root)).pendingHistory)
        val pending = detached.restoreHistory(saved)
        val unrelated = pending.withHistory("gap", MessagePage(listOf(root.copy(room_id = "other")), "middle"))
        assertNotNull(unrelated.pendingHistory)
        val restored = unrelated.withHistory("middle", MessagePage(listOf(root), "next"))
        assertEquals("older", restored.previousBatch)
        assertTrue(restored.detachedRoots.isEmpty())
    }

    @Test fun completedRunSurvivesSerializationAndGapRepair() {
        val run = json.parseToJsonElement("""{"blocks":[{"type":"thinking","content":"分析"},
            {"type":"tool_call","tool_name":"read","result":"结果"}]}""")
        val last = edit(30, false).let { event ->
            event.copy(content = JsonObject(event.content + ("m.new_content" to buildJsonObject {
                put("body", "完成")
                put("org.agentteams.run", run)
            })))
        }
        val old = ChatRoom("room", previousBatch = "older").ingest(listOf(root, edit(20, true), last))
        val history = json.decodeFromString<MessageHistory>(json.encodeToString(MessageHistory.serializer(), old.cachedHistory()!!))
        assertEquals(setOf("root", "edit30"), history.events.keys)
        val live = ChatRoom("room", previousBatch = "gap").ingest(listOf(root.copy(event_id = "new", origin_server_ts = 50)))
            .restoreHistory(history)
        assertNotNull(live.pendingHistory)
        val middle = live.withHistory("gap", MessagePage(listOf(root.copy(event_id = "next", origin_server_ts = 40)), "middle"))
        assertEquals(listOf("next", "new"), middle.messages.map { it.id })
        val joined = middle.withHistory("middle", MessagePage(listOf(last), "overlap"))
        assertNull(joined.pendingHistory)
        assertEquals("older", joined.previousBatch)
        assertEquals(listOf("root", "next", "new"), joined.messages.map { it.id })
        assertEquals(run, joined.messages.first().content["org.agentteams.run"])
        val removed = MatrixEvent("m.room.redaction", event_id = "delete", redacts = "root")
        assertEquals(2, middle.withHistory("middle", MessagePage(listOf(removed, last))).messages.size)
    }

    @Test fun cachedHistoryKeepsTheWindowAndRequiresMatchingLiveRoom() {
        val events = (1..2002).map { index -> root.copy(event_id = "m$index", origin_server_ts = index.toLong()) }
        val room = ChatRoom("room", previousBatch = "before-all")
            .ingest(events).copy(historyCursors = mapOf("m20" to "page-overlapping-window"))
        val history = assertNotNull(room.cachedHistory())
        assertEquals(2000, history.events.size)
        assertEquals("page-overlapping-window", history.previous)
        assertEquals("m3", room.trimHistory(history).messages.first().id)
        val current = ChatRoom("room").ingest(events.takeLast(1))
        assertEquals(2000, current.restoreHistory(history).messages.size)
        assertEquals("page-overlapping-window", current.restoreHistory(history).previousBatch)
        val unrelated = ChatRoom("room").ingest(listOf(root))
        assertEquals(unrelated, unrelated.restoreHistory(history))
        val encrypted = current.copy(encrypted = true)
        assertEquals(encrypted, encrypted.restoreHistory(history))
        assertNull(encrypted.cachedHistory())
        val newest = events.last().copy(content = buildJsonObject { put("body", "服务端内容") })
        assertEquals("服务端内容", current.ingest(listOf(newest)).restoreHistory(history).messages.last().body)
    }

    @Test fun onlyRoomMessageEnvelopesCanAdvertiseControls() {
        val me = "@me:a"
        val agents = setOf(root.sender)
        val base = ChatRoom("r", previousBatch = "older", members = listOf(me, root.sender).associateWith { it })
        fun status(run: String = "run", phase: String = "running", caps: String = """["steer","stop"]""") =
            root.copy(content = buildJsonObject {
                put("body", "执行状态通知")
                putJsonObject("com.agentteams.execution") {
                    put("run_id", run); put("status", phase); put("capabilities", json.parseToJsonElement(caps))
                }
            })
        val running = status()
        val foreign = running.copy(room_id = "other")
        assertTrue(base.searchResults("收到", listOf(root.copy(room_id = "other"))).isEmpty())
        assertNull(base.ingest(listOf(foreign)).execution(me, agents))
        assertNull(base.withHistory("older", MessagePage(listOf(foreign))).execution(me, agents))
        for (invalid in listOf(root, status("  "), status(phase = "unknown"), status(caps = "[]"),
            status(caps = """["stop"]"""), status(caps = """["steer"]"""))) {
            assertNull(base.ingest(listOf(invalid)).execution(me, agents))
        }
        for (phase in listOf("failed", "unavailable")) {
            val room = base.ingest(listOf(status(phase = phase), root.copy(event_id = "explanation")))
            assertEquals(phase, room.execution(me, agents)?.status)
            assertEquals("explanation", room.timeline.visibleMessages(agents).single().id)
        }
        val steer = running.copy(type = GROUP_CONTROL_EVENT, content = buildJsonObject {
            put("action", "steer"); put("version", 1)
            put("com.agentteams.execution", running.content.getValue("com.agentteams.execution"))
        })
        assertNull(base.ingest(listOf(steer)).execution(me, agents))
        val edit = edit(20, false).let {
            it.copy(content = JsonObject(it.content + ("m.new_content" to JsonObject(running.content + ("body" to JsonPrimitive("更正"))))))
        }
        val edited = base.ingest(listOf(root, edit))
        assertNull(edited.execution(me, agents))
        assertEquals("更正", edited.timeline.visibleMessages(agents).single().body)
        val updated = base.ingest(listOf(running, edit(30, false)))
        assertEquals("running", updated.execution(me, agents)?.status)
        assertNull(updated.ingest(listOf(MatrixEvent("m.room.redaction", event_id = "gone", redacts = "root"))).execution(me, agents))
    }

    @Test fun roomPowerUsesFullIdentityAndTheActualOutgoingEventType() {
        val event = json.decodeFromString<MatrixEvent>("""{
          "type":"m.room.power_levels","state_key":"","content":{
            "users_default":3,"users":{"@sam:a":"50"},"events_default":5,
            "events":{"m.room.message":3,"com.agentteams.group_control":"51","m.room.redaction":50}}}""")
        val room = ChatRoom("r").ingest(listOf(event))
        assertTrue(room.canSend("@sam:b"))
        assertFalse(room.canSend("@sam:b", "m.room.redaction"))
        assertTrue(room.canSend("@sam:a", "m.room.redaction"))
        assertFalse(room.canSend("@sam:a", GROUP_CONTROL_EVENT))
        assertFalse(room.canSend("@sam:b", "custom"))
        assertTrue(room.canSend("@sam:a", "custom"))
        assertTrue(ChatRoom("r").canSend("@sam:b"))
    }

    @Test fun onlyCurrentPowerStateChangesWriteAccessAcrossSyncGapsAndHistory() {
        fun levels(minimum: Int) = MatrixEvent("m.room.power_levels", buildJsonObject {
            put("events_default", minimum)
        }, event_id = "level$minimum", state_key = "")
        fun sync(vararg events: MatrixEvent) = SyncResponse("n", SyncResponse.Rooms(join = mapOf(
            "r" to SyncResponse.JoinedRoom(timeline = SyncResponse.Timeline(events.toList(), "p", limited = true))
        )))
        val state = MatrixState().apply(sync(levels(50))).apply(sync(root))
        val room = state.rooms.getValue("r")
        assertFalse(room.canSend("@me:a"))
        assertFalse(room.withHistory("p", MessagePage(listOf(levels(0)))).canSend("@me:a"))
        assertFalse(room.ingest(listOf(levels(0).copy(state_key = "invalid"))).canSend("@me:a"))
        assertFalse(room.ingest(listOf(levels(0).copy(state_key = null))).canSend("@me:a"))
        assertTrue(state.apply(sync(levels(0))).rooms.getValue("r").canSend("@me:a"))
    }

    @Test fun receiptsAndIdenticalReplaysReuseMessagesButRevisionsAndRedactionsInvalidateThem() {
        val base = ChatRoom("r").ingest(listOf(root, edit(20, true)))
        val receipt = MatrixEvent("m.receipt", buildJsonObject {
            putJsonObject("edit20") { putJsonObject("m.read") { putJsonObject("@me:a") {} } }
        })
        val replay = base.ingest(listOf(root.copy(), receipt)).copy(fullyRead = "edit20")
        assertEquals("edit20", replay.receipts["@me:a"])
        assertSame(base.events, replay.events)
        assertSame(base.messages, replay.messages)
        val final = replay.ingest(listOf(edit(30, false)))
        assertEquals("回答30", final.messages.single().body)
        assertEquals("回答20", base.messages.single().body)
        assertNotSame(base.messages, final.messages)
        val removed = final.ingest(listOf(root.copy(unsigned = buildJsonObject { putJsonObject("redacted_because") {} })))
        assertTrue(removed.messages.isEmpty())
        assertEquals("回答30", final.messages.single().body)
        val history = final.copy(previousBatch = "older").withHistory("older", MessagePage(listOf(root.copy(event_id = "before"))))
        assertEquals(2, history.messages.size)
        assertEquals(1, final.messages.size)
    }

    @Test fun consecutiveEditBatchesReuseUnchangedMessagesAndMatchFullReplay() {
        val other = root.copy(event_id = "other", origin_server_ts = 15)
        val initial = listOf(root, other, edit(20, true))
        var chat = ChatRoom("r").ingest(initial)
        val untouched = chat.messages.last()
        val events = initial.toMutableList()
        val agentIds = setOf(root.sender)
        val batches = listOf(
            listOf(edit(40, true), edit(30, true), edit(20, true)),
            listOf(edit(50, true).copy(sender = "@bot:b")),
            listOf(edit(60, false), edit(55, true)),
            listOf(edit(70, true).copy(unsigned = buildJsonObject { putJsonObject("redacted_because") {} })),
        )
        for (batch in batches) {
            chat = chat.ingest(batch)
            events.addAll(batch)
            val replay = ChatRoom("r").ingest(events)
            assertEquals(replay.messages, chat.messages)
            assertEquals(replay.latestRevision, chat.latestRevision)
            assertEquals(replay.timeline.visibleMessages(agentIds), chat.timeline.visibleMessages(agentIds))
            assertSame(untouched, chat.messages.last())
        }
        assertEquals("回答60", chat.messages.first().body)
        assertEquals(setOf("edit20", "edit30", "edit40", "edit55", "edit60"), chat.messages.first().sourceIds)
        val removed = chat.ingest(listOf(MatrixEvent("m.room.redaction", event_id = "red", redacts = "edit60")))
        assertEquals("回答55", removed.messages.first().body)
        assertEquals("回答60", chat.messages.first().body)
    }

    @Test fun visibleMessageCacheIsScopedToAgentIdentityAndEventSnapshot() {
        val stop = root.copy(event_id = "stop", origin_server_ts = 22, content = buildJsonObject {
            putJsonObject("com.agentteams.execution") {
                put("status", "stopped"); put("run_id", "run"); put("message_id", root.event_id)
            }
        })
        val room = ChatRoom("r").ingest(listOf(root, edit(20, true), stop))
        val agents = mutableSetOf(root.sender)
        val stopped = room.timeline.visibleMessages(agents)
        assertTrue(stopped.single().stopped)
        assertSame(stopped, room.copy(unread = 1).timeline.visibleMessages(agents))
        agents.clear()
        assertTrue(room.timeline.visibleMessages(agents).single().streaming)
        val after = room.ingest(listOf(edit(30, false))).timeline.visibleMessages(agents)
        assertEquals("回答30", after.single().body)
        assertFalse(after.single().streaming)
        assertEquals("回答20", stopped.single().body)
    }

    @Test fun roomSummarySkipsRawExecutionAndProgressAndFollowsEdits() {
        val progress = root.copy(event_id = "tool", origin_server_ts = 45, content = buildJsonObject {
            put("body", "command only")
            put("org.agentteams.progress_only", true)
        })
        val done = root.copy(event_id = "done", origin_server_ts = 49, content = buildJsonObject {
            put("body", "completed")
            putJsonObject("com.agentteams.execution") { put("status", "completed") }
        })
        val chat = ChatRoom("room").ingest(listOf(root, edit(20, false), progress, done))
        assertEquals("回答20", chat.lastContent?.body)
        assertNull(chat.copy(encrypted = true).lastContent)
    }

    @Test fun missingEditRootsAreResolvedOnceAndCannotReviveRedactedMessages() {
        val pending = ChatRoom("r").ingest(listOf(edit(20, true), edit(30, false)))
        assertEquals(setOf("root"), pending.missingRoots)
        assertTrue(pending.messages.isEmpty())
        assertSame(pending, pending.withRoot(root.copy(sender = "@other:s")))
        assertSame(pending, pending.withRoot(root.copy(room_id = "elsewhere")))
        val restored = pending.withRoot(root)
        assertTrue(restored.missingRoots.isEmpty())
        assertEquals("回答30", restored.messages.single().body)
        assertSame(restored, restored.withRoot(root))
        val removed = pending.ingest(listOf(MatrixEvent("m.room.redaction", event_id = "remove", redacts = "root")))
        assertTrue(removed.missingRoots.isEmpty())
        assertSame(removed, removed.withRoot(root))
    }

    @Test fun roomSearchFoldsHistoryIntoCurrentTextAndRejectsForgedEdits() {
        val snapshot = ChatRoom("r").ingest(listOf(root, edit(20, true), edit(30, false)))
        val previous = listOf(edit(20, true), root, edit(40, false).copy(sender = "@b:s"))
        assertEquals("回答30", snapshot.searchResults("回答", previous).single().body)
        assertTrue(snapshot.searchResults("收到", previous).isEmpty())
        assertTrue(snapshot.searchResults("回答40", previous).isEmpty())
        val older = root.copy(event_id = "unloaded")
        assertEquals("unloaded", snapshot.searchResults("收到", listOf(older)).single().id)
        val removed = snapshot.ingest(listOf(MatrixEvent("m.room.redaction", event_id = "removed", redacts = "root")))
        assertTrue(removed.searchResults("收到", previous).isEmpty())
    }

    @Test fun lateEditsKeepOriginalIdentityAndLatestReceipt() {
        val live = edit(20, true)
        val final = edit(30, false)
        val room = ChatRoom("r").ingest(listOf(live, root))
        assertTrue(room.messages.single().streaming)
        val updated = room.ingest(listOf(final, live, edit(40, true).copy(sender = "@bot:b")))
        with(updated.messages.single()) {
            assertEquals("root", id)
            assertEquals("parent", replyId)
            assertEquals("edit30", revisionId)
            assertTrue(containsEvent("edit20"))
            assertFalse(containsEvent("edit40"))
            assertEquals("回答30", body)
            assertFalse(streaming)
        }
        val redaction = MatrixEvent("m.room.redaction", event_id = "red", redacts = "edit30")
        assertEquals("回答20", updated.ingest(listOf(redaction)).messages.single().body)
    }

    @Test fun redactedSnapshotsStayHiddenAcrossReplayHistoryAndLimitedSync() {
        val redacted = buildJsonObject { putJsonObject("redacted_because") {} }
        val deleted = root.copy(unsigned = redacted, content = buildJsonObject {})
        val draft = edit(20, true)
        val final = edit(30, false)
        val room = ChatRoom("r", previousBatch = "older").ingest(listOf(root, draft, final))
        val revoked = room.withHistory("older", MessagePage(listOf(final.copy(unsigned = redacted))))
        assertEquals("回答20", revoked.messages.single().body)
        assertEquals("回答20", revoked.ingest(listOf(final)).messages.single().body)
        val removed = room.ingest(listOf(deleted, root, draft))
        assertTrue(removed.messages.isEmpty())
        val gap = SyncResponse.JoinedRoom(timeline = SyncResponse.Timeline(listOf(draft), "cursor", limited = true))
        val rejoined = MatrixState(rooms = mapOf("r" to removed))
            .apply(SyncResponse("next", SyncResponse.Rooms(join = mapOf("r" to gap)))).rooms.getValue("r")
        assertTrue(rejoined.missingRoots.isEmpty())
        assertTrue(rejoined.withHistory("cursor", MessagePage(listOf(root))).messages.isEmpty())
        assertTrue(rejoined.searchResults("收到", listOf(root)).isEmpty())
        assertTrue(ChatRoom("r").searchResults("收到", listOf(root.copy(unsigned = redacted))).isEmpty())
    }

    @Test fun terminalGroupEventCanReferenceAnEditAndDoesNotStopAnInterleavedAgent() {
        val original = root.copy(event_id = "other", sender = "@bot:b", origin_server_ts = 11)
        val live = edit(20, true)
        val target = original.copy(content = buildJsonObject { put("body", "另一轮"); put("streaming", true) })
        val room = ChatRoom("r").ingest(listOf(root, target, live))
        for (phase in listOf("stopped", "completed", "failed", "unavailable")) {
            val end = root.copy(event_id = "end", origin_server_ts = 40, content = buildJsonObject {
                putJsonObject("com.agentteams.execution") {
                    put("run_id", "run"); put("message_run_id", "edit20"); put("status", phase)
                }
            })
            val history = room.ingest(listOf(end, edit(30, true), live))
                .timeline.visibleMessages(setOf(root.sender, target.sender))
            val answer = history.single { it.id == root.event_id }
            assertFalse(answer.streaming, phase)
            assertEquals(phase == "stopped", answer.stopped)
            assertEquals("parent", answer.replyId)
            assertTrue(history.single { it.id == target.event_id }.streaming)
        }
    }

    @Test fun finalSnapshotClearsEachDashboardLiveMarkerAndKeepsTheOriginalReply() {
        for (key in listOf("org.matrix.msc4357.live", "org.agentteams.streaming", "m.streaming", "streaming", "status", "org.agentteams.status")) {
            val current = root.copy(content = buildJsonObject {
                put("body", "收到")
                put("m.relates_to", root.content.getValue("m.relates_to"))
                when (key) {
                    "org.matrix.msc4357.live" -> putJsonObject(key) {}
                    "status" -> put(key, "in_progress")
                    "org.agentteams.status" -> put(key, "streaming")
                    else -> put(key, true)
                }
            })
            val room = ChatRoom("r").ingest(listOf(current))
            assertTrue(room.messages.single().streaming, key)
            val updated = room.ingest(listOf(edit(30, false), edit(20, true), current))
            assertFalse(updated.messages.single().streaming, key)
            assertEquals("parent", updated.messages.single().replyId)
            assertEquals("edit30", updated.latestRevision)
        }
    }

    @Test fun editingAnEarlierMessageMovesTheReceiptButNotTheBubble() {
        val between = root.copy(event_id = "between", origin_server_ts = 25)
        val updated = ChatRoom("r").ingest(listOf(root, edit(20, true), between, edit(30, false)))
        assertEquals(listOf("root", "between"), updated.messages.map { it.id })
        assertEquals("edit30", updated.latestRevision)
        val redaction = MatrixEvent("m.room.redaction", event_id = "red", redacts = "edit30")
        assertEquals("between", updated.ingest(listOf(redaction)).latestRevision)
    }

    @Test fun digestIsVisibleAndReadBoundaryTracksRevisionsInsteadOfBubbleOrder() {
        val digest = root.copy(event_id = "digest", origin_server_ts = 25, content = buildJsonObject {
            put("body", "需要跟进")
            put("org.agentteams.progress_only", true)
            putJsonObject("org.agentteams.assistant_reminder") { put("recipient", "@me:a"); put("title", "团队助手") }
            putJsonObject("m.mentions") { putJsonArray("user_ids") { add("@me:a") } }
        })
        val room = ChatRoom("r", unread = 1, highlights = 1, fullyRead = "edit20")
            .ingest(listOf(root, edit(20, true), digest, edit(30, false)))
        assertEquals("digest", room.lastContent?.id)
        assertEquals("digest", room.reminders("@me:a").single().id)
        assertEquals("digest", room.lastMention("@me:a"))
        val read = room.copy(fullyRead = "edit30")
        assertTrue(read.reminders("@me:a").isEmpty())
        assertNull(read.lastMention("@me:a"))
    }

    @Test fun threadJumpDoesNotMarkLaterMessagesRead() {
        val reply = root.copy(event_id = "reply", origin_server_ts = 11, content = buildJsonObject {
            put("body", "reply")
            putJsonObject("m.relates_to") { put("rel_type", "m.thread"); put("event_id", "root") }
        })
        val room = ChatRoom("room").ingest(listOf(root, reply, root.copy(event_id = "new", origin_server_ts = 12)))
        assertEquals("root", room.receiptThrough("reply"))
        assertEquals("new", room.receiptThrough("new"))
    }

    @Test fun mentionJumpPreservesNewerNotificationsAndHonorsOtherDeviceReads() {
        val ping = root.copy(content = buildJsonObject {
            put("body", "ping")
            putJsonObject("m.mentions") { putJsonArray("user_ids") { add("@me:a") } }
        })
        val user = "@me:a"
        val room = ChatRoom("room", unread = 3, highlights = 2).ingest(listOf(
            ping, root.copy(event_id = "ordinary", origin_server_ts = 11),
            ping.copy(event_id = "new", origin_server_ts = 12)))
        val partial = room.afterRead(user, "root", mention = true)
        assertEquals("root", partial.fullyRead)
        assertEquals(1, partial.mentionCount(user))
        assertEquals("new", partial.lastMention(user))
        assertTrue(partial.unread > 0)
        assertEquals(0, partial.copy(receipts = mapOf(user to "new")).mentionCount(user))
        val complete = partial.afterRead(user, "new", mention = true).copy(highlights = 2)
        assertEquals(0, complete.mentionCount(user))
        assertNull(complete.lastMention(user))
        assertEquals(complete, complete.afterRead(user, "root", mention = true))
    }

    @Test fun remindersMatchFullRecipientAndRespectReadMarker() {
        val prompt = root.copy(content = buildJsonObject {
            put("body", "待查看")
            putJsonObject("org.agentteams.assistant_reminder") { put("recipient", "@me:a"); put("title", "我的助手") }
            putJsonObject("m.mentions") { putJsonArray("user_ids") { add("@me:a") } }
        })
        val room = ChatRoom("room", unread = 1, highlights = 1).ingest(listOf(prompt))
        assertEquals("root", room.reminders("@me:a").single().id)
        assertEquals("root", room.lastMention("@me:a"))
        assertNull(room.lastMention("@me:b"))
        assertTrue(room.reminders("@me:b").isEmpty())
        assertTrue(room.copy(fullyRead = "root").reminders("@me:a").isEmpty())
    }

    @Test fun receiptAndHistoryDoNotOverwriteCurrentMembership() {
        val receipt = MatrixEvent("m.receipt", buildJsonObject {
            putJsonObject("root") { putJsonObject("m.read") { putJsonObject("@me:b") {} } }
        })
        val room = ChatRoom("r", members = mapOf("@me:a" to "Alice"), previousBatch = "a")
        val page = MessagePage(listOf(root, MatrixEvent("m.room.member", state_key = "@me:a")), "b")
        val loaded = room.withHistory("a", page).ingest(listOf(receipt))
        assertEquals(room.members, loaded.members)
        assertEquals("root", loaded.receipts["@me:b"])
        assertEquals(loaded, loaded.withHistory("a", MessagePage(emptyList())))
    }
}
