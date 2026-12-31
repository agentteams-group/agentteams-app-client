import Testing
import Foundation
import ATCore
@testable import ATUI

struct HistoryAnchorTests {
    @Test func readingPreservesMeasuredRowsAcrossStreamingAndPrepending() {
        func boundary(_ count:Int, _ start:Int?, following:Bool = false) -> Int {
            HistoryFrames.visibleBoundary(count:count,measuredStart:start,pageSize:12,following:following)
        }
        #expect(boundary(63,nil) == 0)
        #expect(boundary(65,0) == 0)
        #expect(boundary(92,0) == 0)
        #expect(boundary(104,12) == 12)
        #expect(boundary(104,12,following:true) == 84)
        #expect(boundary(120,84) == 84)
        #expect(boundary(62,40) == 40)
    }

    @Test func measuredTailGrowsByWholePagesAndSurvivesPrepending() {
        func boundary(_ count: Int, _ start: Int) -> Int {
            HistoryFrames.tailBoundary(count:count,start:start,pageSize:12)
        }
        #expect(boundary(0,0) == 0)
        #expect(boundary(35,23) == 23)
        #expect(boundary(36,23) == 23)
        #expect(boundary(86,73) == 73)
        #expect(boundary(47,23) == 35)
        #expect(boundary(2000,0) == 1980)
    }

    @Test func tailCorrectionCoversBothDirectionsAndIgnoresShortLists() {
        func displaced(_ end: CGFloat, height: CGFloat = 2000) -> Bool {
            HistoryFrames.needsTailCorrection(contentHeight:height,visibleEnd:end,
                bottomInset:80,viewport:800,topInset:120)
        }
        #expect(displaced(1450))
        #expect(displaced(2710))
        #expect(!displaced(2080))
        #expect(!displaced(2073))
        #expect(!displaced(680,height:200))
    }

    @Test func processGrowthRetriesUntilLastStepIsVisible() {
        func correction(_ rows:Int, _ offset:CGFloat = 0) -> TailCorrection? {
            TailCorrection(contentHeight:CGFloat(rows)*27,visibleEnd:135+offset,
                           bottomInset:0,viewport:135,topInset:0)
        }
        #expect(correction(3) == nil)
        #expect(correction(6) != nil)
        #expect(correction(6) != correction(7))
        #expect(correction(7) == correction(7,12))
        #expect(correction(7,54) == nil)
    }

    @Test func emptyViewportRetainsLastMessageAndIgnoresBottomSentinel() {
        let viewport = TimelineViewport()
        #expect(viewport.update([]))
        #expect(viewport.last == nil)
        #expect(!viewport.update(["bottom","$video"]))
        #expect(viewport.update(["bottom"]))
        #expect(viewport.update([]))
        #expect(viewport.last == "$video")
        #expect(!viewport.update(["$reply"]))
        #expect(viewport.last == "$reply")
    }

    @Test func historyOnlyLoadsAfterUserScrollAtVisibleTop() {
        // The navigation bar can push the resting content offset below zero.
        #expect(HistoryFrames.reachedTop(offset:-104,topInset:104,userScroll:true))
        #expect(HistoryFrames.reachedTop(offset:-120,topInset:104,userScroll:true))
        #expect(HistoryFrames.reachedTop(offset:1,topInset:0,userScroll:true))
        #expect(!HistoryFrames.reachedTop(offset:-66,topInset:104,userScroll:true))
        #expect(!HistoryFrames.reachedTop(offset:-104,topInset:104,userScroll:false))
    }

    @Test func historyTracksOnlyAnchorsStartingInsideViewport() throws {
        func anchor(_ y: CGFloat) -> HistoryFrames.Anchor? {
            HistoryFrames.Anchor.visible("reply",frame:CGRect(x:0,y:y,width:300,height:700),
                                         viewport:600,screenY:100+y)
        }
        #expect(anchor(-1) == nil)
        let clipped = HistoryFrames.Anchor.visible("long",frame:CGRect(x:0,y:-50,width:300,height:800),
                                                   viewport:600,screenY:34,includeClipped:true)
        #expect(clipped?.screenY == 34)
        #expect(clipped?.alignment == 0)
        #expect(anchor(600) == nil)
        let first = try #require(anchor(0))
        #expect(first.screenY == 100)
        #expect(first.alignment == 0.5)
        let frames = HistoryFrames()
        frames.record(first)
        #expect(!frames.needsRestore(first))
        frames.remove(first.id)
        #expect(frames.needsRestore(first))
    }

    @Test func historyPrefersVisibleAnswerWhenToolRowsCanRegroup() throws {
        let events = try JSONDecoder().decode([MatrixEvent].self,from:Data(#"""
        [
          {"type":"m.room.message","event_id":"$tool","sender":"@agent:s","origin_server_ts":1,
           "content":{"org.agentteams.run":{"version":"1","run_id":"r","blocks":[{"type":"tool_call","tool_name":"execute_command","tool_call_id":"a","status":"running"}]}}},
          {"type":"m.room.message","event_id":"$answer","sender":"@agent:s","origin_server_ts":2,"content":{"body":"结果"}}
        ]
        """#.utf8))
        var room = ChatRoom(id:"!r:s")
        room.ingest(events)
        let ids = HistoryFrames.candidates(room.conversation(agents:["@agent:s"]))
        let frames = HistoryFrames()
        frames.record("$tool",frame:CGRect(x:0,y:70,width:300,height:40),viewport:600,screenY:180)
        #expect(frames.anchor(ids,highlighted:nil)?.id == "$tool")
        frames.record("$answer",frame:CGRect(x:0,y:117,width:300,height:700),viewport:600,screenY:227)
        #expect(frames.anchor(ids,highlighted:nil)?.id == "$answer")
        #expect(frames.anchor(ids,highlighted:"$tool")?.id == "$tool")
    }

    @Test(arguments: [999, 1000])
    func shortRepliesNeverShowZeroSeconds(milliseconds: Int) throws {
        let events = try JSONDecoder().decode([MatrixEvent].self, from:Data(#"""
        [
          {"type":"m.room.message","event_id":"$preview","sender":"@a:s","origin_server_ts":1000,
           "content":{"msgtype":"m.notice","org.agentteams.run_id":"r","org.agentteams.answer_preview":true,"body":"你好"}},
          {"type":"m.room.message","event_id":"$answer","sender":"@a:s","origin_server_ts":\#(1000 + milliseconds),
           "content":{"msgtype":"m.text","org.agentteams.run_id":"r","body":"你好！"}}
        ]
        """#.utf8))
        var room = ChatRoom(id:"!r:s")
        room.ingest(events)
        let cache = TimelineCache()
        _ = cache.rows(in:room,agents:["@a:s"],thread:nil)
        #expect(cache.turnDurations["$answer"] == (milliseconds < 1000 ? "用时不到 1 秒" : "用时 1 秒"))
    }

    @Test func previewRevisionsAndCoalescedAnswersUseDifferentPresentation() throws {
        let events = try JSONDecoder().decode([MatrixEvent].self,from:Data(#"""
        [
          {"type":"m.room.message","event_id":"$q","sender":"@u:s","origin_server_ts":1,"content":{"msgtype":"m.text","body":"提问"}},
          {"type":"m.room.message","event_id":"$a","sender":"@a:s","origin_server_ts":1000,"content":{"msgtype":"m.notice","org.agentteams.run_id":"r","org.agentteams.streaming":true,"org.agentteams.answer_preview":true,"body":"第一段"}},
          {"type":"m.room.message","event_id":"$b","sender":"@a:s","origin_server_ts":1800,"content":{"m.relates_to":{"rel_type":"m.replace","event_id":"$a"},"m.new_content":{"msgtype":"m.notice","org.agentteams.run_id":"r","org.agentteams.streaming":true,"org.agentteams.answer_preview":true,"body":"第一段，第二段"}}},
          {"type":"m.room.message","event_id":"$c","sender":"@a:s","origin_server_ts":3000,"content":{"msgtype":"m.text","org.agentteams.run_id":"r","body":"第一段，第二段"}}
        ]
        """#.utf8))
        var room = ChatRoom(id:"!r:s")
        let live = TimelineCache(), batched = TimelineCache()
        func rows(_ cache: TimelineCache) -> [ConversationRow] { cache.rows(in:room,agents:["@a:s"],thread:nil) }
        room.ingest([events[0]])
        _ = rows(batched)
        room.ingest([events[1]])
        #expect(rows(live).last?.message.body == "第一段")
        room.ingest([events[2]])
        #expect(rows(live).last?.id == "$a")
        #expect(rows(live).last?.message.body == "第一段，第二段")
        room.ingest([events[3]])
        #expect(rows(live).map(\.id) == ["$q","$c"])
        #expect(live.progressiveID == nil)
        #expect(live.turnDurations["$c"] == "用时 2 秒")
        _ = rows(batched)
        #expect(batched.progressiveID == "$c")
        _ = batched.rows(in:room,agents:["@a:s"],thread:nil,live:false)
        #expect(rows(batched).last?.message.body == "第一段，第二段")
        #expect(batched.progressiveID == nil)
        let history = TimelineCache()
        _ = rows(history)
        #expect(history.progressiveID == nil)
    }

    @Test func directAnswerKeepsReceiptsWithoutReplayingEndedPreview() throws {
        let events = try JSONDecoder().decode([MatrixEvent].self,from:Data(#"""
        [
          {"type":"m.room.message","event_id":"$start","sender":"@a:s","origin_server_ts":1000,"content":{"msgtype":"m.notice","body":"正在执行","com.agentteams.execution":{"run_id":"q","status":"running"}}},
          {"type":"m.room.message","event_id":"$preview","sender":"@a:s","origin_server_ts":5000,"content":{"msgtype":"m.notice","body":"正文","org.agentteams.answer_preview":true,"org.agentteams.answer_segment":true,"org.agentteams.streaming":true,"org.agentteams.progress_only":true,"org.agentteams.run":{"version":"1","run_id":"codex:message:!r:s:q","blocks":[{"type":"text","text":"正文"}]}}},
          {"type":"m.room.message","event_id":"$end","sender":"@a:s","origin_server_ts":7000,"content":{"msgtype":"m.notice","body":"已完成","org.agentteams.progress_only":true,"org.agentteams.run":{"version":"1","run_id":"codex:message:!r:s:q","blocks":[{"type":"end","kind":"completed","title":"已完成"}]}}},
          {"type":"m.room.message","event_id":"$answer","sender":"@a:s","origin_server_ts":7800,"content":{"msgtype":"m.text","body":"正文","org.agentteams.run_id":"codex:message:!r:s:q"}},
          {"type":"m.room.message","event_id":"$done","sender":"@a:s","origin_server_ts":7900,"content":{"msgtype":"m.notice","body":"本轮已结束","com.agentteams.execution":{"run_id":"q","status":"completed","message_id":"$answer"}}}
        ]
        """#.utf8))
        let cache = TimelineCache()
        var room = ChatRoom(id:"!r:s")
        for event in events {
            room.ingest([event])
            _ = cache.rows(in:room,agents:["@a:s"],thread:nil,assistant:true)
            #expect(cache.progressiveID == nil)
            if event.event_id == "$end" { #expect(cache.directRuns["$preview"]?.finish == 7000) }
            if event.event_id == "$answer" { #expect(cache.directRuns["$answer"]?.finish == 7000) }
        }
        let run = try #require(cache.directRuns["$answer"])
        #expect(run.start == 1000)
        #expect(run.output == 5000)
        #expect(run.finish == 7900)
        #expect(cache.turnDurations["$answer"] == "用时 6 秒")
    }

    @Test func automaticAgentLinksDoNotBecomeVisibleQuotes() throws {
        let events = try JSONDecoder().decode([MatrixEvent].self,from:Data(#"""
        [
          {"type":"m.room.message","event_id":"$q","sender":"@u:s","origin_server_ts":1,
           "content":{"body":"有哪些成员","msgtype":"m.text"}},
          {"type":"m.room.message","event_id":"$auto","sender":"@leader:s","origin_server_ts":2,
           "content":{"body":"四位","msgtype":"m.text","org.agentteams.run_id":"r","org.agentteams.reply_txn":"matrix-reply:1","m.relates_to":{"m.in_reply_to":{"event_id":"$q"}}}},
          {"type":"m.room.message","event_id":"$manual","sender":"@u:s","origin_server_ts":3,
           "content":{"body":"详细介绍","msgtype":"m.text","m.relates_to":{"m.in_reply_to":{"event_id":"$auto"}}}},
          {"type":"m.room.message","event_id":"$fallback","sender":"@u:s","origin_server_ts":4,
           "content":{"body":"话题","msgtype":"m.text","m.relates_to":{"rel_type":"m.thread","event_id":"$q","is_falling_back":true,"m.in_reply_to":{"event_id":"$q"}}}},
          {"type":"m.room.message","event_id":"$quoted","sender":"@leader:s","origin_server_ts":5,
           "content":{"body":"> <@u:s> 有哪些成员\n\n补充","msgtype":"m.text","org.agentteams.run_id":"r2","m.relates_to":{"m.in_reply_to":{"event_id":"$q"}}}}
        ]
        """#.utf8))
        var room = ChatRoom(id:"!team:s")
        room.ingest(events)
        let messages = Dictionary(uniqueKeysWithValues:room.messages.map { ($0.id,$0) })
        let automatic = try #require(messages["$auto"])
        #expect(automatic.replyID == "$q")
        #expect(automatic.visibleQuoteID(isAgent:true) == nil)
        #expect(messages["$manual"]?.visibleQuoteID(isAgent:false) == "$auto")
        #expect(messages["$fallback"]?.visibleQuoteID(isAgent:false) == nil)
        #expect(messages["$quoted"]?.visibleQuoteID(isAgent:true) == "$q")
    }

    @Test func elapsedUsesFirstVisibleRunStepAndFinalRevisionOnly() throws {
        let events = try JSONDecoder().decode([MatrixEvent].self,from:Data(#"""
        [
          {"type":"m.room.message","event_id":"$step","sender":"@a:s","origin_server_ts":19695,
           "content":{"org.agentteams.run":{"version":"1","run_id":"r","blocks":[{"type":"thinking","content":"查团队"}]}}},
          {"type":"m.room.message","event_id":"$tool","sender":"@a:s","origin_server_ts":20593,
           "content":{"org.agentteams.run":{"version":"1","run_id":"r","blocks":[{"type":"tool_call","tool_call_id":"c","status":"succeeded","started_at":1,"finished_at":4}]}}},
          {"type":"m.room.message","event_id":"$other","sender":"@b:s","origin_server_ts":21000,
           "content":{"msgtype":"m.text","org.agentteams.run_id":"r","body":"另一位助手"}},
          {"type":"m.room.message","event_id":"$thread","sender":"@a:s","origin_server_ts":22000,
           "content":{"msgtype":"m.text","org.agentteams.run_id":"r","body":"另一话题","m.relates_to":{"rel_type":"m.thread","event_id":"$root"}}},
          {"type":"m.room.message","event_id":"$live","sender":"@a:s","origin_server_ts":41898,
           "content":{"msgtype":"m.text","org.agentteams.run_id":"r","body":"查看中","org.agentteams.streaming":true}},
          {"type":"m.room.message","event_id":"$end","sender":"@a:s","origin_server_ts":43263,
           "content":{"m.relates_to":{"rel_type":"m.replace","event_id":"$live"},"m.new_content":{"msgtype":"m.text","org.agentteams.run_id":"r","body":"2 个团队"}}},
          {"type":"m.room.redaction","event_id":"$hide","redacts":"$end","origin_server_ts":45000,"content":{}}
        ]
        """#.utf8))
        var room = ChatRoom(id:"!r:s")
        let cache = TimelineCache()
        func durations() -> [String:String] {
            _ = cache.rows(in:room,agents:["@a:s","@b:s"],thread:nil)
            return cache.turnDurations
        }
        room.ingest(Array(events.prefix(5)))
        #expect(durations().isEmpty)
        room.ingest([events[5]])
        #expect(durations() == ["$live":"用时 23 秒"])
        _ = cache.rows(in:room,agents:["@a:s"],thread:"$root")
        #expect(cache.turnDurations.isEmpty)
        #expect(durations()["$live"] == "用时 23 秒")
        room.ingest([events[6]])
        #expect(durations().isEmpty)
    }

    @Test func timelineReusesOnlyUnchangedMessages() throws {
        let events = try JSONDecoder().decode([MatrixEvent].self,from:Data(#"""
        [
          {"type":"m.room.message","event_id":"$root","sender":"@agent:s","origin_server_ts":10,"content":{"body":"开始"}},
          {"type":"m.room.message","event_id":"$reply","sender":"@a:s","origin_server_ts":20,"content":{"body":"回复","m.relates_to":{"rel_type":"m.thread","event_id":"$root"}}},
          {"type":"m.room.message","event_id":"$prior","sender":"@a:s","origin_server_ts":5,"content":{"body":"历史"}},
          {"type":"m.room.message","event_id":"$edit","sender":"@agent:s","origin_server_ts":30,"content":{"m.relates_to":{"rel_type":"m.replace","event_id":"$root"},"m.new_content":{"body":"结束"}}},
          {"type":"m.room.redaction","event_id":"$redact","redacts":"$edit","origin_server_ts":40,"content":{}},
          {"type":"m.fully_read","content":{"event_id":"$root"}}
        ]
        """#.utf8))
        var room = ChatRoom(id:"!r:s")
        let cache = TimelineCache()
        func rows(_ thread:String? = nil) -> [ConversationRow] {
            cache.rows(in:room,agents:["@agent:s"],thread:thread)
        }
        room.ingest([events[0],events[1]])
        let original = try #require(room.messageRevision)
        #expect(rows().map(\.id) == ["$root","$reply"])
        room.ingest([events[5]])
        #expect(room.messageRevision == original)
        room.previousBatch = "page"
        room.prepend([events[2]],end:nil,from:"page")
        #expect(room.messageRevision != original)
        #expect(rows().map(\.id) == ["$prior","$root","$reply"])
        #expect(rows("$root").map(\.id) == ["$root","$reply"])
        var other = room
        room.ingest([events[3]])
        other.ingest([events[4]])
        #expect(room.messageRevision != other.messageRevision)
        #expect(rows().map(\.message.body) == ["历史","结束","回复"])
        room.ingest([events[4]])
        #expect(rows().map(\.message.body) == ["历史","开始","回复"])
        room.events.removeValue(forKey:"$prior")
        #expect(rows().map(\.id) == ["$root","$reply"])
        room.events.removeValue(forKey:"$reply")
        #expect(rows().map(\.id) == ["$root"])
        #expect(cache.rows(in:nil,agents:[],thread:nil).isEmpty)
    }

    @Test func timelineUpdatesForAgentChangesAndRoomReplacement() throws {
        let event = try JSONDecoder().decode(MatrixEvent.self,from:Data(#"""
        {"type":"m.room.message","event_id":"$step","sender":"@agent:s","origin_server_ts":1,
         "content":{"org.agentteams.run":{"version":"1","run_id":"r","blocks":[{"type":"tool_call","tool_name":"execute_command","tool_call_id":"a","status":"running"}]}}}
        """#.utf8))
        let cache = TimelineCache()
        var room = ChatRoom(id:"!r:s")
        room.ingest([event])
        #expect(cache.rows(in:room,agents:["@agent:s"],thread:nil).first?.process?.calls == 1)
        #expect(cache.rows(in:room,agents:["@agent:other"],thread:nil).first?.process == nil)
        room = ChatRoom(id:room.id)
        room.ingest([])
        #expect(cache.rows(in:room,agents:["@agent:other"],thread:nil).isEmpty)
    }

    @Test func keyboardAndComposerDoNotCountAsVisibleMessages() {
        // iPhone 17 Pro, with a focused composer and 242 pt of the history below the reader.
        #expect(!HistoryFrames.isNearBottom(contentHeight:1794, visibleEnd:1943, bottomInset:391.33))
        #expect(HistoryFrames.isNearBottom(contentHeight:1794, visibleEnd:2178, bottomInset:391.33))
        #expect(!HistoryFrames.isNearBottom(contentHeight:1794, visibleEnd:1840, bottomInset:90))
        #expect(HistoryFrames.isNearBottom(contentHeight:1794, visibleEnd:1856, bottomInset:90))
        #expect(HistoryFrames.isNearBottom(contentHeight:300, visibleEnd:800, bottomInset:90))
        #expect(!HistoryFrames.isNearBottom(contentHeight:900, visibleEnd:871, bottomInset:0))
    }

    @Test func restoreFileOnlyWhenReturnLayoutMovedIt() throws {
        let frames = HistoryFrames()
        let card = CGRect(x:0,y:121,width:378,height:345)
        frames.record("deck",frame:card,viewport:545,screenY:236.83)
        let saved = try #require(frames.anchor(["deck"],highlighted:nil))
        frames.record("deck",frame:card,viewport:545,screenY:237)
        #expect(!frames.needsRestore(saved))
        frames.record("deck",frame:card.offsetBy(dx:0,dy:100),viewport:545,screenY:336.83)
        #expect(frames.needsRestore(saved))
        frames.record("deck",frame:card.offsetBy(dx:0,dy:-987),viewport:545,screenY:-750.17)
        #expect(frames.needsRestore(saved))
    }

    @Test func keepsBubbleOffsetAndAvoidsOffscreenSearchMatch() {
        let frames = HistoryFrames()
        frames.record("a",frame:CGRect(x:0,y:80,width:300,height:44),viewport:600,screenY:80)
        frames.record("b",frame:CGRect(x:0,y:133,width:300,height:68),viewport:600,screenY:133)
        frames.record("off",frame:CGRect(x:0,y:700,width:300,height:20),viewport:600,screenY:700)
        let anchor = frames.anchor(["a","b","off"],highlighted:"b")
        #expect(anchor?.id == "b")
        #expect(anchor?.alignment == 0.25)
        #expect(frames.anchor(["a","b","off"],highlighted:"off")?.id == "a")
        #expect(frames.anchor(["off"],highlighted:nil) == nil)
    }

    @Test func liveEditArrivingDuringHistoryDoesNotDisappearWithOlderRows() throws {
        var room = ChatRoom(id:"!r:s")
        let events = try JSONDecoder().decode([MatrixEvent].self,from:Data(#"""
        [
          {"type":"m.room.message","event_id":"$root","sender":"@agent:s","origin_server_ts":20,"content":{"body":"收到"}},
          {"type":"m.room.message","event_id":"$prior","sender":"@a:s","origin_server_ts":10,"content":{"body":"更早"}},
          {"type":"m.room.message","event_id":"$edit","sender":"@agent:s","origin_server_ts":30,"content":{"m.relates_to":{"rel_type":"m.replace","event_id":"$root"},"m.new_content":{"body":"已核对"}}},
          {"type":"m.room.redaction","event_id":"$redact","redacts":"$edit","origin_server_ts":40,"content":{}}
        ]
        """#.utf8))
        room.ingest([events[0]])
        let original = room.latestEventID
        room.ingest([events[1]])
        #expect(!room.latestMessageAdvanced(from:original,to:room.latestEventID))
        room.ingest([events[2]])
        let revision = room.latestEventID
        #expect(room.latestMessageAdvanced(from:original,to:revision))
        #expect(room.messages.map(\.body) == ["更早","已核对"])
        room.ingest([events[3]])
        #expect(!room.latestMessageAdvanced(from:revision,to:room.latestEventID))
    }

    @Test func preparedPagePreservesReceiptsAndRejectsConcurrentEdits() async throws {
        var room = ChatRoom(id:"!r:s")
        let events = try JSONDecoder().decode([MatrixEvent].self,from:Data(#"""
        [
          {"type":"m.room.message","event_id":"$now","sender":"@a:s","origin_server_ts":20,"content":{"body":"new"}},
          {"type":"m.room.message","event_id":"$old","sender":"@a:s","origin_server_ts":10,"content":{"body":"old"}},
          {"type":"m.room.message","event_id":"$edit","sender":"@a:s","origin_server_ts":30,"content":{"m.relates_to":{"rel_type":"m.replace","event_id":"$now"},"m.new_content":{"body":"updated"}}}
        ]
        """#.utf8))
        room.ingest([events[0]])
        room.previousBatch = "a"
        let original = try #require(room.messageRevision)
        let request = AppStore.HistoryRequest(first:"$now",agents:["@a:s"],thread:nil,assistant:true)
        let (prepared,rows) = await request.prepare(room,events:[events[1]],cursor:"b",start:"a")
        var changed = room
        changed.ingest([events[2]])
        let rejected = changed.applyPreparedHistory(prepared,revision:original,from:"a")
        #expect(!rejected)
        #expect(changed.messages.last?.body == "updated")
        room.receipts["@u:s"] = "$now"
        let accepted = room.applyPreparedHistory(prepared,revision:original,from:"a")
        #expect(accepted)
        #expect(room.receipts["@u:s"] == "$now")
        #expect(room.previousBatch == "b")
        #expect(rows.map(\.id) == ["$old","$now"])
        #expect(room.messageRevision == prepared.messageRevision)
    }

    @Test func tallBubbleStaysBelowTopAfterPrepending() throws {
        let frames = HistoryFrames()
        for height: CGFloat in [510,600,604,1800] {
            frames.record("a",frame:CGRect(x:0,y:120,width:300,height:height),viewport:600,screenY:199)
            let anchor = try #require(frames.anchor(["a"],highlighted:nil))
            #expect(anchor.alignment == (height >= 600 ? 0.5 : 1))
            #expect(anchor.correction(at:1262) == 1063)
            #expect(anchor.correction(at:112) == -87)
            #expect(anchor.correction(at:199) == 0)
        }
        frames.record("a",frame:CGRect(x:0,y:0,width:300,height:600),viewport:0,screenY:0)
        #expect(frames.anchor(["a"],highlighted:nil) == nil)
    }
}
