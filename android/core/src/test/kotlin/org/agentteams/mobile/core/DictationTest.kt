package org.agentteams.mobile.core

import kotlinx.coroutines.delay
import kotlinx.coroutines.test.runTest
import kotlin.test.*

class DictationTest {
    @Test fun reusePendingAndReplaceRevisedPrefix() = runTest {
        val calls = mutableListOf<String>()
        val live = LiveDictation(this) { calls.add(it); delay(100); it.replace("皮啊", "PR") }
        live.tick("提交皮啊") {}
        assertEquals("提交PR完成", live.finish("提交皮啊完成"))
        assertEquals(listOf("提交皮啊","完成"), calls)
        assertEquals("改成文档", live.preview("改成文档"))
    }

    @Test fun timeoutPreservesCompletedParts() = runTest {
        val live = LiveDictation(this) { if (it == "继续") delay(4000); it.replace("皮啊", "PR") }
        live.tick("皮啊") {}
        delay(10)
        assertEquals("PR继续", live.finish("皮啊继续"))
    }
}
