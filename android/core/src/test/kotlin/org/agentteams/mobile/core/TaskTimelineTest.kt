package org.agentteams.mobile.core

import org.junit.Test
import kotlin.test.*

class TaskTimelineTest {
    private val root = BoardTask("team/project/root", "root", "project", "team", "主任务", "项目", "completed", "leader", null, null)
    private val child = root.copy(id = "team/project/node", taskId = "node", parentTaskId = "root",
        title = "验收节点", executionRoomId = "!n:s", assignee = "tester", runId = "x517")
    private val all = listOf(child, root)

    @Test fun boardDurationUsesOnlyKnownIntervals() {
        val start = "2026-12-20T10:00:00Z"
        val end = "2026-12-20T10:33:55Z"
        val now = java.time.Instant.parse("2026-12-20T15:07:01Z")
        val task = root.copy(created = start, finished = end)
        assertEquals("33分55秒", task.boardElapsed(null, now))
        assertEquals("5:07:01", task.copy(status = "running", finished = null).boardElapsed(null, now))
        assertNull(root.boardElapsed(null, now))
        assertNull(task.copy(finished = null).boardElapsed(null, now))
        assertNull(task.copy(finished = "2026-12-19T10:00:00Z").boardElapsed(null, now))
        val detail = TaskMetadata(created_at = start, history = listOf(TaskMetadata.Transition(ts = end, to = "completed")))
        assertEquals("33分55秒", root.boardElapsed(detail, now))
        assertEquals("33分55秒", root.copy(status = "submitted").boardElapsed(detail.copy(submitted_at = end), now))
        assertNull(root.copy(status = "blocked").boardElapsed(detail, now))
        val blocked = detail.copy(history = listOf(TaskMetadata.Transition(ts = end, from = "active", to = "blocked")))
        assertEquals("33分55秒", root.copy(status = "blocked").boardElapsed(blocked, now))
    }

    @Test fun roomUpdatesRespectRouteScopeBaselineAndArchive() {
        val flow = json.decodeFromString<Workflow>("""{"project_id":"project","team_id":"team","title":"项目","status":"active",
            "source_room_id":"!a:s","reply_route":{"channel":"matrix","target_session":"room:!b:s"},
            "nodes":[{"id":"root","name":"主任务","status":"active"}]}""")
        val parent = flow.boardTasks.single()
        val other = child.copy(id = "other/project/node", teamId = "other", status = "active")
        val initial = RoomProgress().refresh(listOf(parent, child, other), emptySet())
        assertTrue(initial.pending.isEmpty())
        val next = initial.refresh(listOf(parent, child.copy(status = "active")), emptySet())
        assertEquals(setOf("!a:s", "!b:s"), next.pending.keys)
        assertEquals(setOf(root.id), next.pending["!b:s"])
        val read = next.read("!a:s")
        assertEquals(setOf("!b:s"), read.pending.keys)
        assertTrue(read.refresh(listOf(parent, child), setOf("!n:s")).pending.isEmpty())
        val unrelated = flow.copy(reply_route = json.decodeFromString("""{"channel":"other","target_session":"room:!b:s"}"""))
        assertFalse(unrelated.boardTasks.single().fromRoom("!b:s"))
    }

    @Test fun roomDeletionIncludesLinkedExecutionsButNotSourceRoomsOrOtherTeams() {
        val main = root.copy(executionRoomId = "!r:s", sourceRoomId = "!dm:s")
        val linked = child.copy(mainTaskId = main.taskId)
        val unrelated = linked.copy(teamId = "other")
        val tasks = listOf(main, linked, unrelated)
        assertEquals(listOf(main, linked), tasks.deletionTasks("!r:s"))
        assertEquals(listOf(linked, unrelated), tasks.deletionTasks("!n:s"))
        assertTrue(tasks.deletionTasks("!dm:s").isEmpty())
        for (status in listOf("submitted", "in_progress", "planned", "unknown")) {
            assertFalse(linked.copy(status = status).allowsRoomDeletion)
        }
        for (status in listOf("completed", "cancelled", "blocked", "revision")) {
            assertTrue(linked.copy(status = status).allowsRoomDeletion)
        }
    }

    @Test fun executionRoomUsesItsOnlyMainTaskRegardlessOfIndexOrder() {
        val team = Team("team")
        val main = root.copy(kind = "main", executionRoomId = "!r:s")
        val node = child.copy(kind = "execution", executionRoomId = "!r:s")
        val other = main.copy(teamId = "other", title = "另一个团队")
        assertEquals(main, team.roomTask(listOf(node, other, main), "!r:s"))
        assertNull(team.roomTask(listOf(node, other), "!r:s"))
        assertNull(team.roomTask(listOf(main, main.copy(taskId = "another")), "!r:s"))
        assertNull(team.roomTask(listOf(main), "!origin:s"))
    }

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

    @Test fun nestedStepsUseDirectParentWhileTraceKeepsMainTask() {
        val record = json.decodeFromString<TaskList.Record>("""{"task_id":"sub","team_id":"team","project_id":"project",
            "title":"对照日志","task_kind":"execution","parent_task_id":"node","main_task_id":"root","status":"in_progress"}""")
        val leaf = record.boardTask(null, null)
        val tasks = listOf(root, child, leaf, leaf.copy(teamId = "other", id = "other/project/sub"), child)
        assertEquals("node", leaf.parentTaskId)
        assertEquals("root", leaf.traceTaskId)
        assertEquals(listOf(child, leaf), root.subtasks(tasks))
        assertEquals(listOf(leaf), child.subtasks(tasks))
        assertEquals(root.subtasks(tasks), boardRows(tasks, emptySet(), "")[root])
        assertEquals(setOf(root, child, leaf), taskTopology(leaf, tasks).flatten().toSet())
    }

    @Test fun currentStepComesFromControllerStatusAndRespectsPrerequisites() {
        val waiting = child.copy(id = "wait", taskId = "wait", status = "planned", dependencies = listOf("node"))
        val main = root.copy(status = "in_progress")
        val active = child.copy(status = "in_progress")
        assertEquals(active, main.currentStep(listOf(waiting, active)))
        assertEquals(waiting, main.currentStep(listOf(waiting, child)))
        assertNull(main.currentStep(listOf(waiting)))
        assertNull(root.currentStep(listOf(active)))
        for ((status, stage) in mapOf("submitted" to TaskStage.REVIEW, "blocked" to TaskStage.BLOCKED, "revision" to TaskStage.REVISION)) {
            assertEquals(stage, main.currentStep(listOf(waiting, child.copy(status = status)))?.stage)
        }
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

    @Test fun reworkAddsHistoryWithoutIncreasingTheStepCount() {
        val replacement = json.decodeFromString<TaskList.Record>("""{"task_id":"new","team_id":"team","project_id":"project",
          "revision_of":"node","title":"修正","task_kind":"execution","main_task_id":"root","status":"completed"}""").boardTask(null, null)
        val previous = replacement.previousAttempt()!!
        assertEquals(child.id, previous.id)
        assertNull(previous.previousAttempt())
        val tasks = listOf(root, replacement)
        assertEquals(listOf(replacement), boardRows(tasks, emptySet(), "")[root])
        assertEquals(previous, tasks.previousAttemptById(child.id))
        assertNull(tasks.previousAttemptById("another/project/node"))
        assertNull(replacement.copy(revisionOf = "new").previousAttempt())
        assertNull(replacement.copy(revisionOf = "../other").previousAttempt())
        val detail = json.decodeFromString<TaskMetadata>("""{"task_id":"node","team_id":"team","project_id":"project",
          "title":"原始比对","status":"revision","main_task_id":"root","assigned_to":"tester"}""")
        assertEquals("原始比对", previous.withAttemptDetails(detail)?.title)
        assertNull(previous.withAttemptDetails(detail.copy(main_task_id = "different")))
        assertNull(previous.withAttemptDetails(detail.copy(status = "in_progress")))
    }

    @Test fun blockedReviewUsesTheMatchingSubmissionAndPreservesTheLeaderName() {
        val node = json.decodeFromString<TaskMetadata>("""{
          "status":"blocked","result_status":"BLOCKED","submission_id":"s1",
          "submitted_at":"2026-12-12T19:25:38.204110615Z","reviewed_at":"2026-12-12T19:25:59Z",
          "task_review":{"actor":"leader:dev-team-leader","submissionId":"s1","note":"缺少指定输入","status":"blocked"},
          "history":[{"action":"ack_task","to":"in_progress","ts":"2026-12-12T19:25:18Z"},
            {"action":"submit_task","to":"submitted","ts":"2026-12-12T19:25:38Z"},
            {"action":"review_task","actor":"leader:dev-team-leader","to":"blocked","ts":"2026-12-12T19:25:59Z"}]}""")
        assertEquals("0:00:20", node.executionTime)
        assertEquals("缺少指定输入", node.reviewNote)
        val event = taskEvents(root, null, mapOf(child to node)).first()
        assertEquals("leader:dev-team-leader", event.actorLabel)
        assertEquals("tester", event.copy(actor = "@tester:matrix.local:18080").actorLabel)
        assertEquals(node.reviewNote, event.note)
        assertNull(node.copy(submission_id = "different").reviewNote)
        assertNull(node.copy(status = "submitted").reviewNote)
        assertNull(taskEvents(root, null, mapOf(child to node.copy(reviewed_at = "2026-12-12T19:26:00Z"))).first().note)
        assertNull(node.copy(submitted_at = null).executionTime)
        assertNull(node.copy(submitted_at = "2026-12-12T19:20:00Z").executionTime)
    }

    @Test fun liveElapsedStopsWhenTaskIsWaitingForReviewOrBlocked() {
        val started = java.time.Instant.parse("2026-12-12T19:25:03Z")
        val active = TaskMetadata(created_at = started.toString(), status = "in_progress")
        assertEquals("0:01:01", active.activeElapsed(started.plusSeconds(61)))
        assertNull(active.activeElapsed(started.minusSeconds(1)))
        for (state in listOf("blocked", "revision", "submitted", "completed", "cancelled", "unknown")) {
            assertNull(active.copy(status = state).activeElapsed(started.plusSeconds(60)))
        }
        assertNull(active.copy(completed_at = started.toString()).activeElapsed(started.plusSeconds(60)))
    }

    @Test fun cancellationTimeAndReasonBelongOnlyToTheActualCancellation() {
        val meta = json.decodeFromString<TaskMetadata>("""{
            "status":"cancelled","cancel_reason":"验收结束","cancelled_at":"2026-12-12T19:30:21Z",
            "created_at":"2026-12-12T19:25:03Z","history":[
              {"action":"assign_task","to":"assigned","ts":"2026-12-12T19:25:17Z"},
              {"action":"cancel_task","to":"cancelled","actor":"admin","ts":"2026-12-12T19:30:21Z"}]}""")
        assertEquals("0:05:18", meta.elapsed)
        assertEquals(listOf("验收结束", null, null), taskEvents(root, meta, emptyMap()).map { it.note })
        assertNull(meta.copy(status = "in_progress").elapsed)
        assertNull(meta.copy(cancel_reason = " ").cancellationReason)
    }

    @Test fun recordedHistoryWinsOverSyntheticBoundaryEvents() {
        val meta = json.decodeFromString<TaskMetadata>("""{
            "created_at":"2026-01-01T01:00:00Z", "completed_at":"2026-01-01T00:00:00Z",
            "history":[{"ts":"2026-01-01T01:00:00Z","action":"task_created"}]}""")
        assertNull(meta.elapsed)
        assertEquals(1, taskEvents(root, meta, emptyMap()).count { it.label == "任务创建" })
    }
}
