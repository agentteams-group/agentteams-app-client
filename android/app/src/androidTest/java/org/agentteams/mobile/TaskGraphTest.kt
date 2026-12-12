package org.agentteams.mobile

import androidx.compose.runtime.*
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import org.agentteams.mobile.core.BoardTask
import org.junit.Rule
import org.junit.Test

class TaskGraphTest {
    @get:Rule val compose = createComposeRule()

    @Test fun zoomAndNodeSelectionExposeSelectedState() {
        val main = BoardTask("main", "main", "", "dev", "主任务", "", "active", "leader", null, null)
        val step = main.copy(id = "step", taskId = "step", title = "检查交付物", parentTaskId = "main")
        compose.setContent {
            var selected by remember { mutableStateOf(main.id) }
            AppTheme {
                androidx.compose.foundation.layout.Column {
                    TaskGraph(listOf(listOf(main), listOf(step)), selected) { selected = it }
                }
            }
        }
        compose.onNodeWithText("主任务").assertIsSelected()
        compose.onNodeWithText("检查交付物").assertIsNotSelected().performClick()
        compose.onNodeWithText("缩小").performClick()
        compose.onNodeWithText("适配").performClick()
        compose.onNodeWithText("检查交付物").assertIsSelected()
        compose.onNodeWithText("主任务").assertIsNotSelected()
    }
}
