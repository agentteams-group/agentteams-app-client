import Foundation
import Testing
@testable import ATCore

struct ProcessTests {
    let agent = "@agent:s"
    let run = "codex:message:!room:s:$origin"
    func event(_ index: Int, _ blocks: [[String: JSONValue]], sender: String? = nil,
               extra: [String: JSONValue] = [:]) -> MatrixEvent {
        var content = extra
        if !blocks.isEmpty {
            content["org.agentteams.progress_only"] = .bool(true)
            content["org.agentteams.run"] = .object(["version":.string("1"),"run_id":.string(run),
                                                      "blocks":.array(blocks.map(JSONValue.object))])
        }
        return MatrixEvent(event_id:"$\(index)", sender:sender ?? agent, type:"m.room.message",
                           origin_server_ts:Double(index), state_key:nil, redacts:nil, content:content)
    }
    let thinking: [String: JSONValue] = ["type":.string("thinking"), "content":.string("正在检查")]
    let start: [String: JSONValue] = ["type":.string("tool_call"), "tool_name":.string("execute_command"),
        "tool_call_id":.string("a"), "arguments":.object(["command":.string("pwd")]), "status":.string("running")]

    @Test func assistantCombinesOnlySupplementSteps() {
        var room = ChatRoom(id:"!room:s")
        let meta: JSONValue = .object(["version":.string("1"),"run_id":.string(run),
            "supplement_event_id":.string("$2"),"blocks":.array([.object(thinking)])])
        room.ingest([event(1,[start]),event(2,[],sender:"@me:s",extra:["body":.string("补充")]),
                     event(3,[],extra:["org.agentteams.progress_only":.bool(true),"org.agentteams.run":meta])])
        let rows = room.conversation(agents:[agent],combineSupplements:true)
        #expect(rows.map(\.id) == ["$1","$2"])
        #expect(rows.first?.process?.steps.count == 2)
        #expect(rows.first?.eventIDs.contains("$3") == true)
    }

    @Test func groupSupplementKeepsOneProgressCardAtLatestActivity() throws {
        var room = ChatRoom(id:"!room:s")
        func progress(_ index: Int, threaded: Bool = false) -> MatrixEvent {
            var data: [String:JSONValue] = ["org.agentteams.progress_only":.bool(true),
                "org.agentteams.run":.object(["version":.string("1"),"run_id":.string(run),
                    "supplement_event_id":.string("$2"),"blocks":.array([.object(thinking)])])]
            if threaded {
                data["m.relates_to"] = .object(["rel_type":.string("m.thread"),"event_id":.string("$2")])
            }
            return event(index,[],extra:data)
        }
        room.ingest([event(1,[start]),event(2,[],sender:"@me:s",extra:["body":.string("补充")]),
                     progress(3),event(4,[],sender:"@me:s",extra:["body":.string("问一下 Leader")]),
                     progress(5),event(6,[start],sender:"@leader:s"),progress(7,threaded:true),
                     event(8,[],sender:"@leader:s",extra:["body":.string("正在核实")]),progress(9)])
        let agents: Set<String> = [agent,"@leader:s"]
        let rows = room.conversation(agents:agents)
        #expect(rows.map(\.message.id) == ["$2","$4","$6","$7","$8","$9"])
        let card = try #require(rows.last)
        #expect(card.id == "$1")
        #expect(card.eventIDs == ["$1","$3","$5","$9"])
        #expect(card.process?.steps.count == 4)
        #expect(card.process?.calls == 1)
        #expect(card.process?.continued == false)
        room.ingest([event(10,[["type":.string("end"),"kind":.string("completed")]])])
        let finished = room.conversation(agents:agents)
        #expect(finished.last?.process?.status == "completed")
        #expect(finished.last?.eventIDs.contains("$10") == true)
        #expect(finished.first(where:{ $0.id == "$6" })?.process?.status == nil)
        #expect(finished.first(where:{ $0.id == "$7" })?.process?.status == nil)
    }

    @Test func deliveryReplyFoldsItsOwnRelatedMediaInOrder() throws {
        var room = ChatRoom(id:"!room:s")
        let reply = event(1,[],extra:["msgtype":.string("m.text"),"body":.string("图片和视频都做好了。")])
        let image: [String:JSONValue] = ["msgtype":.string("m.image"),"body":.string("scene.png"),
            "url":.string("mxc://server/image"),
            "m.relates_to":.object(["rel_type":.string("com.agentteams.attachment"),"event_id":.string("$1")])]
        var video = image
        video["msgtype"] = .string("m.video")
        video["body"] = .string("scene.mp4")
        video["url"] = .string("mxc://server/video")
        room.ingest([event(2,[],extra:image),event(3,[],extra:video),event(4,[],sender:"@other:s",extra:image)])
        #expect(room.conversation(agents:[agent]).count == 3)
        room.ingest([reply])
        let rows = room.conversation(agents:[agent])
        let final = try #require(rows.first)
        #expect(final.message.body == "图片和视频都做好了。")
        #expect(final.relatedAttachments.map(\.id) == ["$2","$3"])
        #expect(final.eventIDs.isSuperset(of:["$1","$2","$3"]))
        #expect(rows.map(\.id) == ["$1","$4"])
        #expect(room.conversation(agents:[agent],thread:"$1").first?.relatedAttachments.count == 2)
    }

    @Test func localFileMarkerFoldsOnlyIntoMatchingAgentUpload() {
        var room = ChatRoom(id:"!room:s")
        let marker = event(1,[],extra:["msgtype":.string("m.text"),
            "body":.string("[File: file:///root/nacos%E8%B0%83%E7%A0%94.pptx]"),
            "org.agentteams.run_id":.string(run),
            "m.relates_to":.object(["rel_type":.string("m.thread"),"event_id":.string("$root")])])
        let file: [String:JSONValue] = ["msgtype":.string("m.file"),"body":.string("nacos调研.pptx"),
            "url":.string("mxc://server/file")]
        room.ingest([marker,event(2,[],sender:"@other:s",extra:file)])
        #expect(room.conversation(agents:[agent]).count == 2)
        room.ingest([event(3,[],extra:file)])
        let rows = room.conversation(agents:[agent])
        #expect(rows.map(\.id) == ["$2","$3"])
        #expect(rows.last?.eventIDs.contains("$1") == true)
        #expect(room.conversation(agents:[]).count == 3)
    }

    @Test func emptyReasoningIsHiddenWhilePublicProgressIsKept() {
        var room = ChatRoom(id:"!room:s")
        let old: [String:JSONValue] = ["type":.string("thinking"),"content":.string("推理已结束")]
        let empty: [String:JSONValue] = ["type":.string("thinking"),"content":.string("进度结束"),"activity_only":.bool(true)]
        room.ingest([event(1,[old]),event(2,[empty]),event(3,[thinking]),event(4,[start])])
        let rows = room.conversation(agents:[agent])
        #expect(rows.count == 1)
        #expect(rows.first?.process?.steps.count == 2)
        #expect(rows.first?.process?.steps.first?.data["content"] == thinking["content"])
        #expect(room.messages.count == 4)
    }

    @Test func thoughtGapNeedsAnAdjacentFinishedToolInTheSameTurn() throws {
        var done = start
        done["status"] = .string("succeeded")
        done["started_at"] = .number(100)
        done["finished_at"] = .number(183)
        var room = ChatRoom(id:"!room:s")
        room.ingest([event(100,[done]),event(1875,[thinking]),event(2000,[thinking])])
        let steps = try #require(room.conversation(agents:[agent]).first?.process?.steps)
        #expect(steps[1].data["step_interval_ms"] == .number(1692))
        #expect(steps[1].data["started_at"] == nil && steps[2].data["step_interval_ms"] == nil)
        var other = start
        other["tool_call_id"] = .string("parallel")
        room.ingest([event(80,[other])])
        #expect(room.conversation(agents:[agent]).first?.process?.steps[2].data["step_interval_ms"] == nil)
    }

    @Test func publishedWorkerReplyKeepsToolsInTheSameRow() {
        var room = ChatRoom(id:"!room:s")
        let text: [String:JSONValue] = ["type":.string("text"),"text":.string("正文")]
        let reply: [String:JSONValue] = ["msgtype":.string("m.text"),"body":.string("正文"),
                                         "org.agentteams.reply_txn":.string("task-reply:one")]
        room.ingest([event(1,[start]),event(2,[start],sender:"@other:s"),
                     event(3,[text],extra:reply),event(4,[],extra:["body":.string("交接下一节点")])])
        let rows = room.conversation(agents:[agent,"@other:s"])
        #expect(rows.map(\.id) == ["$2","$1","$4"])
        #expect(rows[1].message.id == "$3")
        #expect(rows[1].eventIDs == ["$1","$3"])
        #expect(rows[1].process?.calls == 1)
    }

    @Test(arguments:["matrix-reply:one","task-reply:one"])
    func durableReplyClosesStaleActivityWithOrWithoutTools(_ transaction:String) throws {
        let notice = event(1,[],extra:["com.agentteams.execution":.object(["status":.string("running"),"run_id":.string("$origin")])])
        let reply = event(3,[],extra:["msgtype":.string("m.text"),"body":.string("交付"),
                                       "org.agentteams.run_id":.string(run),"org.agentteams.reply_txn":.string(transaction)])
        for history in [[notice,reply],[event(2,[start]),reply],[notice,event(2,[start]),reply]] {
            var room = ChatRoom(id:"!room:s")
            room.ingest(history)
            let saved = try #require(room.cachedHistory())
            var restored = ChatRoom(id:"!room:s")
            restored.ingest([reply])
            restored.restoreHistory(saved)
            for snapshot in [room,restored] {
                let rows = snapshot.conversation(agents:[agent])
                #expect(rows.count == 1)
                #expect(rows.last?.message.id == "$3")
                #expect(rows.last?.process?.active != true)
                #expect(rows.last?.process?.showsLiveSteps != true)
                #expect(rows.last?.eventIDs == Set(history.compactMap(\.event_id)))
            }
        }
    }

    @Test func ordinaryProgressTextDoesNotCloseLiveTools() {
        var room = ChatRoom(id:"!room:s")
        room.ingest([event(1,[start]),event(2,[],extra:["org.agentteams.run_id":.string(run),
                     "body":.string("准备检查"),"msgtype":.string("m.text")])])
        #expect(room.conversation(agents:[agent]).first?.process?.active == true)
    }

    @Test func noticesAndToolIdsAreScopedByThread() {
        let thread:JSONValue = .object(["rel_type":.string("m.thread"),"event_id":.string("$root")])
        let active:JSONValue = .object(["status":.string("running"),"run_id":.string("$origin")])
        let done:JSONValue = .object(["status":.string("completed"),"run_id":.string("$origin")])
        var room = ChatRoom(id:"!room:s")
        room.ingest([event(1,[],extra:["com.agentteams.execution":active]),event(2,[thinking]),
                     event(3,[start],extra:["m.relates_to":thread]),
                     event(4,[],extra:["com.agentteams.execution":done,"m.relates_to":thread])])
        let rows = room.conversation(agents:[agent])
        #expect(rows.first?.process?.active == true)
        #expect(rows.last?.process?.status == "completed")
    }

    @Test func completionJoinsOnlyItsOwnVisibleAnswerAndRetainsTheAnchor() {
        var room = ChatRoom(id:"!room:s")
        let answer = event(1,[],extra:["msgtype":.string("m.text"),"body":.string("你好"),"org.agentteams.run_id":.string(run)])
        let receipt: [String:JSONValue] = ["com.agentteams.execution":.object([
            "run_id":.string("$origin"),"status":.string("completed"),"message_id":.string("$1")])]
        room.ingest([event(2,[],extra:receipt)])
        #expect(room.conversation(agents:[agent]).map(\.id) == ["$2"])
        room.ingest([answer,event(3,[],sender:"@other:s",extra:receipt)])
        let rows = room.conversation(agents:[agent,"@other:s"])
        #expect(rows.map(\.id) == ["$1","$3"])
        #expect(rows.first?.eventIDs == ["$1","$2"])
        #expect(room.messages.count == 3)
    }

    @Test func progressKeepsIdentityAndMergesReceiptsWithoutHidingFinal() throws {
        var room = ChatRoom(id:"!room:s")
        room.ingest([event(1,[thinking]),event(2,[start])])
        let live = try #require(room.conversation(agents:[agent]).first)
        #expect(live.process?.calls == 1)
        #expect(live.process?.current["tool_name"]?.string == "execute_command")
        let failure: [String: JSONValue] = ["type":.string("tool_call"),"tool_call_id":.string("a"),
            "status":.string("failed"),"result":.object(["exit_code":.number(1)])]
        room.ingest([event(3,[failure]),event(4,[],extra:["body":.string("完成"), "org.agentteams.run_id":.string(run)]),
                     event(5,[],extra:["com.agentteams.execution":.object(["status":.string("completed"),"run_id":.string("$origin")])])])
        let rows = room.conversation(agents:[agent])
        #expect(rows.map(\.id) == [live.id,"$4"])
        #expect(rows.first?.eventIDs.isSuperset(of:["$1","$2","$3","$5"]) == true)
        let process = try #require(rows.first?.process)
        #expect(process.status == "completed")
        #expect(process.calls == 1 && process.failures == 1)
        #expect(process.steps.last?.data["arguments"] == start["arguments"])
    }

    @Test(arguments:["running","stopping","failed","stopped","completed"])
    func parallelExecutionsKeepOneCardEach(_ phase: String) {
        var room = ChatRoom(id:"!room:s")
        let other = "@other:s"
        let status: [String:JSONValue] = ["com.agentteams.execution":.object([
            "status":.string("running"),"message_run_id":.string(run),"run_id":.string("control")])]
        room.ingest([event(1,[],extra:status),event(2,[],sender:other,extra:status),
                     event(3,[thinking]),event(4,[thinking],sender:other),
                     event(5,[start]),event(6,[start],sender:other)])
        if phase != "running" {
            let end: [String:JSONValue] = ["com.agentteams.execution":.object([
                "status":.string(phase),"message_run_id":.string(run),"run_id":.string("control")])]
            room.ingest([event(7,[],extra:end),event(8,[],sender:other,extra:end)])
        }
        let rows = room.conversation(agents:[agent,other])
        #expect(rows.compactMap { $0.process?.status } == [phase,phase])
        #expect(rows.map(\.id) == ["$3","$4"])
        #expect(rows.compactMap(\.process).map { $0.steps.count } == [2,2])
        #expect(rows.first?.eventIDs.contains("$5") == true)
        #expect(rows.last?.eventIDs.contains("$6") == true)
    }

    @Test func paginatedTaskStepsGroupBeforeNoticesArrive() {
        var room = ChatRoom(id:"!room:s")
        let other = "@other:s"
        func task(_ i: Int, _ sender: String) -> MatrixEvent {
            var tool = start
            tool["tool_call_id"] = .string("call-\(i)")
            let meta: JSONValue = .object(["version":.string("1"),"run_id":.string("task:team:exec-\(sender):1"),
                                           "blocks":.array([.object(tool)])])
            return event(i,[],sender:sender,extra:["org.agentteams.progress_only":.bool(true),"org.agentteams.run":meta])
        }
        room.ingest([task(1,agent),task(2,other),task(3,agent),task(4,other),
                     event(5,[],sender:"@me:s",extra:["body":.string("补充")]), task(6,agent)])
        let rows = room.conversation(agents:[agent,other])
        #expect(rows.map(\.id) == ["$1","$2","$5","$6"])
        #expect(rows.compactMap(\.process).map(\.calls) == [2,2,1])
        #expect(rows.first?.eventIDs.contains("$3") == true)
    }

    @Test func interleavedAgentsAndInteractiveBlocksStaySeparate() {
        var room = ChatRoom(id:"!room:s")
        let text: [String: JSONValue] = ["type":.string("text"),"text":.string("正文")]
        let ask: [String: JSONValue] = ["type":.string("confirmation"),"question":.string("继续？")]
        room.ingest([event(1,[thinking]),event(2,[start], sender:"@other:s"),event(3,[start]),
                     event(4,[text,thinking,start,ask]),event(5,[thinking],extra:["org.agentteams.approval":.object([:])])])
        let rows = room.conversation(agents:[agent,"@other:s"])
        #expect(rows.count == 5)
        #expect(rows.compactMap(\.process).map(\.calls) == [0,1,1])
        #expect(room.conversation(agents:[]).allSatisfy { $0.process == nil })
        #expect(rows[3].message.segments.map { $0.process?.calls } == [nil,1,nil])
    }

    @Test func onlyLatestFoldOwnsLiveStatusAcrossHumanMessages() throws {
        var room = ChatRoom(id:"!room:s")
        var other = start
        other["tool_call_id"] = .string("b")
        var receipt = start
        receipt["status"] = .string("succeeded")
        let notice = event(1,[],extra:["com.agentteams.execution":.object(["status":.string("running"),"run_id":.string("$origin")])])
        let history = [event(2,[start]),event(3,[],sender:"@me:s",extra:["body":.string("问 Leader")]),
                       event(4,[other]),event(5,[receipt])]
        room.ingest(history)
        for withNotice in [false,true] {
            if withNotice { room.ingest([notice]) }
            let rows = room.conversation(agents:[agent])
            #expect(rows.map(\.id) == ["$2","$3","$4"])
            let prior = try #require(rows.first?.process)
            #expect(prior.continued && prior.status == nil)
            #expect(prior.steps.first?.data["status"] == .string("succeeded"))
            #expect(rows.first?.eventIDs.contains("$5") == true)
            let current = try #require(rows.last?.process)
            #expect(!current.continued && current.steps.first?.running == true)
            if withNotice { #expect(current.status == "running") }
        }
    }

    @Test(arguments:["completed","failed","stopped","stopping"])
    func terminalOrStoppingReceiptSurvivesLateStartAndHistoryReplay(_ phase:String) {
        func notice(_ id:Int,_ status:String) -> MatrixEvent {
            event(id,[],extra:["com.agentteams.execution":.object(["status":.string(status),"run_id":.string("$origin")])])
        }
        let history = [notice(1,"running"),event(2,[start]),event(3,[],sender:"@me:s",extra:["body":.string("补充")]),
                       event(4,[thinking]),notice(5,phase),notice(6,"running")]
        for split in 0...history.count {
            var room = ChatRoom(id:"!room:s")
            room.ingest(Array(history.suffix(from:split)))
            room.ingest(Array(history.prefix(split)))
            let rows = room.conversation(agents:[agent])
            #expect(rows.last?.process?.status == phase)
            #expect(rows.compactMap(\.process).allSatisfy { $0.status != "running" })
        }
    }

    @Test func pagedHistoryAndReopeningChooseTheSameOwner() throws {
        var next = start
        next["tool_call_id"] = .string("next")
        var receipt = start
        receipt["status"] = .string("failed")
        let events = [event(1,[],extra:["com.agentteams.execution":.object(["status":.string("running"),"run_id":.string("$origin")])]),
                      event(2,[start]),event(3,[],sender:"@me:s",extra:["body":.string("问 Leader")]),
                      event(4,[next]),event(5,[receipt])]
        let cached = try JSONDecoder().decode([MatrixEvent].self,from:JSONEncoder().encode(events))
        for split in 0...cached.count {
            var room = ChatRoom(id:"!room:s")
            room.ingest(Array(cached.dropFirst(split)))
            room.previousBatch = "page"
            room.prepend(Array(cached.prefix(split).reversed()),end:nil,from:"page")
            for combine in [true,false] {
                let rows = room.conversation(agents:[agent],combineSupplements:combine)
                #expect(rows.filter { $0.process?.active == true }.map(\.id) == ["$4"])
                #expect(rows.first?.process?.showsLiveSteps == false)
                #expect(rows.first?.process?.failures == 1)
                #expect(rows.last?.process?.showsLiveSteps == true)
            }
        }
    }

    @Test func mixedTextAndToolsShareOneLiveOwnerWithOtherRows() {
        let text: [String:JSONValue] = ["type":.string("text"),"text":.string("解释")]
        var another = start
        another["tool_call_id"] = .string("b")
        var room = ChatRoom(id:"!room:s")
        room.ingest([event(1,[start,text,another])])
        func processes() -> [RunProcess] {
            room.conversation(agents:[agent]).flatMap { row in
                if let process = row.process { return [process] }
                return row.message.segments.compactMap(\.process)
            }
        }
        #expect(processes().map(\.continued) == [true,false])
        room.ingest([event(2,[thinking])])
        #expect(processes().map(\.continued) == [true,true,false])
        room.ingest([event(3,[["type":.string("end"),"kind":.string("completed")]])])
        #expect(processes().allSatisfy { $0.status == "completed" })
    }

    @Test func toolReceiptsUpdateTheOriginalFoldAcrossOtherSpeakers() throws {
        var room = ChatRoom(id:"!room:s")
        var another = start
        another["tool_call_id"] = .string("b")
        var finished = start
        finished["status"] = .string("succeeded")
        finished["result"] = .string("ok")
        let reply = event(2,[],sender:"@me:s",extra:["body":.string("补充")])
        let threaded = event(4,[start],extra:["m.relates_to":.object(["rel_type":.string("m.thread"),"event_id":.string("$2")])])
        let terminal = event(9,[],extra:["com.agentteams.execution":.object(["status":.string("completed"),"run_id":.string("$origin")])])
        room.ingest([event(1,[start]),reply,event(3,[start],sender:"@other:s"),threaded,
                     event(5,[another]),event(6,[finished]),event(7,[start]),terminal])
        let rows = room.conversation(agents:[agent,"@other:s"])
        #expect(rows.map(\.id) == ["$1","$2","$3","$4","$5"])
        let original = try #require(rows.first)
        #expect(original.eventIDs == ["$1","$6","$7"])
        #expect(original.process?.current["result"] == .string("ok"))
        #expect(original.process?.status == "completed")
        #expect(rows.last?.eventIDs == ["$5","$9"])
        #expect(rows.last?.process?.status == "completed")
        #expect(rows.last?.process?.calls == 1)
        for row in rows where row.id == "$3" || row.id == "$4" {
            #expect(row.process?.status == nil)
            #expect(row.process?.steps.first?.running == true)
        }
    }

    @Test func editedToolTimingRequiresTheSameRunAndCallAndPreservesRawContent() throws {
        var root = start
        root["status"] = .string("pending")
        var done = start
        done["status"] = .string("failed")
        func revised(_ block: [String:JSONValue], original: [String:JSONValue], runID: String) throws -> RunProcess.Step {
            var room = ChatRoom(id:"!room:s")
            let content: [String:JSONValue] = ["org.agentteams.run":.object(["version":.string("1"),
                "run_id":.string(runID),"blocks":.array([.object(block)])])]
            let edit = event(1701,[],extra:["m.relates_to":.object(["rel_type":.string("m.replace"),"event_id":.string("$1")]),
                                           "m.new_content":.object(content)])
            room.ingest([edit,event(1,[original])])
            let message = try #require(room.messages.first)
            #expect(message.blocks == [block])
            return try #require(message.segments.first?.process?.steps.first)
        }
        let estimated = try revised(done,original:root,runID:run)
        #expect(estimated.data["started_at"] == .number(1))
        #expect(estimated.data["finished_at"] == .number(1701))
        #expect(estimated.data["timing_estimated"] == .bool(true))
        let unrelated = try revised(done,original:root,runID:"other")
        #expect(unrelated.data["started_at"] == nil)
        var other = done
        other["tool_call_id"] = .string("b")
        let different = try revised(other,original:root,runID:run)
        #expect(different.data["started_at"] == nil)
        root["started_at"] = .number(12)
        root["finished_at"] = .number(95)
        let inherited = try revised(done,original:root,runID:run)
        #expect(inherited.data["finished_at"] == .number(95))
        #expect(inherited.data["timing_estimated"] == nil)
        done["started_at"] = .number(15)
        done["finished_at"] = .number(82)
        let precise = try revised(done,original:root,runID:run)
        #expect(precise.data["finished_at"] == .number(82))
        #expect(precise.data["timing_estimated"] == nil)
    }

    @Test func timingEstimatesDoNotOverwritePreciseBlocksInTheSameEdit() throws {
        var room = ChatRoom(id:"!room:s")
        var done = start
        done["status"] = .string("succeeded")
        var precise = done
        precise["started_at"] = .number(10)
        precise["finished_at"] = .number(90)
        let revision = event(2,[done,["type":.string("text"),"text":.string("记录")],precise])
        let edit = event(500,[],extra:["m.relates_to":.object(["rel_type":.string("m.replace"),"event_id":.string("$1")]),
                                      "m.new_content":.object(revision.content)])
        room.ingest([event(1,[start]),edit])
        let message = try #require(room.messages.first)
        #expect(message.segments.first?.process?.current["timing_estimated"] == .bool(true))
        #expect(message.segments.last?.process?.current["finished_at"] == .number(90))
        #expect(message.segments.last?.process?.current["timing_estimated"] == nil)
    }

    @Test func answerSegmentsRetainEditsToolsAndOriginsUntilFinal() throws {
        var room = ChatRoom(id:"!room:s")
        func preview(_ i: Int, _ text: String, segment: Bool = true) -> MatrixEvent {
            event(i,[["type":.string("text"),"text":.string(text)]],extra:[
                "body":.string(text),"msgtype":.string("m.notice"),"org.agentteams.streaming":.bool(true),
                "org.agentteams.answer_preview":.bool(true),"org.agentteams.answer_segment":.bool(segment)])
        }
        let revision = event(3,[],extra:["m.relates_to":.object(["rel_type":.string("m.replace"),"event_id":.string("$2")]),
                                        "m.new_content":.object(preview(2,"第一段\n").content)])
        room.ingest([preview(1,"收到",segment:false),preview(2,"第一"),revision,event(4,[start]),preview(5,"第二段")])
        let rows = room.conversation(agents:[agent])
        #expect(rows.map(\.id) == ["$4"])
        #expect(rows.first?.process?.calls == 1)
        let answer = try #require(rows.last)
        #expect(answer.message.body == "第一段\n第二段")
        #expect(answer.message.blocks.first?["text"] == .string(answer.message.body))
        #expect(answer.eventIDs == ["$2","$3","$4","$5"])
        #expect(room.messages.last?.body == "第二段")
        room.ingest([event(6,[],extra:["body":.string("最终修订"),"msgtype":.string("m.text"),"org.agentteams.run_id":.string(run)])])
        #expect(room.timeline.map(\.id) == ["$4","$6"])
        #expect(room.timeline.last?.body == "最终修订")
    }

    @Test func streamingStepsAcrossSpeakersShareOneCardAndKeepMarkdown() throws {
        let code = "正文\n\n\n    code\n\n"
        func part(_ i:Int,_ text:String) -> MatrixEvent {
            event(i,[["type":.string("text"),"text":.string(text)]],extra:[
                "body":.string(text),"org.agentteams.streaming":.bool(true),
                "org.agentteams.answer_preview":.bool(true),"org.agentteams.answer_segment":.bool(true)])
        }
        var room = ChatRoom(id:"!room:s")
        room.ingest([event(1,[thinking]),part(2,code),event(3,[start],sender:"@other:s"),
                     part(4,"\n    next"),event(5,[start])])
        for assistant in [false,true] {
            let rows = room.conversation(agents:[agent,"@other:s"],combineSupplements:assistant)
            #expect(rows.map(\.id) == ["$3","$1"])
            let card = try #require(rows.last)
            #expect(card.process?.steps.count == 2)
            #expect(card.eventIDs == ["$1","$2","$4","$5"])
            #expect(card.message.body == code.dropLast() + "    next")
        }
    }

    @Test func answerSegmentsAreScopedToThreadAndSupplement() {
        var room = ChatRoom(id:"!room:s")
        func part(_ index: Int, thread: Bool = false, supplement: Bool = false) -> MatrixEvent {
            let text = JSONValue.string("段落 \(index)")
            var meta: [String:JSONValue] = ["version":.string("1"),"run_id":.string(run),
                "blocks":.array([.object(["type":.string("text"),"text":text])])]
            if supplement { meta["supplement_event_id"] = .string("$input") }
            var fields: [String:JSONValue] = ["org.agentteams.run":.object(meta),"body":text,
                "org.agentteams.streaming":.bool(true),"org.agentteams.answer_preview":.bool(true),
                "org.agentteams.answer_segment":.bool(true)]
            if thread { fields["m.relates_to"] = .object(["rel_type":.string("m.thread"),"event_id":.string("$root")]) }
            return event(index,[],extra:fields)
        }
        room.ingest([part(1),part(2,thread:true),part(3,supplement:true),part(4)])
        #expect(room.timeline.map(\.body) == ["段落 2","段落 3","段落 1\n段落 4"])
        let final: JSONValue = .object(["run_id":.string(run),"supplement_event_id":.string("$input")])
        room.ingest([event(5,[],extra:["body":.string("完成"),"org.agentteams.run":final])])
        #expect(room.timeline.map(\.body) == ["段落 2","完成"])
        #expect(room.conversation(agents:[agent]).last?.eventIDs == ["$1","$3","$4","$5"])
    }

    @Test func successfulEndClosesOnlyItsOwnProcessAndKeepsTheAnswer() {
        for block: [String:JSONValue] in [
            ["type":.string("end"),"kind":.string("completed")],
            ["type":.string("end"),"payload":.object(["kind":.string("quiet")])],
            ["type":.string("error"),"kind":.string("quiet")]
        ] {
            var room = ChatRoom(id:"!room:s")
            room.ingest([event(1,[start]),event(2,[start],sender:"@other:s"),
                         event(3,[["type":.string("text"),"text":.string("正文")]],extra:[
                            "msgtype":.string("m.text"),"body":.string("正文"),"org.agentteams.reply_txn":.string("matrix-reply:a")]),
                         event(4,[block],extra:["body":.string("执行过程")]),
                         event(5,[],extra:["com.agentteams.execution":.object(["status":.string("running"),"run_id":.string("$origin")])])])
            #expect(room.timeline.map(\.id) == ["$1","$2","$3","$5"])
            let rows = room.conversation(agents:[agent,"@other:s"])
            #expect(rows.map(\.id) == ["$2","$1"])
            #expect(rows.first?.process?.status == nil)
            #expect(rows.last?.message.body == "正文")
            #expect(rows.last?.process?.status == "completed")
            #expect(rows.last?.eventIDs == ["$1","$3","$4","$5"])
        }
    }

    @Test func quietEndWithoutStepsDoesNotLeaveRunningNoticeBesideReply() {
        var room = ChatRoom(id:"!room:s")
        room.ingest([event(1,[],extra:["com.agentteams.execution":.object(["status":.string("running"),"run_id":.string("$origin")])]),
                     event(2,[],extra:["org.agentteams.run_id":.string(run),"msgtype":.string("m.text"),"body":.string("你好")]),
                     event(3,[["type":.string("end"),"kind":.string("quiet")]])])
        let rows = room.conversation(agents:[agent])
        #expect(rows.map(\.id) == ["$2"])
        #expect(rows.first?.eventIDs == ["$1","$2","$3"])
    }

    @Test func failedAndCancelledEndKeepDetailsAndCloseProgress() {
        for type in ["error","end"] {
            for (kind,status) in [("failed","failed"),("cancelled","stopped")] {
                var room = ChatRoom(id:"!room:s")
                let block: [String:JSONValue] = ["type":.string(type),"payload":.object([
                    "kind":.string(kind),"title":.string("原因")])]
                room.ingest([event(1,[start]),event(2,[block])])
                let rows = room.conversation(agents:[agent])
                #expect(rows.map(\.id) == ["$1","$2"])
                #expect(rows.first?.process?.status == status)
                #expect(rows.last?.message.segments.first?.block == block)
            }
        }
    }

    @Test func embeddedEndKeepsOtherContentAndRealErrors() {
        var room = ChatRoom(id:"!room:s")
        let error: [String:JSONValue] = ["type":.string("error"),"message":.string("真实错误")]
        room.ingest([event(1,[start,["type":.string("end"),"kind":.string("completed")]]),event(2,[error])])
        let rows = room.conversation(agents:[agent])
        #expect(rows.map(\.id) == ["$1","$2"])
        #expect(rows.first?.process?.status == "completed")
        #expect(rows.last?.message.segments.first?.block == error)
    }

    @Test func hermesQuietEndingNeverCreatesAnErrorRow() {
        var room = ChatRoom(id:"!room:s")
        let quiet = event(2,[["type":.string("error"), "kind":.string("quiet"), "title":.string("已处理")]],
                          extra:["msgtype":.string("m.notice"), "body":.string("执行过程")])
        room.ingest([quiet])
        #expect(room.timeline.isEmpty)
        room.ingest([event(1,[],extra:["org.agentteams.run_id":.string(run), "msgtype":.string("m.text"),
                                       "body":.string("大家好")])])
        #expect(room.timeline.map(\.id) == ["$1"])
        room.ingest([event(3,[["type":.string("error"), "kind":.string("failed")]])])
        #expect(room.timeline.map(\.id) == ["$1", "$3"])
    }

    @Test func persistedTeamReplyEndsPreviewAndQuietMarkerInEitherOrder() {
        let preview = event(1,[["type":.string("text"),"text":.string("预览")]],extra:[
            "org.agentteams.answer_preview":.bool(true), "org.agentteams.streaming":.bool(true)])
        let quiet = event(3,[["type":.string("error"),"payload":.object(["kind":.string("quiet")])]])
        let final = event(2,[["type":.string("text"),"text":.string("结果")]],
                          extra:["body":.string("结果"),"msgtype":.string("m.text")])
        var room = ChatRoom(id:"!room:s")
        room.ingest([preview,quiet,final])
        #expect(room.timeline.map(\.id) == ["$2"])
        let quoted = event(4,[],extra:["org.agentteams.run_id":.string(run),"msgtype":.string("m.text"),
            "org.agentteams.reply_txn":.string("matrix-reply:answer"),"body":.string("回复"),
            "org.agentteams.progress_only":.bool(true),
            "m.relates_to":.object(["m.in_reply_to":.object(["event_id":.string("$origin")])])])
        room.events.removeValue(forKey:"$2")
        room.ingest([quoted])
        #expect(room.timeline.map(\.body) == ["回复"])
    }

    @Test func taskFailureCanBeInsideSuccessfulMCPResponse() throws {
        let result = JSONValue.object(["content":.array([.object(["type":.string("text"),
            "text":.string(#"{"ok":false,"error":{"message":"缺少团队"}}"#)])])])
        var room = ChatRoom(id:"!room:s")
        room.ingest([event(1,[["type":.string("tool_call"),"tool_name":.string("teamharness.task"),
                               "status":.string("succeeded"),"result":result]])])
        let process = try #require(room.conversation(agents:[agent]).first?.process)
        #expect(process.failures == 1)
        #expect(process.steps.first?.failureReason == "缺少团队")
    }

    @Test func harnessDeliveryFailureOverridesSuccessfulTransportOnlyForKnownTools() {
        for tool in ["teamharness.artifact","mcp__teamharness__message","other.message"] {
            let step = RunProcess.Step(id:"call",data:[
                "tool_name":.string(tool),"status":.string("succeeded"),
                "result":.object(["content":.array([.object(["type":.string("text"),
                    "text":.string(#"{"ok":false,"error":"发送未确认"}"#)])])])])
            #expect(step.failed == (tool != "other.message"))
            #expect(step.failureReason == (tool == "other.message" ? nil : "发送未确认"))
            #expect(step.taskReceipt == nil)
        }
    }

    @Test func roomSummarySkipsInternalThinkingAndShowsLatestVisibleText() {
        var room = ChatRoom(id:"!room:s")
        room.ingest([event(1,[],extra:["body":.string("提问")]),
                     event(2,[thinking],extra:["body":.string("摘要"),"org.agentteams.streaming":.bool(true)])])
        #expect(room.lastDisplayMessage?.id == "$1")
        room.ingest([event(3,[],extra:["msgtype":.string("m.text"), "body":.string("任务已完成"),
                                       "org.agentteams.progress_only":.bool(true)])])
        #expect(room.lastDisplayMessage?.body == "任务已完成")
    }
}

extension ProcessTests {
    @Test func qwenEditedPlaceholderKeepsThreadThoughtsAndRoomCallsTogether() throws {
        let key = JSONValue.string("qwenpaw:deploy")
        var room = ChatRoom(id:"!room:s")
        let root = event(1,[],extra:["msgtype":.string("m.notice"), "body":.string("处理中..."),
            "org.agentteams.progress_only":.bool(true), "org.agentteams.run_id":key])
        func progress(_ n: Int, thread: String? = nil) -> MatrixEvent {
            var block = thread == nil ? start : thinking
            if thread == nil { block["tool_call_id"] = .string("call-\(n)") }
            var fields: [String:JSONValue] = ["org.agentteams.progress_only":.bool(true),
                "org.agentteams.run":.object(["version":.string("1"),"run_id":key,"blocks":.array([.object(block)])])]
            if let thread { fields["m.relates_to"] = .object(["rel_type":.string("m.thread"),"event_id":.string(thread)]) }
            return event(n,[],extra:fields)
        }
        room.ingest([root,progress(2,thread:"$1"),progress(3),progress(4,thread:"$1"),progress(5)])
        let live = room.conversation(agents:[agent])
        #expect(live.map(\.id) == ["$1"])
        #expect(live.first?.process?.steps.count == 4)
        room.ingest([event(6,[],extra:["m.relates_to":.object(["rel_type":.string("m.replace"),"event_id":.string("$1")]),
            "m.new_content":.object(["msgtype":.string("m.text"),"body":.string("部署完成"),"org.agentteams.run_id":key])])])
        let rows = room.conversation(agents:[agent])
        #expect(rows.map(\.id) == ["$1"])
        let result = try #require(rows.first)
        #expect(result.message.body == "部署完成" && result.processOrigin != nil)
        #expect(result.process?.calls == 2 && result.process?.status == "completed")
        #expect(result.eventIDs == ["$1","$2","$3","$4","$5","$6"])
        room.ingest([event(7,[],extra:["msgtype":.string("m.notice"),"org.agentteams.progress_only":.bool(true),
            "com.agentteams.execution":.object(["run_id":.string("$source"),"status":.string("completed")])])])
        #expect(room.conversation(agents:[agent]).count == 1)
        room.ingest([progress(8,thread:"$other")])
        #expect(room.conversation(agents:[agent]).count == 2)
    }
}

extension ProcessTests {
    @Test func submissionReceiptKeepsLeaderProgressTogether() {
        var room = ChatRoom(id:"!room:s")
        let worker = "@worker:s"
        let status: [String:JSONValue] = ["com.agentteams.execution":.object([
            "status":.string("completed"),"message_run_id":.string(run),"run_id":.string("control")])]
        let receipt: JSONValue = .object(["channel_meta":.object([
            "sender_id":.string(worker),"agent_matrix_user_id":.string(agent),
            "teamharness_coordination":.object(["kind":.string("task_submitted")])])])
        room.ingest([event(1,[thinking]),
                     event(2,[],sender:worker,extra:["body":.string("请核对进展"),"org.agentteams.coordination":receipt]),
                     event(3,[start]),event(4,[],extra:status)])
        let rows = room.conversation(agents:[agent,worker])
        #expect(rows.map(\.id) == ["$1","$2"])
        #expect(rows.first?.process?.steps.count == 2)
        #expect(rows.first?.process?.status == "completed")
        #expect(rows.first?.eventIDs.isSuperset(of:["$1","$3","$4"]) == true)
        #expect(rows.last?.message.body == "请核对进展")
    }
}

@Test func groupedProgressKeepsExecutionCountsAndUsesStableSteps() throws {
    let json = #"{"task":{"id":"main","progressGroups":[{"title":"QA","status":"planned","steps":["test","repeat"]}],"persist":{"mode":"follow_up","state":"tracking","generation":"a","details":{"done":18,"total":22,"groupDone":2,"groupTotal":6}}}}"#
    let task = try JSONDecoder().decode(TaskSnapshot.self,from:Data(json.utf8)).task
    #expect(task.persist?.progress == "阶段 2/6")
    #expect(task.persist?.details?.total == 22)
    #expect(task.progressGroups?.first?.steps == ["test","repeat"])
}
