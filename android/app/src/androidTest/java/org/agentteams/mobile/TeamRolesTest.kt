package org.agentteams.mobile

import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.junit4.StateRestorationTester
import androidx.compose.runtime.mutableStateOf
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject
import org.agentteams.mobile.core.*
import org.junit.Rule
import org.junit.Test

class TeamRolesTest {
    @get:Rule val compose = createComposeRule()

    @Test fun permanentDeletionReflectsPermissionsAndLiveExecutionState() {
        val room = ArchivedRoom("!r:s", "仅测试", can_archive = true, can_delete = true)
        val task = BoardTask("team//t", "t", "", "team", "测试任务", "", "completed", "", null, null, executionRoomId = room.room_id)
        val node = task.copy(id = "team//n", taskId = "n", mainTaskId = "t", executionRoomId = null, status = "in_progress")
        val initial = AppState(teams = listOf(Team("team")), archivedRooms = listOf(room), tasks = listOf(task), taskIndexComplete = true)
        val state = mutableStateOf(initial)
        var opened = ""
        compose.setContent { ArchiveRow(state.value.archivedRooms.single(), state.value, false, {}, { opened = it }, {}, {}) }
        compose.onNodeWithText("测试任务").assertIsDisplayed()
        compose.onNodeWithText("任务与产物").performClick()
        compose.runOnIdle { check(opened == task.id) }
        compose.onNodeWithText("删除").assertIsEnabled()
        compose.runOnIdle { state.value = initial.copy(tasks = listOf(task, node)) }
        compose.onNodeWithText("删除").assertIsNotEnabled()
        compose.onNodeWithText("恢复").assertIsEnabled()
        compose.runOnIdle { state.value = initial.copy(taskIndexComplete = false) }
        compose.onNodeWithText("删除").assertIsNotEnabled()
        compose.runOnIdle { state.value = initial.copy(archivedRooms = listOf(room.copy(can_delete = false))) }
        compose.onNodeWithText("删除").assertDoesNotExist()
        compose.runOnIdle { state.value = initial.copy(tasks = listOf(task, task.copy(taskId = "t2", id = "team//t2"))) }
        compose.onNodeWithText("任务与产物").assertDoesNotExist()
        compose.onNodeWithText("仅测试").assertIsDisplayed()
    }

    @Test fun openRolesFollowCurrentRosterAcrossRecreation() {
        val model = AppViewModel(SessionVault(InstrumentationRegistry.getInstrumentation().targetContext))
        val team = Team("dev-team", teamRoomID = "r", leaderName = "old-lead")
        val roster = mutableStateOf(listOf(team))
        val matrix = MatrixState(rooms = mapOf("r" to ChatRoom("r")))
        val restore = StateRestorationTester(compose)
        restore.setContent { Dashboard(AppState(teams = roster.value, matrix = matrix, selectedTab = 1), model) }
        compose.onNodeWithText("dev-team").performClick()
        compose.onNodeWithText("团队群聊").assertIsDisplayed()
        compose.onNodeWithText("old-lead").assertIsDisplayed()
        restore.emulateSavedInstanceStateRestore()
        compose.onNodeWithText("old-lead").assertIsDisplayed()
        compose.runOnIdle { roster.value = listOf(team.copy(leaderName = "new-lead")) }
        compose.onNodeWithText("old-lead").assertDoesNotExist()
        compose.onNodeWithText("new-lead").assertIsDisplayed()
        compose.runOnIdle { roster.value = emptyList() }
        compose.onNodeWithText("new-lead").assertDoesNotExist()
        compose.onNodeWithText("完成").assertDoesNotExist()
    }

    @Test fun roomAvatarFollowsOnlyOneTeamAndNeverUsesSourceRoomAsOwnership() {
        val team = Team("red", teamRoomID = "!group:s", leaderName = "red-lead")
        val other = Team("blue", teamRoomID = "!blue:s", leaderName = "blue-lead")
        val task = BoardTask("red//t", "t", "", "red", "报告", "独立任务", "completed", "qa", "!task:s", null,
            executionRoomId = "!task:s", sourceRoomId = "!source:s")
        val state = AppState(teams = listOf(team, other), tasks = listOf(task))
        check(state.roomAvatar("!group:s") == AvatarKey("agent", "red-lead"))
        check(state.roomAvatar("!blue:s") == AvatarKey("agent", "blue-lead"))
        check(state.roomAvatar("!task:s") == team.icon)
        check(state.roomAvatar("!source:s") == null)
        check(state.copy(tasks = listOf(task, task.copy(teamId = "blue"))).roomAvatar("!task:s") == null)
        check(team.copy(leaderName = "..").icon == null)
    }

    @Test fun controlRequiresFreshMembershipAndCurrentRunEvenAfterUpload() {
        val me = AccountSession("matrix", "controller", "", "@me:s")
        val agent = Assistant("bot", matrixUserID = "@bot:s")
        val running = MatrixEvent("m.room.message", buildJsonObject {
            putJsonObject("com.agentteams.execution") {
                put("run_id", "active"); put("status", "running")
                put("capabilities", json.parseToJsonElement("""["stop","steer"]"""))
            }
        }, "start", agent.matrixUserID, 10)
        val chat = ChatRoom("r", fullMembership = true, members = listOf(me.userId, agent.matrixUserID).associateWith { it })
            .ingest(listOf(running))
        fun state(room: ChatRoom) = AppState(session = me, workers = listOf(agent), syncReady = true,
            matrix = MatrixState(rooms = mapOf("r" to room)))
        val ready = state(chat)
        val run = checkNotNull(ready.execution("r", agent.matrixUserID))
        check(ready.controlReady("r", run))
        check(ready.execution("r", "") == run)
        check(ready.execution("r", "@bot:elsewhere") == null)
        check(ready.execution("other", agent.matrixUserID) == null)
        check(!ready.copy(syncReady = false).controlReady("r", run))
        check(!state(chat.copy(fullMembership = false)).controlReady("r", run))
        check(!ready.controlReady("r", run.copy(runId = "old")))
        val stopping = chat.ingest(listOf(MatrixEvent("m.room.message", run.control("stop"), "stop", me.userId, 15)))
        check(!state(stopping).controlReady("r", run))
    }

    @Test fun interruptedDirectQueueRequiresManualActionAcrossNewCompletions() {
        val run = ChatExecution("active", "@bot:s", "running", startedAt = 10)
        val queued = QueuedMessage("next", run.agentId, "txn", run, null, messageRelations(null, null))
        for (status in listOf("stopped", "failed", "unavailable")) {
            val end = run.copy(status = status)
            val held = queued.afterInterruption(end)
            check(held.manualOnly)
            check(held.afterInterruption(run.copy(runId = "next", startedAt = 30, status = "completed")).manualOnly)
            check(!queued.afterInterruption(end.copy(agentId = "@other:s")).manualOnly)
            check(!queued.afterInterruption(end.copy(runId = "older", startedAt = 1)).manualOnly)
            check(!queued.afterInterruption(end.copy(group = true)).manualOnly)
        }
        check(!queued.afterInterruption(run.copy(status = "stopping")).manualOnly)
    }

    @Test fun limitedSyncCanReleaseOnlyTheMatchingQueuedRunAfterMembershipIsRestored() {
        val me = AccountSession("matrix", "controller", "", "@me:s")
        val agent = Assistant("bot", matrixUserID = "@bot:s")
        val run = ChatExecution("active", agent.matrixUserID, "running", group = true, messageRunId = "output", startedAt = 10)
        val queued = QueuedMessage("next", agent.matrixUserID, "txn", run, null, messageRelations(null, null))
        fun event(id: String, phase: String, time: Long, group: Boolean = true) = MatrixEvent("m.room.message", buildJsonObject {
            putJsonObject("com.agentteams.execution") {
                put("run_id", id); put("status", phase)
                if (group) {
                    put("message_run_id", "output")
                    put("controllers", json.parseToJsonElement("""["@me:s"]"""))
                    put("capabilities", json.parseToJsonElement("""["group_stop","group_steer"]"""))
                } else put("capabilities", json.parseToJsonElement("""["stop","steer"]"""))
            }
        }, "$id-$phase", agent.matrixUserID, time)
        val chat = ChatRoom("r", fullMembership = true, members = listOf(me.userId, agent.matrixUserID).associateWith { it })
        fun state(room: ChatRoom) = AppState(session = me, workers = listOf(agent), syncReady = true,
            matrix = MatrixState(rooms = mapOf("r" to room)))
        val start = event("active", "running", 10)
        val done = event("active", "completed", 20)
        val mixed = chat.ingest(listOf(event("old", "completed", 5, false), start))
        check(state(mixed).execution("r", agent.matrixUserID) == run)
        val afterGap = chat.ingest(listOf(done))
        check(state(afterGap.copy(fullMembership = false)).queuedExecution("r", queued) == null)
        check(state(afterGap).queuedExecution("r", queued) == run.copy(status = "completed"))
        check(state(afterGap).queuedExecution("r", queued.copy(execution = run.copy(messageRunId = "other"))) == null)
        check(state(chat.ingest(listOf(event("other", "completed", 20)))).queuedExecution("r", queued) == null)
        val stopped = event("active", "stopped", 21)
        check(state(chat.ingest(listOf(stopped))).queuedExecution("r", queued) == null)
        check(state(afterGap.ingest(listOf(stopped))).queuedExecution("r", queued) == null)
        val next = afterGap.ingest(listOf(event("next", "running", 25)))
        check(state(next).queuedExecution("r", queued)?.status == "running")
        check(state(afterGap.copy(members = mapOf(me.userId to "Me"))).queuedExecution("r", queued) == null)
    }

    @Test fun roomWriteAccessIsCheckedSeparatelyForControlsAndMessages() {
        val chat = ChatRoom("room", powerLevels = buildJsonObject {
            putJsonObject("events") { put(GROUP_CONTROL_EVENT, 50) }
            putJsonObject("users") { put("@me:a", 50) }
        })
        val user = AccountSession("matrix", "controller", "", "@me:b")
        val state = AppState(session = user, matrix = MatrixState(rooms = mapOf(chat.id to chat)))
        check(state.writable(chat.id))
        check(!state.writable(chat.id, GROUP_CONTROL_EVENT))
        check(state.copy(session = user.copy(userId = "@me:a")).writable(chat.id, GROUP_CONTROL_EVENT))
        check(!state.copy(archivedRooms = listOf(ArchivedRoom(chat.id))).writable(chat.id))
        check(!state.copy(deletedRooms = setOf(chat.id)).writable(chat.id))
        check(!state.copy(session = null).writable(chat.id))
        check(!state.copy(matrix = state.matrix.updateRoom(chat.id) { it.copy(encrypted = true) }).writable(chat.id))
    }

    @Test fun leaderIsListedOnceAndEmptyMemberSectionIsHidden() {
        val team = Team("team", leaderName = "lead", admin = Team.Member("admin"),
            workerMembers = listOf(Team.Member("lead", "team_leader"), Team.Member("dev", "worker")))
        compose.setContent { AppTheme { TeamRoles(team.directory(emptyMap(), emptyList())) } }
        compose.onAllNodesWithText("lead").assertCountEquals(1)
        compose.onNodeWithText("团队管理员").assertExists()
        compose.onNodeWithText("Leader").assertExists()
        compose.onNodeWithText("Worker").assertExists()
        compose.onNodeWithText("成员").assertDoesNotExist()
    }
}
