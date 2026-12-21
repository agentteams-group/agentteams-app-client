package org.agentteams.mobile

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.InputMode
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.platform.LocalInputModeManager
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.unit.dp
import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.graphics.toPixelMap
import androidx.core.graphics.ColorUtils
import org.agentteams.mobile.core.taskTopology
import org.agentteams.mobile.core.TaskStage
import org.agentteams.mobile.core.TaskEvent
import java.time.Instant
import org.agentteams.mobile.core.traceChunks
import org.agentteams.mobile.core.TraceRow
import org.agentteams.mobile.core.TaskTraceBundle
import org.agentteams.mobile.core.json
import kotlinx.serialization.json.jsonObject
import java.time.format.DateTimeFormatter
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.junit4.StateRestorationTester
import org.agentteams.mobile.core.BoardTask
import org.agentteams.mobile.core.TaskFile
import org.junit.Rule
import org.junit.Test

class TaskGraphTest {
    @get:Rule val compose = createComposeRule()

    @Test fun timelineDistinguishesOlderExecutionFromItsSameNamedReplacement() {
        val task = BoardTask("blue//root", "root", "", "blue", "任务", "", "completed", "agent", null, null)
        val node = task.copy(id = "blue//new", taskId = "new", title = "复核")
        val old = node.copy(id = "blue//old", taskId = "old")
        val event = TaskEvent(node, Instant.EPOCH, 1, "开始执行", TaskStage.ACTIVE)
        var loading by mutableStateOf(true)
        var opened = ""
        compose.setContent {
            Column {
                TimelineRows(task, listOf(event, event.copy(task = old)), setOf(old.id), loading) { opened = it }
            }
        }
        compose.onNodeWithText("正在加载事件…").assertExists()
        compose.onNodeWithText("事件时间线 · 2", substring = true).assertDoesNotExist()
        compose.runOnIdle { loading = false }
        compose.onNodeWithText("事件时间线 · 2（含返工前 1 条）").assertExists()
        compose.onNodeWithText("返工前 · 复核").performClick()
        compose.runOnIdle { check(opened == old.id) }
        compose.onNodeWithText("复核").performClick()
        compose.runOnIdle { check(opened == node.id) }
    }

    @Test fun statusBoardScrollsByDefaultAndOpensScopedTask() {
        val tasks = (1..10).map {
            BoardTask("red//id$it", "id$it", "", "red", "任务$it", "", "completed", "qa", null, null,
                created = "2026-12-13T01:00:${it.toString().padStart(2, '0')}Z")
        }
        var opened = ""
        compose.setContent {
            AppTheme {
                TaskBoardScreen(AppState(tasks = tasks, taskIndexComplete = true)) { opened = it }
            }
        }
        compose.onNodeWithText("10").assertIsDisplayed()
        compose.onNodeWithText("受阻 0").assertIsDisplayed()
        compose.onNodeWithText("任务1").assertDoesNotExist()
        compose.onNodeWithText("任务10").performClick()
        compose.runOnIdle { check(opened == "red//id10") }
        compose.onNodeWithText("查看更多", substring = true).assertDoesNotExist()
        compose.onNodeWithText("收起").assertDoesNotExist()
        val footer = compose.onNodeWithText("受阻 0").fetchSemanticsNode().boundsInRoot
        val grid = compose.onNodeWithTag("board.scroll.COMPLETED")
        grid.performTouchInput { swipeUp() }
        compose.waitForIdle()
        compose.onNodeWithText("任务10").assertIsNotDisplayed()
        grid.performScrollToNode(hasText("任务1"))
        check(compose.onNodeWithText("受阻 0").fetchSemanticsNode().boundsInRoot == footer)
        compose.onNodeWithText("10").assertIsDisplayed()
        compose.onNodeWithText("任务1").performClick()
        compose.runOnIdle { check(opened == "red//id1") }
    }

    @Test fun taskOrderFollowsDependenciesAndKeepsParallelStepsTogether() {
        val root = BoardTask("red//r", "r", "", "red", "视频", "", "running", "qa", null, null)
        fun node(id: String, vararg deps: String) = root.copy(id = "red//$id", taskId = id, title = id,
            parentTaskId = "r", dependencies = deps.toList())
        val start = node("设计")
        val scene = node("场景", "设计")
        val audio = node("配乐", "设计")
        val finish = node("交付", "场景", "配乐")
        val shuffled = listOf(finish, scene, audio, start)
        fun order(nodes: List<BoardTask>) = TaskStepOrder(taskTopology(root, nodes + root), nodes)
        val steps = order(shuffled)
        check(steps.hasParallel)
        check(steps.rows.map { it.node } == listOf(start, scene, audio, finish))
        check(steps.rows.map { it.number } == listOf(1, 2, 2, 3))
        check(order(shuffled.map { it.copy(status = "completed") }).rows.map { it.node.id } == steps.rows.map { it.node.id })
        check(!order(listOf(start, node("a", "b"), node("b", "a"))).hasParallel)
        check(!order(listOf(start, scene, node("b", "设计", "missing"))).hasParallel)
        check(!order(listOf(start, node("a"))).hasParallel)
        val nested = node("导出").copy(parentTaskId = "交付")
        val subtree = TaskStepOrder(taskTopology(finish, shuffled + root + nested), listOf(nested))
        check(subtree.rows.single().node == nested)
        var opened = ""
        compose.setContent { AppTheme { TaskNodeList(steps) { opened = it } } }
        compose.onNodeWithText("同号可并行").assertExists()
        compose.onAllNodesWithText("02").assertCountEquals(2)
        compose.onNodeWithText("配乐").performClick()
        compose.runOnIdle { check(opened == audio.id) }
    }

    @Test fun overviewShowsBlockedStepAndOpensItsScopedNode() {
        val root = BoardTask("red//root", "root", "", "red", "视频制作", "", "blocked", "qa", null, null)
        val done = root.copy(id = "red//done", taskId = "done", title = "拍摄", status = "completed")
        val blocked = root.copy(id = "red//edit", taskId = "edit", title = "剪辑")
        val nodes = listOf(done, blocked)
        var opened = ""
        compose.setContent {
            AppTheme {
                Column(Modifier.verticalScroll(rememberScrollState())) {
                    TaskOverviewCard(root, AppState(taskIndexComplete = true), nodes, null) { opened = it }
                    TaskNodeList(TaskStepOrder(listOf(nodes), nodes)) { opened = it }
                }
            }
        }
        compose.onNodeWithText("1 / 2", substring = true).assertExists()
        compose.onNodeWithText("阻塞 · 剪辑").performClick()
        compose.runOnIdle { check(opened == blocked.id); opened = "" }
        compose.onNodeWithText("剪辑").performScrollTo().performClick()
        compose.runOnIdle { check(opened == blocked.id) }
    }

    @Test fun projectSelectionSurvivesSearchAndRestoreUntilTheProjectDisappears() {
        val red = BoardTask("red/p/id", "id", "p", "red", "任务乙", "交付", "completed", "qa", "!a:s", null)
        val blue = red.copy(id = "blue/p/id", teamId = "blue", title = "任务甲", roomId = "!b:s", runId = "run-blue-01234")
        var state by mutableStateOf(AppState(tasks = listOf(red.copy(created = "2026-12-13T01:00:00Z"), blue), taskIndexComplete = true))
        var opened = ""
        val restore = StateRestorationTester(compose)
        restore.setContent {
            AppTheme {
                var query by rememberSaveable { mutableStateOf("") }
                var sort by rememberSaveable { mutableStateOf(false) }
                Column {
                    SearchField(query, "搜索任务") { query = it }
                    Action(if (sort) "按名称" else "最近活动") { sort = !sort }
                    TaskBoardScreen(state, query = query, byProject = true, sort = sort) { opened = it }
                }
            }
        }
        compose.onNodeWithText(blue.runId, substring = true).assertDoesNotExist()
        fun top(title: String) = compose.onNodeWithText(title).fetchSemanticsNode().boundsInRoot.top
        check(top("任务乙") < top("任务甲"))
        compose.onNodeWithText("最近活动").performClick()
        check(top("任务甲") < top("任务乙"))
        compose.onNodeWithText("全部项目").performClick()
        compose.onAllNodesWithText("red · 交付").onLast().performClick()
        compose.onNodeWithText("任务甲").assertDoesNotExist()
        compose.onNode(hasSetTextAction()).performTextInput("甲")
        compose.onNodeWithText("无筛选结果").assertIsDisplayed()
        compose.onNode(hasSetTextAction()).performTextClearance()
        restore.emulateSavedInstanceStateRestore()
        compose.onNodeWithText("按名称").assertIsDisplayed()
        compose.onNodeWithText("任务甲").assertDoesNotExist()
        compose.onNodeWithText("任务乙").performClick()
        compose.runOnIdle {
            check(opened == red.id)
            state = state.copy(tasks = listOf(blue), taskIndexComplete = false)
        }
        compose.onNodeWithText("任务甲").assertDoesNotExist()
        compose.runOnIdle { state = state.copy(taskIndexComplete = true) }
        compose.onNodeWithText("任务甲").assertIsDisplayed()
    }

    @Test fun traceHeaderIdentifiesFailedTurnAndRevealsErrorAtBottom() {
        val info = json.parseToJsonElement("""{"id":"711d12dc0000","name":"worker.turn"}""").jsonObject
        val failed = json.parseToJsonElement("""{"id":"read","name":"read_file","level":"ERROR","statusMessage":"找不到文件"}""").jsonObject
        val row = TraceRow(TaskTraceBundle.Trace(trace = info, observations = listOf(failed)))
        compose.setContent {
            AppTheme {
                Column(Modifier.height(150.dp).verticalScroll(rememberScrollState())) {
                    androidx.compose.foundation.layout.Spacer(Modifier.height(130.dp))
                    TraceRowView(row, DateTimeFormatter.ISO_INSTANT)
                }
            }
        }
        val header = compose.onNode(hasText("1 项错误 · 711d12dc", substring = true) and hasStateDescription("已收起"))
        header.performScrollTo().performClick()
        compose.onNodeWithText("read_file").performScrollTo().performClick()
        compose.onNodeWithText("找不到文件", useUnmergedTree = true).assertIsDisplayed()
    }

    @Test fun traceOutputCanReachTextAfter32kAndReturn() {
        val output = "a".repeat(33 * 1024) + "最后一行🌿"
        compose.setContent { AppTheme { Column { TraceValue("输出", output) } } }
        compose.onNodeWithText("查看完整输出").performClick()
        compose.onNode(hasScrollToIndexAction()).performScrollToIndex(traceChunks(output).lastIndex)
        compose.onNodeWithText("最后一行🌿").assertIsDisplayed()
        compose.onNodeWithText("关闭").performClick()
        compose.onNodeWithText("查看完整输出").assertIsDisplayed()
    }

    @Test fun statusTextMeetsContrastOnBothPlainAndTintedSurfaces() {
        compose.setContent {
            AppTheme {
                val colors = MaterialTheme.colorScheme
                for (stage in TaskStage.entries) {
                    val ink = stage.color()
                    val tinted = ink.copy(alpha = .12f).compositeOver(colors.surface)
                    for (background in listOf(colors.surface, tinted)) {
                        val contrast = ColorUtils.calculateContrast(ink.toArgb(), background.toArgb())
                        check(contrast >= 4.5) { "$stage contrast $contrast" }
                    }
                }
                check(ColorUtils.calculateContrast(colors.tertiary.toArgb(), colors.primaryContainer.toArgb()) >= 4.5)
            }
        }
        compose.waitForIdle()
    }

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

    @OptIn(ExperimentalTestApi::class)
    @Test fun rapidKeyboardNavigationKeepsLastFocusedFileInView() {
        compose.setContent {
            AppTheme {
                val input = LocalInputModeManager.current
                LaunchedEffect(input) { input.requestInputMode(InputMode.Keyboard) }
                Column(Modifier.height(120.dp).verticalScroll(rememberScrollState())) {
                    repeat(12) { ArtifactRow(TaskFile("report-$it.md"), "开发", false) {} }
                }
            }
        }
        compose.onNodeWithText("report-0.md").performSemanticsAction(SemanticsActions.RequestFocus).assertIsFocused()
        compose.onRoot().performKeyInput { repeat(10) { pressKey(Key.Tab) } }
        compose.onNodeWithText("report-10.md").assertIsFocused().assertIsDisplayed()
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

    @Test fun selectedTabLineContrastsWithItsSurface() {
        var background = 0
        compose.setContent {
            AppTheme {
                background = MaterialTheme.colorScheme.surface.toArgb()
                androidx.compose.material3.Surface {
                    Column { Tabs(listOf("概要", "事件"), 0) {} }
                }
            }
        }
        val tab = compose.onNodeWithText("概要").assertIsSelected().assertHeightIsAtLeast(48.dp)
        val image = tab.captureToImage().toPixelMap()
        val line = image[image.width / 2, image.height - 2].toArgb()
        check(ColorUtils.calculateContrast(line, background) >= 3.0)
    }

    @Test fun aSingleParentUsesBothLanesForItsLongTitle() {
        val main = BoardTask("main", "main", "", "dev", "任务回归和历史记录同步问题修复与验证", "", "active", "leader", null, null)
        val left = main.copy(id = "left", taskId = "left", title = "检查交付物", parentTaskId = "main")
        val right = left.copy(id = "right", taskId = "right", title = "检查消息")
        compose.setContent { AppTheme { Column { TaskGraph(listOf(listOf(main), listOf(left, right)), main.id) {} } } }
        val parent = compose.onNodeWithText(main.title).assertIsSelected().getUnclippedBoundsInRoot()
        val first = compose.onNodeWithText(left.title).getUnclippedBoundsInRoot()
        val second = compose.onNodeWithText(right.title).getUnclippedBoundsInRoot()
        check(parent.left == first.left && kotlin.math.abs((parent.right - second.right).value) <= 1f)
        check(first.right < second.left && parent.bottom < first.top)
    }

    @Test fun topologyDragMovesBothAxesAndFitRestoresOrigin() {
        val node = BoardTask("main", "main", "", "dev", "主任务", "", "active", "leader", null, null)
        var clicks = 0
        compose.setContent {
            AppTheme {
                Column(Modifier.verticalScroll(rememberScrollState())) {
                    TaskGraph(listOf(listOf(node)), node.id) { clicks++ }
                    androidx.compose.foundation.layout.Spacer(Modifier.height(900.dp))
                }
            }
        }
        val graph = compose.onNodeWithTag("task.topology")
        val card = compose.onNodeWithText(node.title)
        val initial = card.getUnclippedBoundsInRoot()
        val top = graph.getUnclippedBoundsInRoot().top
        graph.performTouchInput { swipe(percentOffset(.85f, .85f), percentOffset(.55f, .45f), 350) }
        val moved = card.getUnclippedBoundsInRoot()
        check(moved.left < initial.left - 10.dp && moved.top < initial.top - 10.dp)
        check(graph.getUnclippedBoundsInRoot().top == top && clicks == 0)
        compose.onNodeWithText("适配").performClick()
        val reset = card.getUnclippedBoundsInRoot()
        check(kotlin.math.abs((reset.left + reset.right - initial.left - initial.right).value) <= 2f)
        check(reset.top == initial.top)
        card.performTouchInput { click() }
        compose.runOnIdle { check(clicks == 1) }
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
