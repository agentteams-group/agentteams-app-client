package org.agentteams.mobile

import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.util.UUID
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.*
import org.agentteams.mobile.core.*
import org.junit.Assert.*
import org.junit.Test

class RoomCacheTest {
    @Test fun reopenAndDeleteTaskHistory() = runBlocking {
        val dir = File(InstrumentationRegistry.getInstrumentation().targetContext.cacheDir, UUID.randomUUID().toString())
        try {
            val content = json.parseToJsonElement("""{"body":"完成","org.agentteams.run":{"blocks":[
                {"type":"thinking","content":"分析"},{"type":"tool_call","tool_name":"read","result":"完成"}]}}""").jsonObject
            val rows = (1..2020).map { i ->
                MatrixEvent("m.room.message", buildJsonObject { put("body","history $i") }, "m$i", "@a:s", i.toLong())
            }
            val edited = MatrixEvent("m.room.message", buildJsonObject {
                put("m.new_content", content)
                putJsonObject("m.relates_to") {
                    put("rel_type","m.replace")
                    put("event_id","m2020")
                }
            }, "update", "@a:s", 2021)
            val room = ChatRoom("task").ingest(rows + edited).copy(historyCursors = mapOf("m21" to "older"))
            MessageCache(dir).write("account", room.id, room.cachedHistory())
            val cache = MessageCache(dir)
            assertTrue(cache.read("other", setOf(room.id)).isEmpty())
            val saved = cache.read("account", setOf(room.id)).single()
            val restored = ChatRoom(room.id).ingest(listOf(rows.last(), edited)).restoreHistory(saved)
            assertEquals(2000, restored.messages.size)
            assertEquals("m21", restored.messages.first().id)
            assertEquals("older", restored.previousBatch)
            assertEquals(content, restored.messages.last().content)
            cache.write("account", room.id, null)
            assertTrue(cache.read("account", setOf(room.id)).isEmpty())
        } finally {
            dir.deleteRecursively()
        }
    }
}
