package org.agentteams.mobile.core

import org.junit.Test
import kotlin.test.*

class TaskTimelineTest {
    private val root = BoardTask("team/project/root", "root", "project", "team", "主任务", "项目", "completed", "leader", null, null)
    private val child = root.copy(id = "team/project/node", taskId = "node", parentTaskId = "root",
        title = "验收节点", executionRoomId = "!n:s", assignee = "tester", runId = "x517")
    private val all = listOf(child, root)

    @Test fun boardFiltersChildrenWithoutFlatteningOrMixingProjects() {
        val orphan = child.copy(id = "other/project/node", teamId = "other")
        assertEquals(listOf(root), boardRows(all, emptySet(), "").keys.toList())
        for (query in listOf("验收", "tester", "X517", "project", "root")) {
            assertEquals(listOf(child), boardRows(all, emptySet(), query)[root])
        }
        assertEquals(setOf(root, orphan), boardRows(all + orphan, emptySet(), "").keys)
        assertTrue(boardRows(all, setOf("!n:s"), "").isEmpty())
        assertTrue(boardRows(all, emptySet(), "missing").isEmpty())
    }

    @Test fun timelineCombinesTimedNodeEventsWithOneCreationAndOneCompletion() {
        val main = json.decodeFromString<TaskMetadata>("""{
            "created_at":"2026-12-12T05:32:16Z","completed_at":"2026-12-12T06:01:01Z","result_status":"SUCCESS",
            "history":[{"action":"complete_task","ts":"2026-12-12T06:01:01Z","to":"completed"}],
            "task_origin":{"event_id":"event","room_id":"!source:s"}}""")
        val node = json.decodeFromString<TaskMetadata>("""{"history":[
            {"ts":"2026-12-12T05:34:42Z","seq":1,"to":"prepared","action":"prepare_task"},
            {"ts":"2026-12-12T05:34:42Z","seq":2,"to":"assigned","actor":"worker","note":"开始"},
            {"ts":"invalid","action":"noop"}
        ]}""")
        val events = taskEvents(root, main, mapOf(child to node))
        assertEquals(listOf("已完成", "已派发", "准备执行", "任务创建"), events.map { it.label })
        assertEquals(child, events[1].task)
        assertEquals("worker", events[1].actor)
        assertEquals("开始", events[1].note)
        assertEquals("0:28:45", main.elapsed)
        assertEquals("event", main.originEvent("!source:s"))
        assertNull(main.originEvent("!other:s"))
    }

    @Test fun recordedHistoryWinsOverSyntheticBoundaryEvents() {
        val meta = json.decodeFromString<TaskMetadata>("""{
            "created_at":"2026-01-01T01:00:00Z", "completed_at":"2026-01-01T00:00:00Z",
            "history":[{"ts":"2026-01-01T01:00:00Z","action":"task_created"}]}""")
        assertNull(meta.elapsed)
        assertEquals(1, taskEvents(root, meta, emptyMap()).count { it.label == "任务创建" })
    }
}
