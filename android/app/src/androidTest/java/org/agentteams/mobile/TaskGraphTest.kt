package org.agentteams.mobile

import androidx.compose.runtime.*
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import org.agentteams.mobile.core.BoardTask
import org.agentteams.mobile.core.TaskFile
import org.junit.Rule
import org.junit.Test

class TaskGraphTest {
    @get:Rule val compose = createComposeRule()

    @Test fun incompleteIndexHidesDenominatorUntilTheFinalPage() {
        val step = BoardTask("step", "step", "", "dev", "独立验证", "", "submitted", "tester", null, null)
        val ready = mutableStateOf(false)
        compose.setContent {
            AppTheme {
                androidx.compose.foundation.layout.Column {
                    StepProgress(listOf(step, step.copy(id = "other", taskId = "other", status = "completed")), ready.value)
                }
            }
        }
        compose.onNodeWithText("已完成 1 步 · 部分任务暂未同步").assertExists()
        compose.onNode(hasProgressBarRangeInfo(androidx.compose.ui.semantics.ProgressBarRangeInfo(0.5f, 0f..1f))).assertDoesNotExist()
        compose.runOnIdle { ready.value = true }
        compose.onNodeWithText("已完成 1 / 2 步").assertExists()
        compose.onNode(hasProgressBarRangeInfo(androidx.compose.ui.semantics.ProgressBarRangeInfo(0.5f, 0f..1f))).assertExists()
    }

    @Test fun artifactShowsBasenameDirectoryAndOwnerAndKeepsSelection() {
        val file = TaskFile("evidence/build1/result.md", size = 180)
        compose.setContent {
            AppTheme {
                var selected by remember { mutableStateOf(false) }
                ArtifactRow(file, "独立验证", selected) { selected = true }
            }
        }
        compose.onNodeWithText("result.md").assertIsNotSelected().performClick()
        compose.onNodeWithText("result.md").assertIsSelected()
        compose.onNodeWithText("文档 · 独立验证").assertExists()
        compose.onNodeWithText("evidence/build1").assertExists()
        compose.onNodeWithText("180 B").assertExists()
    }

    @Test fun reportTablePreservesAccessibleTextAndHandlesWideInput() {
        val report = "| 项目 | 值 |\n|---|---|\n| 结论 | 通过 |"
        val context = androidx.test.platform.app.InstrumentationRegistry.getInstrumentation().targetContext
        val parsed = markdownRenderer(context, true).toMarkdown(report)
        check(parsed.getSpans(0, parsed.length, io.noties.markwon.ext.tables.TableRowSpan::class.java).size == 2)
        check(hasTable(report))
        check(!hasTable("| 虚拟文件路径 |"))
        check(!hasTable("|---".repeat(50) + "|"))
        val body = mutableStateOf(report)
        compose.setContent { AppTheme { MarkdownText(body.value) } }
        compose.onNodeWithContentDescription(report).assertExists()
        compose.runOnIdle { body.value = "无表格的更新" }
        compose.onNodeWithContentDescription(report).assertDoesNotExist()
    }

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
