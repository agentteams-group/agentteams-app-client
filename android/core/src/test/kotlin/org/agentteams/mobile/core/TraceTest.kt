package org.agentteams.mobile.core

import kotlinx.serialization.json.*
import kotlin.test.*

class TraceTest {
    private fun span(raw: String) = json.parseToJsonElement(raw).jsonObject

    @Test fun usageFallsBackPerFieldAndMarksIncompleteCalls() {
        val full = span("""{"usageDetails":{"input":8},"usage":{"input":7,"output":3}}""")
        val total = span("""{"usageDetails":{},"usage":{"total":15}}""")
        val partial = span("""{"usageDetails":{"output":9}}""")
        assertEquals("26 Token", traceTokens(listOf(full, total)))
        assertEquals("至少 20 Token · 部分未上报", traceTokens(listOf(full, partial)))
        assertEquals("至少 11 Token · 部分未上报", traceTokens(listOf(full, span("{}"))))
        assertEquals("Token 未上报", traceTokens(listOf(span("{}"))))
        assertEquals("0 Token", traceTokens(listOf(span("""{"usage":{"total":0}}"""))))
    }

    @Test fun nestedAttributesAndHttpFailuresMatchTheController() {
        val nested = span("""{"metadata":{"attributes":{"http.response.status_code":503,"gen_ai.operation.name":"execute_tool"}}}""")
        assertEquals("execute_tool", nested.traceField("gen_ai.operation.name"))
        assertEquals("HTTP 503", nested.traceFailure())
        assertEquals("已取消", span("""{"metadata":{"agentteams.outcome":"cancelled"}}""").traceFailure())
        assertNull(span("""{"metadata":{"attributes":{"agentteams.outcome":"error"},"agentteams.outcome":"ok"}}""").traceFailure())
        assertNull(span("""{"metadata":{"http.response.status_code":"200"}}""").traceFailure())
    }

    @Test fun longTracePreservesNewlinesAndSurrogatePairs() {
        val output = "甲".repeat(1023) + "🌿" + "正文\n".repeat(13000) + "终"
        val chunks = traceChunks(output)
        assertTrue(chunks.all { it.length <= 1024 && !it.last().isHighSurrogate() && !it.first().isLowSurrogate() })
        assertEquals(output, chunks.joinToString(""))
    }
}
