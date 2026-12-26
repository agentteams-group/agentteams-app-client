package org.agentteams.mobile.core

import kotlinx.serialization.json.Json
import org.junit.Test
import kotlin.test.*

class TaskWorkbenchTest {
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
