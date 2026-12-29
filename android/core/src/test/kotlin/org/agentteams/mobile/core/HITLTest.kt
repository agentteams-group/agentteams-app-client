package org.agentteams.mobile.core

import kotlinx.serialization.json.*
import org.junit.Test
import kotlin.test.*

class HITLTest {
    private fun message(content: String, sender: String = "@worker:s") = ChatMessage("request", sender, System.currentTimeMillis(), "Human input", json.parseToJsonElement(content).jsonObject)
    @Test fun antigravityReceiptsKeepTheCardAndPreserveOtherText() {
        fun event(status: String) = message("""{"org.agentteams.approval":{"version":1,"runtime":"antigravity",
            "request_id":"req","context_id":"turn","status":"$status","tool_name":"read",
            "reply_format":"com.agentteams.answer"}}""").copy(id=status,revisionId=status,body="read · $status")
        val pending = event("pending")
        val agents = setOf(pending.sender)
        for (status in listOf("approved","rejected","expired","cancelled")) {
            val receipt = event(status)
            val shown = visibleTimeline(listOf(pending,receipt),agents).single()
            assertTrue(shown.containsEvent(receipt.id))
            assertEquals(listOf(receipt),shown.decisionActivity)
            assertEquals(2,visibleTimeline(listOf(pending,receipt.copy(body="keep this comment")),agents).size)
            assertEquals(listOf(receipt),visibleTimeline(listOf(receipt),agents))
        }
    }

    @Test fun onlyRelatedApprovalProtocolMessagesCollapseIntoTheLoadedCard() {
        val request = message("""{"org.agentteams.approval":{"version":1,"runtime":"codex","request_id":"0",
            "context_id":"turn","status":"pending","tool_name":"mcp","reply_format":"com.agentteams.answer"}}""")
        val approval = Approval.parse(request, "room")!!
        val actor = "@alice:s"
        val data = approval.answerContent(true, actor)
        val answer = ChatMessage("response", actor, 2, "@worker 批准请求 0", data)
        val reference = ChatMessage(answer.id, actor, 2, answer.body, buildJsonObject {
            put("com.agentteams.answer", data.getValue("com.agentteams.answer"))
            putJsonObject("m.relates_to") { put("rel_type", "m.reference"); put("event_id", request.id) }
        })
        val receipt = message("""{"org.agentteams.approval":{"version":1,"runtime":"codex","request_id":"0",
            "context_id":"turn","status":"approved"}}""").copy(id = "receipt", revisionId = "receipt", body = "Codex approval 0: accept.")
        val agents = setOf(request.sender)
        val other = ChatMessage("other", actor, 3, "另外有个问题", buildJsonObject {})
        for (reply in listOf(answer, reference)) {
            val original = listOf(request, reply, other, receipt)
            val rows = visibleTimeline(original, agents)
            assertEquals(listOf(request.id, other.id), rows.map { it.id })
            assertTrue(rows.first().containsEvent(reply.id))
            assertTrue(rows.first().containsEvent(receipt.id))
            assertEquals(original, visibleTimeline(original, emptySet()))
            assertEquals(original.drop(1), visibleTimeline(original.drop(1), agents))
        }
        val mismatches = listOf(answer.copy(sender = "@other:s"), answer.copy(body = "保留我的批注"),
            answer.copy(relation = null), answer.copy(relation = buildJsonObject { put("rel_type", "m.reference"); put("event_id", "other") }),
            answer.copy(content = JsonObject(data + ("org.agentteams.task_artifact" to buildJsonObject {}))),
            answer.copy(content = JsonObject(data + ("url" to JsonPrimitive("mxc://s/image")))),
            receipt.copy(sender = "@other:s"), receipt.copy(body = "已处理，并补充说明"),
            receipt.copy(content = json.parseToJsonElement(receipt.content.toString().replace("turn", "other")).jsonObject))
        for (item in mismatches) assertEquals(listOf(request, item), visibleTimeline(listOf(request, item), agents))
    }

    @Test fun onlyExactStructuredCodexEnvelopeUsesCardInsteadOfFallbackCommands() {
        val request = message("""{"org.agentteams.approval":{"version":1,"runtime":"codex","request_id":"0",
            "context_id":"session:turn","status":"pending","tool_name":"mcp","reply_format":"com.agentteams.answer"}}""")
        val body = "Codex needs human input (0): Allow this tool?\nUse /approve 0, /reject 0, or /answer 0 text."
        fun parse(value: String) = Approval.parse(request.copy(body = value), "room")!!
        assertEquals("Allow this tool?", parse(body).prompt)
        assertNull(parse(body + " more details").prompt)
        assertNull(parse(body.replace("/reject 0", "/reject 1")).prompt)
        val approval = parse(body).copy(parameters = """{"serverName":"github","_meta":{"tool_params":{"owner":"team","repo":"app","issue_number":12}}}""")
        assertEquals("github · team/app #12", approval.scopeLabel)
        assertEquals("/tmp/a.txt", approval.copy(parameters = """{"file_path":"/tmp/a.txt"}""").scopeLabel)
        assertEquals("/work", approval.copy(parameters = """{"cwd":"/work"}""").scopeLabel)
        assertNull(approval.copy(parameters = "plain").scopeLabel)
    }

    @Test fun approvalUsesOnlyAdvertisedRiskAndDoesNotRepeatTheQwenPawSummary() {
        fun parse(level: String, body: String = "其他说明") = Approval.parse(message("""{"org.agentteams.approval":{
            "version":1,"runtime":"qwenpaw","request_id":"r","context_id":"ctx","reply_format":"com.agentteams.answer",
            "tool_name":"read","status":"pending","severity":"$level","risk_details":"只读访问"}}""").copy(body = body), "room")!!
        assertEquals("MEDIUM", parse(" warning ").severity)
        assertEquals("MEDIUM", parse("WARN").severity)
        for (level in listOf("LOW", "HIGH", "MEDIUM", "CRITICAL", "INFO")) assertEquals(level, parse(level.lowercase()).severity)
        assertNull(parse("unknown").severity)
        assertEquals("只读访问", parse("info").riskDetails)
        assertNull(parse("info", "只读访问\n\nRequest ID: `r`").riskDetails)
        assertNotNull(parse("info", "只读访问\n\nRequest ID: `other`").riskDetails)
    }

    @Test fun pendingDecisionRequiresCurrentRunAndResolvesOnlyOnMatchingReceipts() {
        val run = ChatExecution("input", "@worker:s", "running", startedAt = 10)
        val ask = message("""{"org.agentteams.run":{"version":"1","blocks":[{"type":"confirmation",
            "confirmation_id":"q","question":"继续吗","expires_at":100,"requested_of":"@me:s"}]}}""").copy(timestamp = 12)
        val approval = message("""{"org.agentteams.approval":{"version":1,"runtime":"codex","request_id":"7","context_id":"ctx:turn",
            "reply_format":"com.agentteams.answer","status":"pending","tool_name":"commandExecution","expires_at":200},
            "m.relates_to":{"m.in_reply_to":{"event_id":"input"}}}""").copy(id = "tool", timestamp = 11)
        val response = QuestionRequest.parse(ask, "!r:s").single().responseForTest()
        val answered = message("""{"org.agentteams.run":{"version":"1","blocks":[
            {"type":"confirmation","confirmation_id":"q","status":"answered"}]}}""").copy(id = "answered", timestamp = 14)
        fun pending(vararg messages: ChatMessage) =
            run.pendingDecisions("!r:s", messages.toList(), "@me:s", emptySet())
        assertTrue(pending(ask.copy(timestamp = 5), ask.copy(sender = "@worker:other")).isEmpty())
        assertTrue(pending(approval.copy(relation = null, timestamp = 1)).isEmpty())
        assertTrue(pending(approval.copy(relation = buildJsonObject { putJsonObject("m.in_reply_to") { put("event_id", "old") } })).isEmpty())
        assertEquals("等待答复", pending(ask).single().label)
        assertEquals("等待回执", pending(ask, response).single().label)
        assertEquals("等待审批", pending(approval, ask, response, answered).single().label)
        assertEquals("等待执行更新", pending(ask, response, answered).single().label)
        val progress = message("""{"org.agentteams.run":{"version":"1","run_id":"work","blocks":[{"type":"tool_call","status":"running"}]}}""")
            .copy(id = "step", timestamp = 15)
        assertTrue(pending(ask, answered, progress).isEmpty())
        assertEquals("等待执行更新", pending(ask, answered, progress.copy(sender = "@other:s")).single().label)
        assertEquals("等待执行更新", pending(ask, answered, progress.copy(timestamp = 10)).single().label)
        val receipt = message("""{"org.agentteams.approval":{"version":1,"runtime":"codex","request_id":"7",
            "context_id":"ctx:turn","status":"approved"}}""").copy(id = "ack", timestamp = 15)
        assertEquals("等待执行更新", pending(approval, receipt).single().label)
        val step = MatrixEvent("m.room.message", progress.content, "step", run.agentId, 11)
        val update = MatrixEvent("m.room.message", buildJsonObject {
            putJsonObject("m.relates_to") { put("rel_type", "m.replace"); put("event_id", "step") }
            put("m.new_content", json.parseToJsonElement(progress.content.toString().replace("running", "succeeded")))
        }, "updated", run.agentId, 16)
        fun revised(event: MatrixEvent) = ChatRoom("!r:s").ingest(listOf(step, event)).messages.single()
        assertTrue(pending(revised(update), approval, receipt).isEmpty())
        assertEquals("等待执行更新", pending(revised(update.copy(origin_server_ts = 13)), approval, receipt).single().label)
        assertEquals("等待执行更新", pending(revised(update.copy(sender = "@peer:s")), approval, receipt).single().label)
        assertEquals("等待答复", pending(approval, ask, receipt).single().label)
        assertTrue(run.copy(status = "completed").pendingDecisions("!r:s", listOf(approval, receipt), "@me:s", emptySet()).isEmpty())
        val submitted = setOf(Approval.parse(approval, "!r:s")!!.id)
        assertEquals("等待回执", run.pendingDecisions("!r:s", listOf(approval), "@me:s", submitted).single().label)
        assertTrue(run.copy(status = "stopped").pendingDecisions("!r:s", listOf(ask), "@me:s", emptySet()).isEmpty())
        assertTrue(run.copy(group = true, messageRunId = "group").pendingDecisions("!r:s", listOf(ask), "@me:s", emptySet()).isEmpty())
    }

    private fun QuestionRequest.responseForTest(): ChatMessage {
        val answer = copy(expiresAt = null).response(emptyMap(), mapOf("0" to "继续"), "@me:s")!!.second
        return ChatMessage("sent", "@me:s", 13, "继续", answer)
    }

    @Test fun approvalNeedsOriginalOwnerAndTurnForReceiptAndOtherDeviceDecision() {
        val raw = """{"org.agentteams.approval":{"version":1,"runtime":"codex","request_id":"7","context_id":"ctx:turn","reply_format":"com.agentteams.answer","status":"pending","tool_name":"commandExecution","expires_at":100}}"""
        val approval = assertNotNull(Approval.parse(message(raw), "!r:s"))
        assertFalse(approval.expired(99))
        assertTrue(approval.expired(100))
        val wrongVersion = raw.replace("\"version\":1", "\"version\":\"1\"")
        assertNull(Approval.parse(message(wrongVersion), "!r:s"))
        assertNull(Approval.parse(message(raw.replace("codex", "")), "!r:s"))
        assertNull(approval.receipt(listOf(message(wrongVersion.replace("pending", "approved")))))
        val accepted = message(raw.replace("pending", "approved"))
        assertNull(approval.receipt(listOf(accepted.copy(sender = "@other:s"))))
        assertNull(approval.receipt(listOf(message(raw.replace("pending", "approved").replace("ctx:turn", "ctx:other")))))
        assertEquals("approved", approval.receipt(listOf(accepted)))
        val answer = ChatMessage("answered", "@me:s", 2, "", approval.answerContent(false, "@me:s"))
        assertTrue(approval.sentBy("@me:s", listOf(answer)))
        val mismatched = answer.copy(content = json.parseToJsonElement(
            answer.content.toString().replace("@me:s", "@other:s")).jsonObject)
        assertFalse(approval.sentBy("@me:s", listOf(mismatched)))
        val malformed = answer.copy(content = json.parseToJsonElement(answer.content.toString().replace("rejected", "unknown")).jsonObject)
        assertFalse(approval.sentBy("@me:s", listOf(malformed)))
        fun relation(type: String) = buildJsonObject { put("rel_type", type); put("event_id", approval.eventId) }
        val reference = answer.copy(relation = relation("m.reference"))
        assertTrue(approval.sentBy("@me:s", listOf(reference)))
        assertFalse(approval.sentBy("@me:s", listOf(answer.copy(relation = relation("m.thread")))))
        assertFalse(approval.sentBy("@me:s", listOf(reference.copy(relation = buildJsonObject {
            put("rel_type", "m.reference"); put("event_id", approval.eventId)
            putJsonObject("m.in_reply_to") { put("event_id", "other") }
        }))))
        assertFalse(approval.copy(contextId = "another").sentBy("@me:s", listOf(reference)))
        assertFalse(approval.copy(contextId = "elsewhere").sentBy("@me:s", listOf(answer)))
        assertFalse(approval.sentBy("@me:elsewhere", listOf(answer)))
    }

    @Test fun questionReceiptIsLinkedWithoutHidingTheHumanReplyOrOtherMessages() {
        val ask = message("""{"org.agentteams.run":{"version":"1","blocks":[{"type":"confirmation",
            "tool_name":"ask_human","confirmation_id":"q","status":"pending","question":"交付格式"}]}}""")
        val agents = setOf(ask.sender)
        val request = QuestionRequest.parse(ask, "room").single()
        val (body, content) = request.response(emptyMap(), mapOf("0" to "PDF"), "@me:s")!!
        val response = ChatMessage("answer", "@me:s", 2, "@worker $body", content)
        assertEquals("PDF", response.questionAnswerTo(ask, agents))
        assertNull(response.questionAnswerTo(ask, emptySet()))
        assertNull(response.copy(sender = "@other:s").questionAnswerTo(ask, agents))
        assertNull(response.copy(body = "附言 $body").questionAnswerTo(ask, agents))
        assertNull(response.questionAnswerTo(null, agents))
        for (status in listOf("answered", "expired", "cancelled")) {
            val receipt = ChatMessage("receipt", ask.sender, 3, "Question $status", json.parseToJsonElement(
                """{"org.agentteams.run":{"version":"1","blocks":[{"type":"confirmation",
                "tool_name":"ask_human","confirmation_id":"q","status":"$status"}]}}""").jsonObject)
            val original = listOf(ask, response, receipt)
            val visible = visibleTimeline(original, agents)
            assertEquals(listOf(ask.id, response.id), visible.map { it.id })
            val compact = visible.compactAnsweredQuestions(response.sender, agents, original)
            assertEquals(if (status == "answered") 1 else 2, compact.size)
            assertTrue(compact.any { it.containsEvent(response.id) })
            assertEquals(visible, visible.compactAnsweredQuestions("@other:s", agents, original))
            assertEquals(response, visible.last())
            assertEquals(listOf(receipt), visible.first().decisionActivity)
            assertTrue(visible.first().containsEvent(receipt.id))
            assertEquals(status, request.receipt(original))
            assertEquals(original, visibleTimeline(original, emptySet()))
            assertEquals(original.drop(1), visibleTimeline(original.drop(1), agents))
            for (other in listOf(receipt.copy(sender = "@another:s"), receipt.copy(body = "保留附言"),
                receipt.copy(relation = buildJsonObject { put("rel_type", "m.thread"); put("event_id", "topic") }),
                receipt.copy(content = JsonObject(receipt.content + ("url" to JsonPrimitive("mxc://s/image")))),
                receipt.copy(content = json.parseToJsonElement(receipt.content.toString().replace("\"q\"", "\"other\"")).jsonObject))) {
                assertEquals(listOf(ask, other), visibleTimeline(listOf(ask, other), agents))
            }
        }
    }

    @Test fun codexAnswerPreservesTheFullOptionLabelAndDoesNotTreatItsTextAsADefault() {
        val input = message("""{"org.agentteams.run":{"version":"1","blocks":[{"type":"confirmation",
            "tool_name":"ask_human","confirmation_id":"codex-input-1","status":"pending","requested_of":"@me:s",
            "questions":[{"id":"format","question":"交付格式","options":[
              {"id":"PDF (推荐)","label":"PDF (推荐)","description":"以 PDF 格式交付"}]}]}]}}""")
        val request = QuestionRequest.parse(input, "!room:s").single()
        assertTrue(request.initialChoices().isEmpty())
        assertNull(request.response(mapOf("format" to setOf("PDF")), emptyMap(), "@me:s"))
        val (_, payload) = request.response(mapOf("format" to setOf("PDF (推荐)")), emptyMap(), "@me:s")!!
        val reply = payload.getValue("com.agentteams.answer").jsonObject
        val field = reply.getValue("responses").jsonArray.single().jsonObject
        assertEquals("format", field.text("id"))
        assertEquals("PDF (推荐)", field.getValue("selected").jsonArray.single().jsonPrimitive.content)
        val receipt = message("""{"org.agentteams.run":{"version":"1","blocks":[{"type":"confirmation",
            "tool_name":"ask_human","confirmation_id":"codex-input-1","status":"answered"}]}}""")
        assertEquals("answered", request.receipt(listOf(input, receipt)))
        assertTrue(QuestionRequest.parse(receipt, "!room:s").isEmpty())
    }

    @Test fun questionResponsesRequireExactlyOneInputModeAndRespectExpiry() {
        val request = QuestionRequest.parse(message("""{"org.agentteams.run":{"version":"1","blocks":[
          {"type":"confirmation","confirmation_id":"a","questions":[{"id":"q","question":"One?", "options":[{"id":"a","label":"Yes"},{"id":"b","label":"No"}]}]},
          {"type":"confirmation","confirmation_id":"b","questions":[{"id":"q","question":"Two?"}]}
        ]}}"""), "!r:s")
        assertEquals(2, request.size)
        val custom = mapOf("q" to "Other")
        assertNull(request.first().response(mapOf("q" to setOf("a")), custom, "@me:s"))
        assertNotNull(request.first().response(emptyMap(), custom, "@me:s"))
        assertNull(request.first().copy(expiresAt = 1L).response(emptyMap(), custom, "@me:s"))
        assertFalse(request.last().resolved(listOf(message("""{"org.agentteams.run":{"version":"1","blocks":[{"type":"confirmation","confirmation_id":"a","status":"cancelled"}]}}"""))))
    }

    @Test fun questionFallsBackToOriginalTimestampAndRejectsBlankOptionIds() {
        val raw = """{"org.agentteams.run":{"version":"1","blocks":[{"type":"confirmation","confirmation_id":"c",
            "expires_at":0,"question":"选择范围","options":[{"id":"team","label":"本团队"}]}]}}"""
        val original = message(raw)
        val request = QuestionRequest.parse(original, "!r:s").single()
        val deadline = original.timestamp + 30 * 60_000
        assertEquals(deadline, request.expiresAt)
        assertFalse(request.expired(deadline - 1))
        assertTrue(request.expired(deadline))
        val old = original.copy(timestamp = 10, revisionId = "later")
        val expired = QuestionRequest.parse(old, "!r:s").single()
        assertNull(expired.response(mapOf("0" to setOf("team")), emptyMap(), "@me:s"))
        val explicit = message(raw.replace("expires_at\":0", "expires_at\":100"))
        assertEquals(100L, QuestionRequest.parse(explicit, "!r:s").single().expiresAt)
        assertNotNull(request.response(mapOf("0" to setOf("team")), emptyMap(), "@me:s"))
        assertTrue(QuestionRequest.parse(message(raw.replace("team\"", " \"")), "!r:s").isEmpty())
    }

    @Test fun questionRecommendationsAndSubmittedAnswersStayBoundToTheirOriginalCard() {
        val question = message("""{"org.agentteams.run":{"version":"1","blocks":[
            {"type":"confirmation","confirmation_id":"q","question":"范围","options":[
            {"id":"all","label":"所有人"},{"id":"team","label":"本团队","recommended":true,"description":"仅限成员"}]}]}}""")
        val request = QuestionRequest.parse(question, "!r:s").single()
        assertEquals("仅限成员", request.questions.single().options.last().description)
        assertEquals(mapOf("0" to setOf("team")), request.initialChoices())
        val answer = request.response(request.initialChoices(),emptyMap(),"@me:s")!!
        val event = ChatMessage("other-device","@me:s",2,answer.first,answer.second,
            relation = buildJsonObject { put("rel_type","m.reference"); put("event_id",question.id) })
        assertEquals("本团队", request.submissions("@me:s", listOf(event)).singleOrNull()?.text("answer")?.substringAfter('\n'))
        assertNull(request.submissions("@me:elsewhere", listOf(event)).singleOrNull())
        assertNull(request.copy(sender = "@worker:other").submissions("@me:s", listOf(event)).singleOrNull())
        assertNull(request.copy(requestId = "r").submissions("@me:s", listOf(event)).singleOrNull())
        val retry = event.copy(id = "retry")
        val second = request.response(mapOf("0" to setOf("all")), emptyMap(), "@me:s")!!
        val conflict = event.copy(id = "second", content = second.second)
        assertEquals(1, request.submissions("@me:s", listOf(event, retry)).count())
        assertEquals(2, request.submissions("@me:s", listOf(event, retry, conflict)).count())
        assertTrue(request.sentBy("@me:s", listOf(event, conflict)))
        assertFalse(request.resolved(listOf(event)))
    }

    @Test fun newHarnessUsesStructuredApproval() {
        val approval = assertNotNull(Approval.parse(message("""{"org.agentteams.approval":{"version":1,"runtime":"future","reply_format":"com.agentteams.answer","request_id":"one","context_id":"ctx:1","status":"pending","tool_name":"shell"}}"""), "!room:s"))
        assertFalse(approval.command(true).startsWith("/"))
        val answer = approval.answerContent(true, "@human:s").obj("com.agentteams.answer")!!
        assertEquals("tool_approval", answer.text("kind"))
        assertEquals("ctx:1", answer.text("context_id"))
        assertEquals("@worker:s", answer.text("agent_id"))
    }
    @Test fun requestedUserAndReceiptsUseCompleteMatrixIdentity() {
        val input = message("""{"org.agentteams.run":{"version":"1","blocks":[{"type":"confirmation","payload":{"confirmation_id":"one","question":"Continue?","requested_of":"@human:s"}}]}}""")
        val request = QuestionRequest.parse(input, "!room:s").single()
        assertNull(request.response(emptyMap(), mapOf("0" to "yes"), "@human:elsewhere"))
        val answer = assertNotNull(request.response(emptyMap(), mapOf("0" to "yes"), "@human:s"))
        val own = ChatMessage("answer", "@human:s", 2, answer.first, answer.second)
        assertTrue(request.sentBy("@human:s", listOf(own)))
        val mismatched = own.copy(content = json.parseToJsonElement(
            own.content.toString().replace("@human:s", "@other:s")).jsonObject)
        assertFalse(request.sentBy("@human:s", listOf(mismatched)))
        val reference = own.copy(relation = buildJsonObject { put("rel_type", "m.reference"); put("event_id", input.id) })
        assertTrue(request.sentBy("@human:s", listOf(reference)))
        assertFalse(request.copy(eventId = "other").sentBy("@human:s", listOf(reference)))
        assertFalse(request.resolved(listOf(reference)))
        assertFalse(request.sentBy("@human:s", listOf(own.copy(sender = "@human:other"))))
        assertFalse(request.resolved(listOf(own)))
    }

    @Test fun questionAnswersKeepIDsOptionsAndReceiptOwnership() {
        val input = message("""{"org.agentteams.run":{"version":"1","blocks":[{"type":"confirmation","confirmation_id":"question-1","questions":[{"id":"multi","question":"Choose","multi_select":true,"options":[{"id":"a","label":"A"},{"id":"b","label":"B"}]},{"id":"free","question":"Explain"}]}]}}""")
        val request = QuestionRequest.parse(input, "!room:s").single()
        val result = assertNotNull(request.response(mapOf("multi" to setOf("b", "a")), mapOf("free" to "detail"), "@human:s"))
        assertTrue(result.first.contains("A；B"))
        assertEquals("question-1", result.second.obj("com.agentteams.answer")?.text("confirmation_id"))
        assertNull(request.response(mapOf("multi" to setOf("forged")), mapOf("free" to "detail"), "@human:s"))
        val receipt = """{"org.agentteams.run":{"version":"1","blocks":[{"type":"confirmation","confirmation_id":"question-1","status":"answered"}]}}"""
        assertFalse(request.resolved(listOf(message(receipt, "@other:s"))))
        assertTrue(request.resolved(listOf(message(receipt))))
    }
}
