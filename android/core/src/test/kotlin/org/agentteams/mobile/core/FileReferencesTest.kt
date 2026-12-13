package org.agentteams.mobile.core

import kotlinx.serialization.json.*
import kotlin.test.*

class FileReferencesTest {
    private val scope = FileReference.Scope("team", "blue")
    private val ref = FileReference("报告\".md", "teams/蓝/shared/docs/报告\".md", 27, scope)
    private val refs = listOf(ref)

    @Test fun dashboardTransportKeepsQuotedNamesAndOnlyHidesExactMatchingSuffix() {
        val body = referenceBody("核对", refs)
        assertEquals("""核对

引用的工作空间文件（请读取这些指定文件，不要重新选择文件）：
- 文件名："报告\".md"；团队工作空间 "blue"；文件键："teams/蓝/shared/docs/报告\".md"""".trimIndent(), body)
        val extra = messageRelations("parent", null).withReferences(refs)
        assertEquals("parent", extra.obj("m.relates_to")?.obj("m.in_reply_to")?.text("event_id"))
        val row = ChatMessage("root", "me", 1, body, extra)
        assertEquals(refs, row.fileRefs)
        assertEquals("核对", row.displayBody)
        assertEquals("核对", row.quotedBody)
        val mismatch = row.copy(body = body.replace("蓝", "绿"))
        assertEquals(mismatch.body, mismatch.displayBody)
        val legacy = row.copy(content = buildJsonObject {})
        assertEquals("核对", legacy.displayBody)
        assertEquals(ref.copy(size = null), legacy.fileRefs.single())
        assertTrue(legacy.copy(body = body + "\n原文").fileRefs.isEmpty())
        assertEquals("引用 1 个工作空间文件", referenceBody("", refs).substringBefore('\n'))
    }

    @Test fun capsBothWireShapesAndDoesNotGrantAnotherWorkspaceAccess() {
        val array = buildJsonArray {
            addJsonObject { put("key", 1) }
            addJsonObject { put("key", "other/报告.md"); put("size", "42") }
            repeat(25) { addJsonObject { put("key", "item-$it"); put("name", "a".repeat(400)) } }
        }
        val event = buildJsonObject { put("com.agentteams.file_refs", array) }
        val parsed = event.fileReferences()
        assertEquals(20, parsed.size)
        assertEquals(FileReference("报告.md", "other/报告.md"), parsed.first())
        assertEquals(256, parsed.last().name.length)
        val blue = Team("blue", "蓝")
        assertTrue(ref.belongsTo(blue))
        assertFalse(ref.belongsTo(Team("green", "蓝")))
        assertFalse(ref.copy(name = "other.txt").belongsTo(blue))
        assertFalse(ref.copy(key = "teams/蓝/shared/../" + ref.name).belongsTo(blue))
        assertFalse(ref.copy(workspace = FileReference.Scope("worker", "blue")).belongsTo(blue))
        assertFalse(ref.belongsTo(null))
        assertFalse(parsed.first().belongsTo(blue))
    }
}
