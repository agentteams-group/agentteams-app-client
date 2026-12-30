package org.agentteams.mobile.core

import kotlinx.serialization.json.Json
import org.junit.Test
import kotlin.test.*

class TaskWorkbenchTest {
    @Test fun historyContainsOnlyReadOnlyRoots() {
        val record = TaskList.Record("legacy-a", "旧任务", "blocked", task_kind = "history", legacy_status = "active",
            room_id = "!stale:s", main_task_id = "legacy-a")
        val page = TaskList(listOf(record, record.copy(task_kind = "main"), record.copy(task_id = "node")))
        assertEquals(listOf(record), page.history)
        assertEquals("active", page.history.single().legacy_status)
    }

    @Test fun onlyUntaggedPlansUseDiscovery() {
        val title = "制作 PPT 和视频并配乐"
        assertEquals(listOf(TaskWorkbench.PPT, TaskWorkbench.VIDEO, TaskWorkbench.MUSIC),
            TaskWorkbench.suggested(null, title, null))
        assertTrue(TaskWorkbench.suggested(emptyList(), title, null).isEmpty())
        assertEquals(listOf(TaskWorkbench.PPT), TaskWorkbench.suggested(listOf("ppt"), title, null))
        assertEquals(listOf(TaskWorkbench.DEVELOPMENT), TaskWorkbench.suggested(null, "修复登录崩溃", null))
        assertEquals(listOf(TaskWorkbench.MUSIC), TaskWorkbench.suggested(null, "短片配乐", null))
        assertTrue(TaskWorkbench.suggested(null, "整理清单", null, listOf(TaskFile("a.pdf"), TaskFile("s.mov", sensitive = true))).isEmpty())
        assertEquals(listOf(TaskWorkbench.VIDEO), TaskWorkbench.suggested(null, "清单", null, listOf(TaskFile("a.mov"))))
    }

    @Test fun detectSourceFilesWithoutTags() {
        for (name in listOf("x.kt", "x.swift", "x.vue", "x.jsx", "x.patch", "x.sql")) {
            assertEquals(listOf(TaskWorkbench.DEVELOPMENT),
                TaskWorkbench.suggested(null, "清单", null, listOf(TaskFile(name))))
        }
        assertTrue(TaskWorkbench.suggested(emptyList(), "x.swift", null).isEmpty())
    }

    @Test fun leaderSelectionAndDeliveries() {
        val meta = Json.decodeFromString<TaskMetadata>("""{"workbenches":["development","music","ppt","video","ppt","future"]}""")
        assertEquals(TaskWorkbench.entries.toList(), TaskWorkbench.selected(meta.workbenches))
        assertTrue(TaskWorkbench.selected(emptyList()).isEmpty())
        assertTrue(TaskWorkbench.selected(null).isEmpty())
        assertFalse(TaskWorkbench.DEVELOPMENT.accepts(TaskFile("report.md")))
        val names = listOf("src/app.tsx", "v2.PPTX", "a.mov", "audio.mix.FLAC")
        for ((kind, name) in TaskWorkbench.entries.zip(names)) {
            assertEquals(listOf(kind), TaskWorkbench.entries.filter { it.accepts(TaskFile(name)) })
            assertFalse(kind.accepts(TaskFile(name, sensitive = true)))
        }
    }
}
