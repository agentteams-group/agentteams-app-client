package org.agentteams.mobile.core

import kotlinx.serialization.json.*
import kotlin.test.*

class TraceTest {
    private fun span(raw: String) = json.parseToJsonElement(raw).jsonObject

    @Test fun summaryGroupsWorkersAndDoesNotDoubleCountToolSpans() {
        val row = TraceRow(TaskTraceBundle.Trace(
            trace = span("""{"metadata":{"attributes":{"agentteams.worker.name":"a","agentteams.tool_calls":3}}}"""),
            observations = listOf(span("""{"type":"GENERATION","usage":{"total":20}}"""), span("""{"type":"TOOL"}"""))))
        val empty = TraceRow(TaskTraceBundle.Trace(trace = span("""{"userId":"b"}"""), observations = emptyList()))
        assertEquals(3L, row.toolCount())
        assertNull(empty.toolCount())
        assertEquals(listOf("a" to TraceUsage(40L, true), "b" to TraceUsage(null, false)),
            listOf(empty, row, row).workerUsage())
    }

    @Test fun tracesSortByRealStartAndDeduplicateOnlyWithinOneTrace() {
        val run = span("""{"id":"a","timestamp":"2026-12-12T22:30:41Z","name":"worker.turn"}""")
        val read = span("""{"id":"step","level":"ERROR","startTime":"2026-12-12T22:30:38Z","endTime":"2026-12-12T22:30:41Z"}""")
        val write = span("""{"id":"next","startTime":"2026-12-12T22:30:42Z","endTime":"2026-12-12T22:30:49.222Z"}""")
        val later = TaskTraceBundle.Trace(trace = span("""{"id":"b","name":"worker.turn"}"""),
            observations = listOf(span("""{"id":"step","startTime":"2026-12-12T22:30:50Z"}""")))
        val first = TaskTraceBundle.Trace(trace = run, observations = listOf(write, read, read))
        val rows = TaskTraceBundle(traces = listOf(later, first)).timeline()
        assertEquals(listOf("a", "b"), rows.map { it.trace.text("id") })
        assertEquals(listOf(read, write), rows.first().steps.map { it.data })
        assertEquals(11222L, rows.first().duration)
        assertEquals(1, rows.first().errors)
        assertEquals(1, rows.last().steps.size)
        assertNull(rows.last().duration)
    }

    @Test fun missingOrMalformedDatesDoNotProduceEpochDurations() {
        val missing = span("""{"startTime":"invalid","endTime":"2026-12-12T22:30:41Z"}""")
        val cancelled = span("""{"metadata":{"agentteams.outcome":"cancelled"}}""")
        val trace = TaskTraceBundle.Trace(trace = span("{}"), observations = listOf(missing, cancelled))
        val row = TaskTraceBundle(traces = listOf(trace)).timeline().single()
        assertNull(row.start)
        assertNull(row.duration)
        assertEquals(0, row.errors)
        assertEquals(2, row.steps.size)
        assertTrue(row.steps.all { it.elapsed == null })
    }

    @Test fun nativeOutputDisplaysTextWithoutLosingTheOriginalEnvelope() {
        val tool = span("""{"type":"TOOL","output":{"state":"success","content":[{"type":"text","text":"line 1\nline 2"}]}}""")
        val model = span("""{"type":"GENERATION","output":[{"role":"assistant","parts":[
            {"type":"reasoning","content":"internal"},{"type":"text","content":"done"}]}]}""")
        assertEquals("line 1\nline 2", tool.traceOutputText())
        assertEquals("success", tool.obj("output")?.text("state"))
        assertEquals("done", model.traceOutputText())
        assertNull(span("""{"type":"GENERATION","output":[{"parts":[{"type":"tool_call","name":"read"}]}]}""").traceOutputText())
        assertNull(span("""{"type":"TOOL","output":{"content":[{"type":"image"}]}}""").traceOutputText())
    }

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
