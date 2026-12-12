package org.agentteams.mobile

import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject
import org.agentteams.mobile.core.*
import org.junit.Rule
import org.junit.Test

class TeamRolesTest {
    @get:Rule val compose = createComposeRule()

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
        compose.setContent { AppTheme { TeamRoles(team) } }
        compose.onAllNodesWithText("lead").assertCountEquals(1)
        compose.onNodeWithText("管理员").assertExists()
        compose.onNodeWithText("Leader").assertExists()
        compose.onNodeWithText("Worker").assertExists()
        compose.onNodeWithText("成员").assertDoesNotExist()
    }
}
