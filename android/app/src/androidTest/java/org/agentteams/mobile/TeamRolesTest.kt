package org.agentteams.mobile

import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import org.agentteams.mobile.core.Team
import org.junit.Rule
import org.junit.Test

class TeamRolesTest {
    @get:Rule val compose = createComposeRule()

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
