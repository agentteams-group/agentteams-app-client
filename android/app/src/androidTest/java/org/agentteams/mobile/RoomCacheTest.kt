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
            val room = ChatRoom("task").ingest(listOf(MatrixEvent("m.room.message", content, "root", "@a:s", 1)))
            MessageCache(dir).write("account", room.id, room.cachedHistory())
            val cache = MessageCache(dir)
            assertTrue(cache.read("other", setOf(room.id)).isEmpty())
            val saved = cache.read("account", setOf(room.id)).single()
            assertEquals(content, saved.events.getValue("root").content)
            cache.write("account", room.id, null)
            assertTrue(cache.read("account", setOf(room.id)).isEmpty())
        } finally {
            dir.deleteRecursively()
        }
    }
}
