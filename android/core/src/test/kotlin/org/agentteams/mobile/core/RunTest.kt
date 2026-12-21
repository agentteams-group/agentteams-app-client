package org.agentteams.mobile.core

import kotlinx.serialization.json.*
import org.junit.Test
import kotlin.test.*

class RunTest {
    @Test fun toolProductLabelsFollowTheQualifiedSource() {
        fun step(name: String) = ToolStep(buildJsonObject {
            put("tool_name",name)
            putJsonObject("arguments") { put("action","invoke"); put("target","reviewer") }
        })
        for (name in listOf("github-dev-team.issue_read","mcp__github_agentteams_team__search_code",
            "release-github.find_case_pr","mcp__github-mcp-server__get_issue")) {
            assertEquals(ToolProduct.GITHUB,step(name).product)
            assertTrue(step(name).lineTitle.startsWith("GitHub · "))
        }
        for (name in listOf("a2a.invoke","a2a_invoke","mcp__teamharness__a2a")) {
            assertEquals(ToolProduct.A2A,step(name).product)
            assertEquals("A2A · 调用智能体 reviewer",step(name).lineTitle)
        }
        assertEquals(ToolProduct.BOT,step("spawn_agent").product)
        assertEquals(ToolProduct.MCP,step("mcp__docs__search").product)
        assertEquals(ToolProduct.MCP,step("mcp__notgithub__get").product)
        for (name in listOf("execute_command","exec_command","terminal","Bash")) assertTrue(step(name).isCommand)
    }

    @Test fun onlyFixedHealthNoticesGetAShortTitle() {
        val body = "AgentTeams Harness model check failed (network). Check the Harness model configuration and gateway connectivity. Diagnostic status: model-health.json."
        val m = ChatMessage("h", "@a:s", 1, body, buildJsonObject { put("msgtype", "m.notice") })
        assertEquals("模型健康检查失败", m.modelHealthTitle)
        assertNull(m.copy(body = "$body extra").modelHealthTitle)
        assertNull(m.copy(content = buildJsonObject { put("msgtype", "m.text") }).modelHealthTitle)
    }

    @Test fun assistantWakeAndOnlyItsOwnProgressStayOutOfChat() {
        val sender = "@manager:s"
        val room = "!room:s"
        fun wake(id: String, from: String, type: String = "m.notice") = MatrixEvent("m.room.message", buildJsonObject {
            put("body", "wake"); put("msgtype", type)
            putJsonObject("org.agentteams.coordination") {
                putJsonObject("channel_meta") {
                    put("sender_id", sender); put("agent_matrix_user_id", sender)
                    putJsonObject("teamharness_coordination") { put("kind", "assistant_digest") }
                }
            }
        }, id, from)
        fun progress(id: String, from: String, reminder: Boolean = false) = MatrixEvent("m.room.message", buildJsonObject {
            put("body", "progress"); put("org.agentteams.progress_only", true)
            put("org.agentteams.run_id", "codex:message:$room:wake")
            if (reminder) putJsonObject("org.agentteams.assistant_reminder") { put("recipient", "@admin:s") }
        }, id, from)
        val events = listOf(wake("wake", sender), wake("other", "@other:s"), wake("text", sender, "m.text"),
            progress("own", sender), progress("unrelated", "@other:s"), progress("real", sender, true))
        val chat = ChatRoom(room).let { it.copy(timeline = it.timeline.copy(events = events.associateBy { e -> e.event_id })) }
        assertEquals(setOf("other","text","unrelated","real"), chat.messages.map { it.id }.toSet())
        assertFalse(chat.timeline.visibleMessages(setOf(sender)).any { it.id == "wake" || it.id == "own" })
        assertTrue(chat.searchResults("wake", emptyList()).none { it.id == "wake" })
        assertEquals(6, chat.events.size)
    }

    @Test fun localFileMarkerFoldsOnlyIntoMatchingAgentUpload() {
        val marker = ChatMessage("note", "@agent:s", 1, "[File: file:///root/nacos%E8%B0%83%E7%A0%94.pptx]", buildJsonObject {
            put("msgtype", "m.text"); put("org.agentteams.run_id", "run")
            putJsonObject("m.relates_to") { put("rel_type", "m.thread"); put("event_id", "root") }
        })
        val file = ChatMessage("file", marker.sender, 3, "nacos调研.pptx", buildJsonObject {
            put("msgtype", "m.file"); put("url", "mxc://server/file")
        })
        val other = file.copy(id = "other", sender = "@other:s", timestamp = 2)
        val agents = setOf(marker.sender)
        assertEquals(2, visibleTimeline(listOf(marker, other), agents).size)
        val messages = listOf(marker, other, file)
        val rows = visibleTimeline(messages, agents)
        assertEquals(listOf("other", "file"), rows.map { it.id })
        assertTrue(rows.last().containsEvent(marker.id))
        assertEquals(3, visibleTimeline(messages).size)
    }

    @Test fun childCanReportItsNameAfterCreation() {
        fun call(name: String, status: String) = ToolStep(buildJsonObject {
            putJsonArray("subagents") { addJsonObject {
                put("id", "one"); put("name", name); put("status", status)
            } }
        })
        val created = call("", "created")
        val running = call("Raman", "running")
        assertEquals("已创建", subagentRows(listOf(created)).single().status)
        val row = subagentRows(listOf(created, running)).single()
        assertEquals("Raman", row.name)
        assertEquals(subagentRows(listOf(running)).single().avatar, row.avatar)
        assertEquals("工作中", row.status)
    }

    @Test fun sharedWaitGroupsByChildIdentity() {
        fun child(name: String, status: String = "running") = buildJsonObject {
            put("id", name); put("name", name); put("status", status)
        }
        fun call(vararg children: JsonObject) = ToolStep(buildJsonObject { put("subagents", JsonArray(children.toList())) })
        val groups = subagentRows(listOf(call(child("Hubble")), null, call(child("Bacon")),
            call(child("Hubble","completed"),child("Bacon"))))
        assertEquals(listOf(listOf(0,3),listOf(1),listOf(2,3)),groups.map { it.indices })
        assertEquals("已完成",groups.first().status)
        assertEquals("工作中",groups.last().status)
        assertNotEquals(groups.first().avatar,groups.last().avatar)
        assertEquals("4 步 · 3 次工具 · 1 个子智能体工作中", processCounts(groups, 4, 3, true))
        assertEquals("4 步 · 3 次工具 · 2 个子智能体", processCounts(groups, 4, 3, false))
    }
    @Test fun namedSubagentProgressUsesTheSharedActionAndTarget() {
        val call = ToolStep(buildJsonObject {
            put("tool_name", "Agent")
            put("subagent_action", "spawn_agent")
            put("subagent_target", "Reviewer · 扫描目录")
            put("status", "running")
        })
        assertEquals("创建子智能体", call.action)
        assertEquals("Reviewer · 扫描目录", call.target)
        assertTrue(call.running)
    }
    @Test fun compactTimingKeepsPrecisionAndEstimationForDetails() {
        fun call(ms: Long, estimated: Boolean = false) = ToolStep(buildJsonObject {
            put("started_at", 1600000000000L); put("finished_at", 1600000000000L + ms)
            put("timing_estimated", estimated)
        })
        assertNull(call(-1).durationLabel)
        assertNull(call(0).durationLabel)
        assertEquals("≈4ms", call(4, true).durationLabel)
        assertEquals("≈0.2s", call(201, true).durationLabel)
        assertEquals("4ms", call(4).durationLabel)
        assertEquals("99ms", call(99).durationLabel)
        assertEquals("0.1s", call(100).durationLabel)
        assertEquals("0.2s", call(150).durationLabel)
        assertEquals("1.0s", call(997).durationLabel)
        assertTrue(call(997, true).timingEstimated)
        assertEquals(997L, call(997).durationMs)
    }

    @Test fun publishedWorkerReplyKeepsToolsInTheSameRow() {
        fun message(id: String, sender: String, type: String) = ChatMessage(id, sender, id.toLong(), "正文", buildJsonObject {
            put("msgtype", "m.text")
            put("org.agentteams.progress_only", true)
            if (type == "text") put("org.agentteams.reply_txn", "task-reply:one")
            putJsonObject("org.agentteams.run") {
                put("version", "1"); put("run_id", "task:example:1")
                putJsonArray("blocks") { addJsonObject {
                    put("type", type)
                    if (type == "end") put("kind", "completed") else put("text", "正文")
                } }
            }
        })
        val tool = message("1", "@a:s", "tool_call")
        val other = message("2", "@b:s", "tool_call")
        val reply = message("3", "@a:s", "text")
        val handoff = ChatMessage("4", "@a:s", 4, "交接下一节点", JsonObject(emptyMap()))
        val rows = visibleTimeline(listOf(tool, other, reply, handoff), setOf(tool.sender, other.sender))
        assertEquals(listOf("2", "3", "4"), rows.map { it.id })
        assertEquals("1", rows[1].previewId)
        assertTrue(rows[1].containsEvent(tool.id))
        assertEquals("正文", rows[1].body)

        val end = message("5", "@a:s", "end")
        val joined = visibleTimeline(listOf(tool, end, reply), setOf(tool.sender)).single()
        assertTrue(joined.completed)
        assertTrue(joined.containsEvent(end.id))
        assertEquals(tool.id, joined.runProcess?.id)
    }

    private fun delivery(id: String, target: String, uri: String) =
        ChatMessage(id, "@leader:s", 2, "testing.md", buildJsonObject {
            put("msgtype", "m.file"); put("url", uri); put("filename", "testing.md")
            putJsonObject("m.relates_to") { put("rel_type", "com.agentteams.attachment"); put("event_id", target) }
            putJsonObject("org.agentteams.task_artifact") {
                put("taskId", "exec"); put("kind", "output"); put("name", "reports/testing.md")
            }
        })

    @Test fun lateReportGroupsOnlySameSenderFilesAndRetainsLookupAfterEdits() {
        val report = ChatMessage("report", "@leader:s", 1, "执行完毕", buildJsonObject {}, sourceIds = setOf("edit"))
        val first = delivery("a", "edit", "mxc://s/a")
        val second = delivery("b", "report", "mxc://s/b")
        val duplicate = first.copy(id = "retry")
        val other = first.copy(id = "external", sender = "@human:s")
        assertEquals(listOf(first), visibleTimeline(listOf(first)))
        val shown = visibleTimeline(listOf(first, report, other, second, duplicate))
        assertEquals(listOf("report", "external"), shown.map { it.id })
        assertEquals(listOf(first, second), shown.first().relatedFiles)
        for (id in listOf("a", "b", "retry", "edit")) assertTrue(shown.first().containsEvent(id))
        assertEquals(listOf(second), visibleTimeline(listOf(report, second)).single().relatedFiles)
    }

    @Test fun artifactOwnerMustMatchSourceOrExecutionRoomUnambiguously() {
        val file = delivery("file", "parent", "mxc://s/file")
        val task = BoardTask("team//exec", "exec", "", "team", "验证", "", "completed", "tester", "!run:s", null,
            executionRoomId = "!run:s", sourceRoomId = "!dm:s")
        val duplicate = task.copy(teamId = "blue", id = "blue//exec")
        assertEquals(task, file.artifactOwner("!run:s", listOf(task)))
        assertEquals(task, file.artifactOwner("!dm:s", listOf(task)))
        assertNull(file.artifactOwner("!other:s", listOf(task)))
        assertNull(file.artifactOwner("!dm:s", listOf(task, duplicate)))
        assertNull(file.copy(content = buildJsonObject {}).artifactOwner("!dm:s", listOf(task)))
    }

    @Test fun sensitiveNoticesOnlyUsePinnedTaskFilesAndKeepDistinctVersions() {
        val report = ChatMessage("report", "@leader:s", 1, "完成", buildJsonObject {})
        val task = BoardTask("team//exec", "exec", "", "team", "验证", "", "completed", "tester", "!run:s", null, executionRoomId = "!run:s")
        fun notice(id: String, version: String = "b".repeat(64), name: String = "output/token.md", url: Boolean = false) =
            ChatMessage(id, report.sender, 2, "请确认后查看", buildJsonObject {
                put("msgtype", if (url) "m.image" else "m.notice")
                if (url) put("url", "mxc://s/wrong")
                putJsonObject("m.relates_to") { put("rel_type", "com.agentteams.attachment"); put("event_id", "report") }
                putJsonObject("org.agentteams.task_artifact") {
                    put("taskId", "exec"); put("team", "team"); put("kind", "output"); put("name", name)
                    put("sensitive", true); put("artifactId", "a".repeat(64)); put("version", version)
                }
            })
        val first = notice("a")
        val next = notice("b", "c".repeat(64), url = true)
        assertTrue(first.flaggedArtifact!!.sensitive)
        assertNull(next.attachment)
        assertEquals(task, first.artifactOwner("!run:s", listOf(task)))
        assertNull(first.artifactOwner("!run:s", listOf(task.copy(teamId = "other"))))
        assertNull(first.artifactOwner("!else:s", listOf(task)))
        assertFalse(notice("bad", "abc", url = true).hasFile)
        assertFalse(notice("bad", name = "../token.md").hasFile)
        val shown = visibleTimeline(listOf(report, first, notice("retry"), next, first.copy(id = "other", sender = "@other:s")))
        assertEquals(listOf("report", "other"), shown.map { it.id })
        assertEquals(listOf(first, next), shown.first().relatedFiles)
        assertTrue(shown.first().containsEvent("retry"))
    }

    @Test fun taskFailureInsideMcpReceiptOverridesSuccessAndRetainsReason() {
        val call = ToolStep(buildJsonObject {
            put("tool_name", "teamharness.task")
            put("status", "succeeded")
            putJsonObject("arguments") { put("action", "create"); put("title", "QA") }
            putJsonObject("result") {
                putJsonArray("content") { addJsonObject {
                    put("type", "text")
                    put("text", """{"ok":false,"message":"invalid input","error":"bad_id"}""")
                } }
            }
        })
        assertEquals("创建任务", call.action)
        assertEquals("QA", call.target)
        assertTrue(call.failed)
        assertEquals("失败", call.statusLabel(false))
        assertEquals("invalid input", call.summary)
    }

    @Test fun shellRowsShowTheFirstCommandWithoutAToolPrefix() {
        for (name in listOf("Bash", "exec", "exec_command", "execute-command", "executeCommand", "execute_shell_command", "shell")) {
            val step = ToolStep(buildJsonObject {
                put("tool_name", name)
                putJsonObject("args") { put("command", "echo ok\necho more"); put("title", "summary") }
            })
            assertTrue(step.isCommand)
            assertEquals("echo ok", step.lineTitle)
        }
        assertEquals("pwd", ToolStep(buildJsonObject { put("tool_name", "bash"); put("arguments", "pwd") }).lineTitle)
        assertEquals("运行命令", ToolStep(buildJsonObject {
            put("tool_name", "bash"); put("arguments", "pwd"); put("status", "failed")
        }).lineTitle)
        assertFalse(ToolStep(buildJsonObject { put("tool_name", "mcp__example__shell") }).isCommand)
    }

    @Test fun toolStatusDoesNotInferCompletionFromOutput() {
        val step = ToolStep(buildJsonObject {
            put("tool_name", "bash")
            put("args", """{"command":"echo ok"}""")
            put("started_at", 1801); put("finished_at", 2099)
            putJsonObject("result") { put("output", "ok\nmore details") }
            put("status", "in_progress")
        })
        assertEquals("运行命令", step.action)
        assertEquals("echo ok", step.target)
        assertEquals("ok", step.summary)
        assertEquals(298L, step.durationMs)
        assertEquals("进行中", step.statusLabel(true))
        assertEquals("结果未确认", step.statusLabel(false))
        val unknown = ToolStep(buildJsonObject { put("tool_name", "thread"); put("result", "ok") })
        assertEquals("工具调用", unknown.action)
        assertEquals("ok", unknown.summary)
    }

    @Test fun toolCategoriesUseExplicitNamesAndReadOnlyKnownTargets() {
        val cases = mapOf("read_file" to "读取文件", "write_file" to "写入文件", "apply_patch" to "应用补丁",
            "web-search" to "网页搜索", "github.issue_read" to "外部工具", "list_directory" to "列出目录")
        for ((name, action) in cases) {
            val step = ToolStep(buildJsonObject {
                put("tool_name", name)
                put("status", "completed")
                putJsonObject("arguments") { put("path", "a.md"); put("token", "hidden") }
            })
            assertEquals(action, step.action)
            assertEquals("a.md", step.target)
            assertEquals("已完成", step.statusLabel(false))
        }
    }

    @Test fun mcpSummariesUseExplicitOperationsAndDistinguishPartialResults() {
        fun step(name: String, text: String, path: String? = null) = ToolStep(buildJsonObject {
            put("tool_name", name); put("status", "succeeded")
            if (path != null) putJsonObject("arguments") { put("path", path) }
            putJsonObject("result") {
                putJsonArray("content") { addJsonObject { put("type", "text"); put("text", text) } }
            }
        })
        val partial = step("github-dev-team.search_code", """{"total_count":0,"items":[],"incomplete_results":true}""")
        assertEquals("搜索代码", partial.action)
        assertEquals("找到 0 项，结果不完整", partial.summary)
        assertEquals("搜索拉取请求", step("github-agentteams-team.search_pull_requests", "{}").action)
        assertEquals("外部工具", step("other.search_code", "{}").action)
        assertEquals("读取文件", step("github-dev-team.get_file_contents", "ok", "a.kt").action)
        assertEquals("列出目录", step("github-dev-team.get_file_contents", "[]", ".").action)
        assertEquals("写入文件", step("github-dev-team.create_or_update_file", "ok").action)
        val written = step("github-dev-team.push_files", """{"ref":"refs/heads/feature"}""")
        assertEquals("批量写入文件", written.action)
        assertEquals("分支 · feature", written.summary)
        val cut = ToolStep(buildJsonObject {
            put("tool_name", "github-dev-team.get_file_contents")
            putJsonObject("result") { put("truncated", true); put("preview", """{"_meta":null,"content":[""") }
        })
        assertEquals("结果已截断，展开查看片段", cut.summary)
        assertEquals("结果未确认", cut.statusLabel(false))
    }

    @Test fun taskActionReceiptDoesNotConflateSubmissionAndAcceptance() {
        fun step(action: String, result: String) = ToolStep(buildJsonObject {
            put("tool_name", "teamharness.task"); put("status", "succeeded")
            putJsonObject("arguments") { put("action", action); put("taskId", "task-1") }
            putJsonObject("result") { put("structuredContent", json.parseToJsonElement(result)) }
        })
        val submitted = step("submit", """{"task":{"status":"submitted"}}""")
        assertEquals("task-1", submitted.target)
        assertEquals("已提交，待验收", submitted.summary)
        assertEquals("验收通过", step("accept", """{"review":{"accepted":true}}""").summary)
        assertEquals("待返工", step("reject", """{"review":{"accepted":false},"mainProjection":"applied","replacementTaskId":"new"}""").summary)
        assertEquals("主任务已完结", step("complete", """{"task":{"status":"completed"}}""").summary)
        assertEquals("2 个文件", step("files_list", """{"taskId":"task-1","files":[{},{}]}""").summary)
        assertNull(step("files_list", """{"taskId":"other","files":[{},{}]}""").summary)
        assertEquals("bad", step("accept", """{"ok":false,"message":"bad","review":{"accepted":true}}""").summary)
        assertNull(step("accept", """{}""").summary)
    }

    @Test fun harnessDeliveryRequiresAReceiptAndDoesNotExposeWorkspacePaths() {
        fun step(tool: String, action: String, receipt: String) = ToolStep(buildJsonObject {
            put("tool_name", "mcp__teamharness__${tool}")
            put("status", "succeeded")
            putJsonObject("arguments") { put("action", action); put("path", "/workspace/private/deck.pptx") }
            putJsonObject("result") { put("structuredContent", json.parseToJsonElement(receipt)) }
        })
        val failed = step("message", "send", """{"ok":false,"message":"投递失败"}""")
        assertTrue(failed.failed)
        assertEquals("投递失败", failed.summary)
        assertNull(step("message", "send", """{"ok":true,"dryRun":true,"messageId":"${'$'}fake"}""").summary)
        assertNull(step("message", "send", """{"ok":true}""").summary)
        assertEquals("已发送到会话", step("message", "send", """{"ok":true,"messageId":"${'$'}event"}""").summary)
        val file = step("artifact", "publish_file", """{"ok":true,"artifact":{"status":"published","eventId":"${'$'}file","filename":"/workspace/private/deck.pptx"}}""")
        assertNull(file.target)
        assertEquals("deck.pptx", file.summary)
    }

    @Test fun reviewDraftKeepsSelectedIssueOrderAndOriginalEvent() {
        val report = Json.parseToJsonElement("""{"round":2,"verdict":"revision_needed","issues":[
            {"id":"a","severity":"suggestion","anchor":"test.kt"},
            {"id":"b","severity":"blocker","repro":"run","owner_node":"qa"}
        ]}""").jsonObject
        assertNull(report.reviewDraft("event", setOf("stale")))
        assertNull(report.reviewDraft("event", setOf("a", "stale")))
        assertEquals("【修复派单 · 第 2 轮】\n请处理以下 1 个审查问题（原报告事件 event）：\n\n1. [阻断] b\n   复现：run\n   责任节点：qa",
            report.reviewDraft("event", setOf("b")))
    }

    @Test fun reviewDraftUsesTheSameFallbackIdAsTheCardForAnEmptyAnchor() {
        val report = Json.parseToJsonElement("""{"round":1,"verdict":"pass","issues":[
            {"id":"first","severity":"suggestion","anchor":"","repro":"","owner_node":""}
        ]}""").jsonObject
        assertEquals("1. [建议] first", report.reviewDraft("event", setOf("first"))?.substringAfter("\n\n"))
    }

    @Test fun invalidRunVersionCannotReplaceBodyWithReviewActions() {
        val report = Json.parseToJsonElement("""{"type":"review.report","round":1,"verdict":"blocked",
            "issues":[{"id":"a","severity":"blocker"}]}""")
        fun parse(version: JsonElement?) = message("正文") {
            putJsonObject("org.agentteams.run") {
                if (version != null) put("version", version)
                putJsonArray("blocks") { add(report) }
            }
        }
        assertEquals(report, parse(JsonPrimitive("1")).blocks.single())
        for (invalid in listOf(JsonPrimitive("2"), JsonPrimitive(1), JsonPrimitive(0),
            JsonPrimitive(false), JsonArray(emptyList()), buildJsonObject {})) {
            val result = parse(invalid)
            assertTrue(result.blocks.isEmpty(), "unexpected review for version $invalid")
            assertEquals("正文", result.displayBody)
        }
    }

    @Test fun reviewActionsUseOnlyTheFieldsForThatProtocolVersion() {
        val current = Json.parseToJsonElement("""{"type":"review.report","round":2,"verdict":"blocked",
            "issues":[{"id":"current","severity":"blocker"}]}""").jsonObject
        val old = JsonObject(current + ("round" to JsonPrimitive(1)))
        fun parse(version: JsonElement?, block: JsonObject) = message("正文") {
            putJsonObject("org.agentteams.run") {
                if (version != null) put("version", version)
                putJsonArray("blocks") { add(block) }
            }
        }.blocks
        val legacy = buildJsonObject { put("type", "review.report"); put("payload", old) }
        for (v in listOf(null, JsonNull, JsonPrimitive("0"))) {
            assertEquals(legacy, parse(v, legacy).single())
            assertTrue(parse(v, current).isEmpty())
        }
        val v1 = JsonPrimitive("1")
        assertTrue(parse(v1, legacy).isEmpty())
        val mixed = JsonObject(current + ("payload" to old))
        assertEquals(current, parse(v1, mixed).single())
    }

    @Test fun invalidReviewBlocksFallBackToBodyWithoutHidingOtherBlocks() {
        val issue = """{"id":"i","severity":"suggestion"}"""
        val valid = """{"type":"review.report","round":2,"verdict":"pass","issues":[$issue,{}]}"""
        fun parsed(vararg blocks: String) = message("original") {
            putJsonObject("org.agentteams.run") {
                put("version", "1")
                putJsonArray("blocks") { blocks.forEach { add(Json.parseToJsonElement(it)) } }
            }
        }
        val report = parsed(valid).blocks.single()
        assertEquals(listOf("i"), report.reviewIssues.map { it.text("id") })
        for (bad in listOf(valid.replace("pass", "unknown"), valid.replace("2", "-1"),
                valid.replace("2", "\"2\""), valid.replace(issue, "null"))) {
            val data = Json.parseToJsonElement(bad).jsonObject
            assertNull(data.reviewDraft("original", setOf("i")))
            assertTrue(parsed(bad).blocks.isEmpty())
            assertEquals(listOf(report), parsed(bad, valid).blocks)
        }
        val duplicates = parsed(valid.replace("{}", issue)).blocks.single()
        assertNull(duplicates.reviewDraft("original", setOf("i")))
    }

    private fun message(id: String, sender: String = "@bot:a", body: JsonObjectBuilder.() -> Unit) =
        ChatMessage(id, sender, 1, id, buildJsonObject(body))

    @Test fun qwenPlaceholderFoldsOnlyIntoItsOwnAgentStep() {
        val root = message("root") {
            put("msgtype", "m.notice"); put("org.agentteams.run_id", "qwenpaw:abc")
            put("org.agentteams.progress_only", true)
        }.copy(body = "处理中...")
        val step = message("step") {
            putJsonObject("org.agentteams.run") {
                put("version", "1"); put("run_id", "qwenpaw:abc")
                putJsonArray("blocks") { addJsonObject {
                    put("type", "tool_call"); put("tool_name", "read_file")
                    putJsonObject("arguments") { put("file_path", "/tmp/report.txt") }
                } }
            }
        }
        val agents = setOf(root.sender)
        assertEquals(listOf(root), visibleTimeline(listOf(root), agents))
        val row = visibleTimeline(listOf(root, step), agents).single()
        assertTrue(row.containsEvent(root.id))
        assertEquals(step.id, row.id)
        assertEquals("/tmp/report.txt", ToolStep(row.blocks.single()).target)
        val marker = root.copy(body = "已完成", editedAt = 9, revisionId = "revision", sourceIds = setOf("revision"))
        val ended = visibleTimeline(listOf(marker, step), agents).single()
        assertTrue(ended.containsEvent("revision"))
        assertEquals(2, visibleTimeline(listOf(marker.copy(body = "已完成，供审核"), step), agents).size)
        assertEquals(2, visibleTimeline(listOf(root.copy(body = "已完成"), step), agents).size)
        for (other in listOf(root.copy(sender = "@peer:a"), root.copy(body = "处理中，请稍等"),
            root.copy(content = buildJsonObject { put("org.agentteams.run_id", "other") }))) {
            assertEquals(2, visibleTimeline(listOf(other, step), agents).size)
        }
        assertEquals(2, visibleTimeline(listOf(root, step)).size)
    }

    @Test fun qwenEditedAnswerKeepsThreadThoughtsAndRoomToolsInTheSameProcess() {
        fun event(id: String, body: JsonObjectBuilder.() -> Unit) =
            MatrixEvent("m.room.message", buildJsonObject(body), id, "@bot:a", id.toLong() * 1000)
        val run = "qwenpaw:deploy"
        val root = event("1") {
            put("msgtype","m.notice"); put("body","处理中..."); put("org.agentteams.run_id",run)
            put("org.agentteams.progress_only",true)
        }
        fun step(id: String, thread: String? = null) = event(id) {
            put("msgtype","m.notice"); put("org.agentteams.progress_only",true)
            if (thread != null) putJsonObject("m.relates_to") { put("rel_type","m.thread"); put("event_id",thread) }
            putJsonObject("org.agentteams.run") {
                put("run_id",run)
                putJsonArray("blocks") { addJsonObject {
                    put("type",if (thread == null) "tool_call" else "thinking")
                    put("tool_call_id",id)
                    if (id == "3") { put("started_at", 3000); put("finished_at", 3083); put("status", "succeeded") }
                } }
            }
        }
        val final = event("6") {
            putJsonObject("m.relates_to") { put("rel_type","m.replace"); put("event_id","1") }
            putJsonObject("m.new_content") {
                put("msgtype","m.text"); put("body","小队部署完成"); put("org.agentteams.run_id",run)
                put("org.agentteams.progress_only",false)
            }
        }
        val agents = setOf(root.sender)
        fun rows(vararg entries: MatrixEvent) = RoomTimeline(entries.associateBy { it.event_id }).visibleMessages(agents)
        val progress = listOf(root,step("2","1"),step("3"),step("4","1"),step("5"))
        val live = rows(*progress.toTypedArray()).single()
        val result = rows(*progress.toTypedArray(), final).single()
        assertEquals("小队部署完成", result.body)
        assertEquals(live.previewId ?: live.id, result.previewId ?: result.id)
        assertEquals(4, result.runProcess?.blocks?.size)
        assertEquals(live.blocks, result.runProcess?.blocks)
        assertNull(live.blocks[0]["step_interval_ms"])
        assertEquals(JsonPrimitive(917), live.blocks[2]["step_interval_ms"])
        for (id in 1..6) assertTrue(result.containsEvent(id.toString()))
        assertEquals(2,rows(root,step("2","other"),final).size)
        assertEquals(2,rows(root,step("2","1").copy(sender="@peer:a"),final).size)
        assertEquals(2,rows(root,step("2","1"),event("3") { put("body","新消息") },final).size)
    }

    @Test fun qwenThinkingOnThePlaceholderThreadAndMainTimelineToolShareOneRow() {
        val root = message("root") {
            put("msgtype", "m.notice"); put("org.agentteams.run_id", "qwenpaw:abc")
            put("org.agentteams.progress_only", true)
        }.copy(body = "处理中...")
        fun progress(id: String, type: String, thread: String? = null) = message(id) {
            if (thread != null) putJsonObject("m.relates_to") { put("rel_type", "m.thread"); put("event_id", thread) }
            putJsonObject("org.agentteams.run") {
                put("run_id", root.runId)
                putJsonArray("blocks") { addJsonObject { put("type", type) } }
            }
        }
        val thought = progress("summary", "thinking", root.id)
        val tool = progress("read", "tool_call")
        val agents = setOf(root.sender)
        val rows = visibleTimeline(listOf(root, thought, tool), agents)
        assertEquals(listOf("thinking", "tool_call"), rows.single().blocks.map { it.text("type") })
        for (id in listOf(root.id, thought.id, tool.id)) {
            assertEquals(root.id, rows.topic(id).root)
            assertTrue(rows.single().containsEvent(id))
        }
        val unrelated = progress("summary", "thinking", "other")
        assertEquals(3, visibleTimeline(listOf(root, unrelated, tool), agents).size)
        val interleaved = visibleTimeline(listOf(root, unrelated.copy(id = "external"), thought), agents)
        assertEquals(listOf("root", "external", "summary"), interleaved.map { it.id })
        assertEquals(3, visibleTimeline(listOf(root, thought, tool)).size)
        val final = root.copy(body = "原文", editedAt = 9)
        assertEquals(final, visibleTimeline(listOf(final, thought, tool), agents).first())
    }

    private fun preview(id: String, text: String, segment: Boolean = true) = message(id) {
        put("org.agentteams.answer_preview", true)
        put("org.agentteams.answer_segment", segment)
        put("org.agentteams.streaming", true)
        putJsonObject("org.agentteams.run") {
            put("run_id", "codex:message:1")
            putJsonArray("blocks") { addJsonObject { put("type", "text"); put("text", text) } }
        }
    }.copy(body = text)

    @Test fun previewOwnsToolsOnBothSidesWithoutExtraBlankLines() {
        val a = preview("a", "第一段\n\n\n    code\n\n")
        val b = preview("b", "\n    第二段")
        fun thought(id: String) = message(id) {
            put("org.agentteams.progress_only", true)
            putJsonObject("org.agentteams.run") {
                put("run_id", a.runId)
                putJsonArray("blocks") { addJsonObject { put("type", "thinking"); put("content", id) } }
            }
        }
        val rows = visibleTimeline(listOf(thought("p"), a, b, thought("q")), setOf(a.sender))
        val card = rows.single()
        assertEquals("第一段\n\n\n    code\n\n    第二段", card.body)
        assertEquals(2, card.runProcess?.blocks?.size)
        assertTrue(listOf("a","b","p","q").all { card.containsEvent(it) })
    }

    @Test fun resumedAnswerStaysAfterTheQuestionAndTheHumanDecision() {
        val before = preview("pre", "先确认", segment = false)
        val ask = message("q") {
            putJsonObject("org.agentteams.run") {
                put("version", "1")
                putJsonArray("blocks") { addJsonObject {
                    put("type", "confirmation"); put("confirmation_id", "q"); put("status", "pending")
                    put("question", "交付格式")
                } }
            }
        }
        val approval = message("approve") {
            putJsonObject("org.agentteams.approval") { put("status", "pending") }
        }
        val user = message("PDF", "@me:s") {}
        val after = preview("post", "你选择了 PDF").copy(revisionId = "edit")
        val final = message("result") { put("org.agentteams.run_id", before.runId) }
        val agents = setOf(before.sender)
        for (card in listOf(ask, approval)) {
            val waiting = listOf(before, card, user)
            val live = visibleTimeline(waiting + after, agents)
            assertEquals(listOf(card.id, "PDF", "post"), live.map { it.id })
            assertEquals("post", live.last().previewId)
            val complete = visibleTimeline(waiting + after + final, agents)
            assertEquals(listOf(card.id, "PDF", "result"), complete.map { it.id })
            assertEquals("post", complete.last().previewId)
            assertTrue(listOf("post", "pre", "edit", "result").all(complete.last()::containsEvent))
            val onlyFinal = visibleTimeline(waiting + final, agents)
            assertEquals(listOf(card.id, "PDF", "result"), onlyFinal.map { it.id })
            assertNull(onlyFinal.last().previewId)
            assertTrue(onlyFinal.last().containsEvent("pre"))
        }
        val peer = ask.copy(sender = "@peer:s")
        val otherThread = ask.copy(relation = buildJsonObject { put("rel_type", "m.thread"); put("event_id", "other") })
        for (card in listOf(peer, otherThread)) {
            val rows = visibleTimeline(listOf(before, card, after, final), agents + peer.sender)
            assertEquals(listOf(final.id, card.id), rows.map { it.id })
        }
    }

    @Test fun durableAnswerKeepsPreviewPositionWhenQueueDrainsBeforeReply() {
        val live = preview("first", "首段").copy(revisionId = "edit")
        val queued = message("queued", "@me:s") {}.copy(timestamp = 2)
        val final = message("result") {
            put("org.agentteams.run_id", live.runId)
            putJsonObject("m.relates_to") { putJsonObject("m.in_reply_to") { put("event_id", "request") } }
        }.copy(timestamp = 3)
        val rows = visibleTimeline(listOf(live, queued, final), setOf(live.sender))
        assertEquals(listOf("result", "queued"), rows.map { it.id })
        assertEquals("first", rows.first().previewId)
        assertEquals("request", rows.first().replyId)
        assertEquals("result", rows.first().revisionId)
        assertTrue(rows.first().containsEvent("edit"))
        assertTrue(rows.first().containsEvent("first"))
        assertFalse(rows.first().streaming)
    }

    @Test fun lateReplyDoesNotTakeThePositionOfAnotherSupplement() {
        val live = preview("live", "正在输出")
        val queued = message("queued", "@me:s") {}
        val other = message("reply") {
            putJsonObject("org.agentteams.run") {
                put("run_id", live.runId)
                put("supplement_event_id", "another")
            }
        }
        val final = message("final") { put("org.agentteams.run_id", live.runId) }
        val rows = visibleTimeline(listOf(live, queued, other, final), setOf(live.sender))
        assertEquals(listOf("final", "queued", "reply"), rows.map { it.id })
        assertNull(rows.last().previewId)
    }

    @Test fun nativeSegmentsJoinInPlaceWithoutTemporaryTextOrDuplicateEdits() {
        val ack = preview("ack", "稍等", segment = false)
        val a = preview("a", "第一段\n").copy(revisionId = "a-edit")
        val b = preview("b", "第二段")
        val peer = preview("peer", "另一位").copy(sender = "@peer:s")
        val topic = preview("topic", "另一话题").copy(relation = buildJsonObject {
            put("rel_type", "m.thread"); put("event_id", "other")
        })
        val rows = visibleTimeline(listOf(ack, peer, a, topic, b), setOf(a.sender, peer.sender))
        assertEquals(listOf("第一段\n\n第二段", "另一位", "另一话题"), rows.map { it.body })
        val joined = rows.first()
        assertEquals("ack", joined.previewId)
        assertEquals(joined.body, joined.blocks.single().text("text"))
        assertTrue(joined.streaming)
        assertTrue(listOf("ack", "a", "a-edit", "b").all(joined::containsEvent))
    }

    @Test fun finalReplacesOnlyItsOwnPreview() {
        val preview = message("a") {
            putJsonObject("org.agentteams.run") { put("run_id", "r") }
            put("org.agentteams.answer_preview", true)
        }
        val peer = preview.copy(id = "b", sender = "@bot:b")
        val final = message("done") { put("org.agentteams.run_id", "r") }
        assertEquals(listOf(peer, final.copy(sourceIds = setOf("a"))), visibleTimeline(listOf(preview, peer, final)))
        assertEquals(listOf(preview), visibleTimeline(listOf(preview)))
    }

    @Test fun leaderIntakeReceiptReplacesPreviewEvenWhenProgressOnly() {
        val preview = message("live") {
            put("org.agentteams.answer_preview", true)
            putJsonObject("org.agentteams.run") { put("run_id", "run") }
        }
        val receipt = message("accepted") {
            put("org.agentteams.progress_only", true)
            putJsonObject("org.agentteams.run") {
                put("run_id", "run")
                putJsonArray("blocks") { addJsonObject { put("type", "text"); put("text", "accepted") } }
            }
        }
        assertEquals(listOf(receipt.copy(sourceIds = setOf("live"))), visibleTimeline(listOf(preview, receipt)))
    }

    @Test fun quotedPreviewResolvesToItsOwnFinalAcrossEditsThreadsAndSupplementReplies() {
        fun event(id: String, supplement: String? = null, preview: Boolean = false, ack: Boolean = false) = message(id) {
            if (preview) put("org.agentteams.answer_preview", true)
            putJsonObject("org.agentteams.run") {
                put("run_id", "same")
                supplement?.let { put("supplement_event_id", it) }
                if (ack) put("supplement_ack", true)
            }
        }
        val preview = event("first", preview = true).copy(revisionId = "last-edit", sourceIds = setOf("earlier-edit"))
        val follow = event("follow", "extra", preview = true)
        val otherThread = event("thread", preview = true).copy(relation = buildJsonObject {
            put("rel_type", "m.thread"); put("event_id", "another")
        })
        val receipt = event("ack", "extra", ack = true)
        val final = event("final")
        val timeline = visibleTimeline(listOf(preview, follow, otherThread, receipt, final))
        assertEquals(listOf("follow", "thread", "ack", "final"), timeline.map { it.id })
        for (id in listOf("first", "last-edit", "earlier-edit")) {
            assertEquals("final", timeline.single { it.containsEvent(id) }.id)
        }
        val completed = visibleTimeline(listOf(event("finished", "extra"), follow, preview))
        assertEquals("finished", completed.single { it.containsEvent("follow") }.id)
        assertEquals("first", completed.single { it.containsEvent("first") }.id)
    }

    @Test fun emptyReasoningIsHiddenWithoutDroppingPublicSummaries() {
        fun thought(id: String, text: String, marker: Boolean = false) = message(id) {
            put("org.agentteams.progress_only", true)
            putJsonObject("org.agentteams.run") {
                put("run_id", "turn")
                putJsonArray("blocks") { addJsonObject {
                    put("type", "thinking")
                    put("content", text)
                    if (marker) put("activity_only", true)
                } }
            }
        }
        val summary = thought("real", "已核实音轨")
        val rows = visibleTimeline(listOf(thought("old", "推理已结束"), thought("empty", "已结束", true), summary), setOf(summary.sender))
        assertEquals(listOf("real"), rows.map { it.id })
        assertEquals("已核实音轨", rows.single().blocks.single().text("content"))
    }

    private fun step(event: String, status: String) = message(event) {
        putJsonObject("org.agentteams.run") {
            put("run_id", "turn")
            putJsonArray("blocks") { addJsonObject {
                put("type", "tool_call")
                putJsonObject("payload") {
                    put("tool_call_id", "a")
                    put("status", status)
                    if (status == "running") put("started_at", 100)
                }
            } }
        }
    }

    @Test fun consecutiveProgressUpdatesShareOneStepAndKeepTerminalStatus() {
        val first = step("a", "running")
        val last = step("b", "succeeded")
        val late = step("c", "running")
        val other = first.copy(id = "foreign", sender = "@bot:b")
        val result = visibleTimeline(listOf(first, last, late, other))
        assertEquals(2, result.size)
        assertTrue(result.first().containsEvent("b"))
        val data = result.first().blocks.single().obj("payload")!!
        assertEquals("succeeded", data.text("status"))
        assertEquals(100, data.getValue("started_at").jsonPrimitive.int)
        assertEquals(3, visibleTimeline(listOf(first, message("text") {}, last)).size)
    }

    @Test fun terminalAckEndsEveryPreviewSegmentButOnlyMarksOneStop() {
        val first = message("segment1") {
            put("org.agentteams.run_id", "turn"); put("org.agentteams.streaming", true)
            put("org.agentteams.answer_preview", true)
        }
        val next = first.copy(id = "segment2")
        val other = first.copy(id = "other", sender = "@bot:b")
        val stop = message("stop") {
            putJsonObject("com.agentteams.execution") {
                put("run_id", "request"); put("message_run_id", "turn"); put("status", "stopped")
            }
        }
        val history = visibleTimeline(listOf(stop, first, next, other), setOf("@bot:a", "@bot:b"))
        assertEquals(listOf(false, false, true), history.map { it.streaming })
        assertEquals("segment2", history.single { it.stopped }.id)
        val end = message("end") {
            putJsonObject("org.agentteams.run") {
                put("run_id", "turn")
                putJsonArray("blocks") { addJsonObject { put("type", "error"); put("kind", "quiet") } }
            }
        }
        assertFalse(visibleTimeline(listOf(first, end), setOf("@bot:a")).single().streaming)
    }

    private fun ending(type: String, kind: String, wrapped: Boolean = false) = message("end") {
        putJsonObject("org.agentteams.run") {
            put("version", "1"); put("run_id", "turn")
            putJsonArray("blocks") { addJsonObject {
                put("type", type)
                if (wrapped) putJsonObject("payload") { put("kind", kind); put("title", "详情") }
                else { put("kind", kind); put("title", "详情") }
            } }
        }
    }

    @Test fun runEndClosesOnlyTheSendersProgressAndKeepsTheReply() {
        val process = step("step", "succeeded")
        val other = process.copy(id = "other", sender = "@bot:b")
        val reply = message("reply") {
            put("msgtype", "m.text"); put("org.agentteams.run_id", "turn")
        }
        val agents = setOf(process.sender, other.sender)
        val completed = ending("end", "completed")
        for (end in listOf(completed, ending("end", "quiet", true), ending("error", "quiet"))) {
            val rows = visibleTimeline(listOf(process, other, reply, end), agents)
            assertEquals(listOf("step", "other", "reply"), rows.map { it.id })
            assertTrue(rows.first().ended)
            assertEquals(end == completed, rows.first().completed)
            assertFalse(rows[1].ended)
            assertEquals("reply", rows.last().body)
            assertTrue(rows.last().containsEvent("end"))
            val room = ChatRoom("room").ingest(listOf(reply, end).mapIndexed { index, row ->
                MatrixEvent("m.room.message", JsonObject(row.content + ("body" to JsonPrimitive(row.body))),
                    row.id, row.sender, index.toLong())
            })
            assertEquals("reply", room.lastContent?.id)
        }
    }

    @Test fun cancellationMarksTheExistingOutputWhileFailureRemainsVisible() {
        val live = message("answer") { put("m.streaming", true); put("org.agentteams.run_id", "turn") }
        val agents = setOf(live.sender)
        for (type in listOf("end", "error")) {
            val stopped = visibleTimeline(listOf(live, ending(type, "cancelled")), agents).single()
            assertTrue(stopped.stopped)
            assertFalse(stopped.streaming)
            val failed = visibleTimeline(listOf(live, ending(type, "failed", true)), agents)
            assertTrue(failed.first().ended)
            assertEquals("详情", failed.last().blocks.single().obj("payload")?.text("title"))
        }
        val cancelled = visibleTimeline(listOf(ending("end", "cancelled", true)), agents).single()
        assertEquals("已停止", cancelled.body)
        assertTrue(cancelled.stopped)
        val error = ending("error", "runtime")
        assertEquals(error, visibleTimeline(listOf(error), agents).single())
    }

    @Test fun unavailableStopsOnlyTheReferencedOutputAndNeverClaimsAToolResult() {
        val live = message("answer") { put("m.streaming", true); put("org.agentteams.run_id", "turn") }
        val other = message("active") { put("m.streaming", true); put("org.agentteams.run_id", "other") }
        fun end(key: String, target: String) = message("end") {
            putJsonObject("com.agentteams.execution") {
                put("run_id", "request"); put("status", "unavailable"); put(key, target)
            }
        }
        val agents = setOf(live.sender)
        for (end in listOf(end("message_id", "answer"), end("message_run_id", "turn"))) {
            val history = visibleTimeline(listOf(end, live, other), agents)
            val previous = history.first { it.id == live.id }
            assertFalse(previous.streaming)
            assertFalse(previous.stopped)
            assertEquals(live.body, previous.body)
            assertTrue(history.first { it.id == other.id }.streaming)
            assertFalse(ChatExecution("request", live.sender, "running").appliesTo(previous))
            assertTrue(visibleTimeline(listOf(end.copy(sender = "@bot:b"), live), agents).last().streaming)
        }
    }

    @Test fun stoppedReceiptFoldsOnlyEarlierStopControlsForThatAgentAndRun() {
        fun request(id: String, run: String, agent: String = "@bot:a") = message(id, "@me:a") {
            putJsonObject("com.agentteams.control") {
                put("agent_id", agent); put("run_id", run); put("action", "stop")
            }
        }
        val ack = message("ack") {
            putJsonObject("com.agentteams.execution") { put("run_id", "run"); put("status", "stopped") }
        }.copy(timestamp = 2)
        val requests = listOf(request("mine", "run"), request("other", "new"), request("peer", "run", "@bot:b"),
            request("late", "run").copy(timestamp = 3))
        val agents = setOf(ack.sender)
        assertEquals(requests, visibleTimeline(requests, agents))
        val result = visibleTimeline(requests + ack, agents)
        assertEquals(listOf("other", "peer", "ack", "late"), result.map { it.id })
        assertEquals("ack", result.single { it.stopped }.id)
    }

    @Test fun onlyMatchingAgentCanMarkTurnStopped() {
        val live = message("answer") { put("org.agentteams.run_id", "turn"); put("m.streaming", true) }
        val ack = message("stop") {
            putJsonObject("com.agentteams.execution") {
                put("status", "stopped"); put("run_id", "run"); put("message_run_id", "turn")
            }
        }
        val result = visibleTimeline(listOf(live, ack, ack.copy(id = "repeat")), setOf("@bot:a"))
        assertTrue(result.single().stopped)
        assertFalse(result.single().streaming)
        assertTrue(visibleTimeline(listOf(live, ack.copy(sender = "@bot:b")), setOf("@bot:a")).first().streaming)
    }

    @Test fun groupSteerOnlyAppearsOnceAndRequiresMatchingAgentAndRunAcknowledgement() {
        val steer = MatrixEvent("com.agentteams.group_control", buildJsonObject {
            put("version", 1); put("action", "steer"); put("body", "新增要求")
            putJsonArray("targets") { addJsonObject { put("agent_id", "@bot:a"); put("run_id", "turn") } }
        }, "request", "@me:a", 100)
        val stop = steer.copy(event_id = "stop", content = JsonObject(steer.content + ("action" to JsonPrimitive("stop"))))
        fun ack(agent: String, run: String) = MatrixEvent("com.agentteams.group_control_ack", buildJsonObject {
            put("version", 1); put("status", "accepted"); put("run_id", run); put("request_event_id", "request")
        }, "ack-$agent-$run", agent, 110)
        val agents = setOf("@bot:a", "@other:a")
        val room = ChatRoom("r", members = (agents + "@me:a").associateWith { it })
            .ingest(listOf(steer, stop, steer, ack("@other:a", "turn"), ack("@bot:a", "other")))
        val message = room.messages.single()
        assertEquals("新增要求", message.body)
        assertFalse(room.readBy(message, agents))
        assertNull(room.groupAck(message.id, agents))
        val accepted = ack("@bot:a", "turn")
        val rejected = accepted.copy(content = JsonObject(accepted.content + mapOf(
            "status" to JsonPrimitive("rejected"), "reason" to JsonPrimitive("run_ended"))))
        val denied = room.ingest(listOf(rejected))
        assertEquals("run_ended", denied.groupAck(message.id, agents)?.content?.text("reason"))
        assertFalse(denied.readBy(message, agents))
        val removed = MatrixEvent("m.room.redaction", event_id = "remove", redacts = message.id)
        assertNull(denied.ingest(listOf(removed)).groupAck(message.id, agents))
        val confirmed = room.ingest(listOf(accepted))
        assertTrue(confirmed.readBy(message, agents))
        val redaction = MatrixEvent("m.room.redaction", event_id = "red", redacts = accepted.event_id)
        assertFalse(confirmed.ingest(listOf(redaction)).readBy(message, agents))
    }

    @Test fun rejectedMediaCanRecoverWithoutDuplicatingTheMentionOrAssumingSuccess() {
        val run = ChatExecution("active", "@tester:a", "running", group = true, media = true)
        val request = MatrixEvent(GROUP_CONTROL_EVENT, buildJsonObject {
            run.control("steer").obj(GROUP_CONTROL_EVENT)!!.forEach { (k,v) -> put(k,v) }
            put("body", "@tester Reply only PHOTO_OK"); put("msgtype", "m.image")
            put("url", "mxc://a/picture"); put("filename", "photo.png")
            putJsonObject("m.mentions") { putJsonArray("user_ids") { add("@tester:a") } }
        }, "photo", "@me:a", 10)
        val ack = MatrixEvent("com.agentteams.group_control_ack", buildJsonObject {
            put("version", 1); put("request_event_id", "photo"); put("run_id", "active")
            put("reason", "run_ended"); put("status", "rejected")
        }, "ack", run.agentId, 15)
        val reply = MatrixEvent("m.room.message", buildJsonObject {
            put("body", "PHOTO_OK")
            putJsonObject("m.relates_to") { putJsonObject("m.in_reply_to") { put("event_id", "photo") } }
            putJsonObject("org.agentteams.run") { put("run_id", "codex:message:other"); put("supplement_event_id", "photo") }
        }, "answer", run.agentId, 16)
        val room = ChatRoom("room", members = mapOf(run.agentId to "tester")).ingest(listOf(request, ack))
        fun rejected(chat: ChatRoom, user: String = "@me:a") = chat.rejectedSupplement("photo", user, setOf(run.agentId))
        assertNull(rejected(room, "@other:a"))
        assertNull(rejected(room.copy(members = emptyMap()))?.target)
        assertNull(rejected(room.ingest(listOf(reply.copy(sender = "@tester:b"))))?.replyId)
        val receipt = reply.copy(content = JsonObject(reply.content + ("org.agentteams.run" to JsonObject(
            reply.content.obj("org.agentteams.run")!! + ("supplement_ack" to JsonPrimitive(true))))))
        assertNull(rejected(room.ingest(listOf(receipt)))?.replyId)
        for (flag in listOf("org.agentteams.progress_only", "org.agentteams.answer_preview", "m.streaming")) {
            val progress = reply.copy(content = JsonObject(reply.content + (flag to JsonPrimitive(true))))
            assertNull(rejected(room.ingest(listOf(progress)))?.replyId, flag)
        }
        val result = assertNotNull(rejected(room.ingest(listOf(reply))))
        assertEquals("answer", result.replyId)
        assertEquals("Reply only PHOTO_OK", result.text)
        assertEquals(run.agentId, result.target)
        assertEquals("run_ended", result.reason)
        val multi = request.copy(content = JsonObject(request.content + ("targets" to JsonArray(
            List(2) { request.content["targets"]!!.jsonArray.first() }))))
        assertNull(rejected(ChatRoom("room", members = room.members).ingest(listOf(multi, ack)))?.target)
        assertNull(rejected(room.ingest(listOf(MatrixEvent("m.room.redaction", event_id = "red", redacts = "photo")))))
    }

    @Test fun retriesStayBoundToTheSameDeliveryAndAvailableCapabilities() {
        val run = ChatExecution("r1", "@bot:a", "running", group = true, media = true)
        fun route(execution: ChatExecution?, file: String? = "photo.png", target: String = "@bot:a",
                  reply: String? = null, thread: String? = null) =
            execution.supplementFor("message", file != null, false)?.control("steer", "txn")
                .draftRoute(target, reply, thread, null, file)
        val intended = route(run)
        val plain = route(null)
        assertEquals(intended, route(run.copy(startedAt = 42)))
        assertNotEquals(plain, intended)
        assertEquals(plain, route(run.copy(status = "completed")))
        assertEquals(plain, route(run.copy(media = false)))
        assertEquals(plain, route(run.copy(steer = false)))
        assertNotEquals(intended, route(run.copy(runId = "r2")))
        assertNotEquals(intended, route(run.copy(group = false)))
        assertNotEquals(intended, route(run.copy(agentId = "@bot:b")))
        assertNotEquals(intended, route(run, file = null))
        assertNotEquals(plain, route(null, reply = "another"))
        assertNotEquals(plain, route(null, thread = "topic"))
        assertNotEquals(plain, route(null, target = "@bot:b"))
        assertNull(run.supplementFor(" /command", false, false))
        assertNull(run.supplementFor("revision", false, true))
    }

    @Test fun stopRejectionIsScopedToLastRequestRunAndUser() {
        val run = ChatExecution("run", "@agent:a", "running", group = true)
        val stop = MatrixEvent(GROUP_CONTROL_EVENT, run.control("stop", "id").obj(GROUP_CONTROL_EVENT)!!, "stop", "@me:a", 10)
        val ack = MatrixEvent("com.agentteams.group_control_ack", buildJsonObject {
            put("version", 1); put("status", "rejected"); put("run_id", "run"); put("request_event_id", "stop")
        }, "ack", "@agent:a", 11)
        val room = ChatRoom("r").ingest(listOf(stop, ack))
        assertEquals("ack", room.latestStop("@me:a", run)?.rejection)
        assertNull(room.latestStop("@other:a", run))
        assertNull(room.latestStop("@me:a", run.copy(runId = "other")))
        val next = stop.copy(event_id = "next", origin_server_ts = 12)
        val replay = room.ingest(listOf(next))
        assertEquals(StopRequest("next", null), replay.latestStop("@me:a", run))
        assertNull(replay.latestStop("@me:a", run.copy(agentId = "@other:a")))
        val redaction = MatrixEvent("m.room.redaction", event_id = "delete", redacts = "next")
        assertEquals(StopRequest("stop", "ack"), replay.ingest(listOf(redaction)).latestStop("@me:a", run))
        val unknown = next.copy(content = JsonObject(next.content + ("version" to JsonPrimitive(2))))
        assertNull(ChatRoom("r").ingest(listOf(unknown)).latestStop("@me:a", run))
    }

    @Test fun directStopIsPendingOnlyForOriginalAgentAndActiveRun() {
        val run = ChatExecution("same", "@bot:a", "running")
        val stop = MatrixEvent("m.room.message", run.control("stop"), "stop", "@me:a", 12)
        val chat = ChatRoom("r").ingest(listOf(stop, stop.copy(event_id = "later", sender = "@other:a", origin_server_ts = 13)))
        assertEquals(StopRequest("stop", null), chat.latestStop("@me:a", run))
        assertNull(chat.latestStop("@me:a", run.copy(status = "completed")))
        assertNull(chat.latestStop("@me:a", run.copy(group = true)))
        assertNull(chat.latestStop("@me:a", run.copy(agentId = "@bot:b")))
        assertNull(chat.latestStop("@me:a", run.copy(runId = "different")))
    }

    @Test fun sessionReceiptMustBeReadAndFromAddressedMember() {
        val prompt = MatrixEvent("m.room.message", buildJsonObject {
            put("body", "hi")
            putJsonObject("m.mentions") { putJsonArray("user_ids") { add("@bot:a") } }
        }, "p", "@me:a", 1)
        fun receipt(status: String, agent: String) = MatrixEvent("com.agentteams.session_receipt", buildJsonObject {
            put("version", 1); put("status", status)
            putJsonObject("m.relates_to") { put("event_id", "p"); put("rel_type", "com.agentteams.session_receipt") }
        }, status + agent, agent, 2)
        val agents = setOf("@bot:a", "@other:a")
        val room = ChatRoom("r", members = (agents + "@me:a").associateWith { it })
            .ingest(listOf(prompt, receipt("received", "@bot:a"), receipt("read", "@other:a")))
        assertFalse(room.readBy(room.messages.single(), agents))
        assertTrue(room.ingest(listOf(receipt("read", "@bot:a"))).readBy(room.messages.single(), agents))
    }

    @Test fun queuedMessagesRequireAFreshCompletionFromTheSameAgent() {
        val queued = ChatExecution("run1", "@bot:a", "running", startedAt = 10)
        val completed = queued.copy(status = "completed")
        assertTrue(completed.canRelease(queued, null))
        assertFalse(completed.canRelease(queued, "run1"))
        assertFalse(completed.copy(status = "stopped").canRelease(queued, null))
        assertFalse(completed.copy(status = "failed").canRelease(queued, null))
        assertFalse(completed.copy(agentId = "@bot:b").canRelease(queued, null))
        assertFalse(completed.copy(runId = "old", startedAt = 5).canRelease(queued, null))
        assertTrue(completed.copy(runId = "run2", startedAt = 20).canRelease(queued, "run1"))
    }

    @Test fun groupControlRequiresMembershipControllerAndTarget() {
        val event = MatrixEvent("m.room.message", buildJsonObject {
            putJsonObject("com.agentteams.execution") {
                put("run_id", "r"); put("message_run_id", "m"); put("status", "running")
                putJsonArray("capabilities") { add("group_steer") }
                putJsonArray("controllers") { add("@me:a") }
            }
        }, "e", "@bot:a")
        val room = ChatRoom("room", members = listOf("@bot:a", "@me:a", "@me:b").associateWith { it }).ingest(listOf(event))
        val agents = setOf("@bot:a")
        assertNull(room.groupExecution("@me:b", agents, "@bot:a"))
        assertNull(room.groupExecution("@me:a", agents, "@other:a"))
        val run = assertNotNull(room.groupExecution("@me:a", agents, "@bot:a"))
        val matching = message("progress") { put("org.agentteams.run_id", "m") }
        assertTrue(run.appliesTo(matching))
        assertFalse(run.appliesTo(matching.copy(sender = "@other:a")))
        assertFalse(run.appliesTo(message("old") { put("org.agentteams.run_id", "another") }))
        assertTrue(run.steer)
        assertFalse(run.stop)
        val data = run.control("steer", "123").obj("com.agentteams.group_control")!!
        assertEquals("r", data["targets"]!!.jsonArray.single().jsonObject.text("run_id"))
        fun status(id: String, phase: String, time: Long) = event.copy(event_id = id, origin_server_ts = time, content = buildJsonObject {
            put("com.agentteams.execution", JsonObject(event.content.obj("com.agentteams.execution")!! + ("status" to JsonPrimitive(phase))))
        })
        val stopping = room.ingest(listOf(status("closing", "stopping", 10)))
        assertEquals("stopping", stopping.groupExecution("@me:a", agents, "@bot:a")?.status)
        val stopped = stopping.ingest(listOf(status("stop", "stopped", 12), status("late", "running", 14)))
        assertEquals("stopped", stopped.groupExecution("@me:a", agents, "@bot:a")?.status)
    }
}
