package org.agentteams.mobile

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.dp
import org.agentteams.mobile.core.TaskFile
import org.junit.Rule
import org.junit.Test

class ArtifactDragTest {
    @get:Rule val compose = createComposeRule()

    @Test fun longPressMovesWhileTapStillPreviews() {
        var moved = ""
        var opened = 0
        compose.setContent {
            val drag = remember { LibraryDrag() }
            Column(Modifier.verticalScroll(rememberScrollState())) {
                DropRow("报告", drag) {
                    Text("报告", Modifier.fillMaxWidth().height(60.dp).clickable {})
                }
                MovableRow("file", drag, true, {}, { key, target -> moved = "$key/$target" }) {
                    ArtifactRow(TaskFile("draft.txt"), "个人上传", false) { opened++ }
                }
                Spacer(Modifier.height(1200.dp))
            }
        }
        val file = compose.onNodeWithText("draft.txt")
        file.performTouchInput { click() }
        val delta = compose.onNodeWithText("报告").fetchSemanticsNode().boundsInRoot.center -
            file.fetchSemanticsNode().boundsInRoot.center
        file.performTouchInput {
            down(center)
            advanceEventTime(800)
            moveBy(delta * .3f)
            moveBy(delta * .7f)
            up()
        }
        compose.runOnIdle { check(moved == "file/报告" && opened == 1) { "moved=$moved opened=$opened" } }
    }
}
