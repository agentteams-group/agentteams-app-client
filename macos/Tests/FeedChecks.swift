import ATCore
import Foundation

func sampleEvent(_ id: String,_ time: Int,_ data: Object,from: String = "@agent:s",type: String = "m.room.message") throws -> MatrixEvent {
    let object: Object = ["event_id":.string(id),"origin_server_ts":.number(Double(time)),"sender":.string(from),
                          "type":.string(type),"content":.object(data)]
    return try JSONDecoder().decode(MatrixEvent.self,from:JSONEncoder().encode(object))
}

func checkFeed() throws {
    do {
        var history = ChatRoom(id:"!history:s")
        let run = "qwenpaw:turn"
        let anchor:Object = ["body":.string("等待"),"msgtype":.string("m.notice"),
                             "org.agentteams.progress_only":.bool(true),"org.agentteams.run_id":.string(run)]
        let answer:Object = ["body":.string("答复"),"msgtype":.string("m.text"),"org.agentteams.run_id":.string(run)]
        let edit:Object = ["m.new_content":.object(answer),
                           "m.relates_to":.object(["rel_type":.string("m.replace"),"event_id":.string("$root")])]
        var step = anchor
        step["org.agentteams.run"] = .object(["run_id":.string(run),"blocks":.array([.object(["type":.string("thinking")])])])
        var threaded = step
        threaded["m.relates_to"] = .object(["rel_type":.string("m.thread"),"event_id":.string("$root")])
        history.ingest(try [sampleEvent("$root",100,anchor),sampleEvent("$room",200,step),
                            sampleEvent("$thread",300,threaded),sampleEvent("$final",400,edit),
                            sampleEvent("$other",500,threaded,from:"@other:s")])
        let merged = RoomFeed(history,agents:["@agent:s","@other:s"])
        precondition(merged.bubbles.count == 2 && merged.bubbles.first?.text == "答复")
        precondition(merged.process["$root"]?.count == 2 && merged.process["$other"]?.count == 1)
    }

    var linked = ChatRoom(id:"!linked:s")
    let relation:JSONValue = .object(["m.in_reply_to":.object(["event_id":.string("$question")])])
    let progress:Object = ["org.agentteams.progress_only":.bool(true),"body":.string("检查"),
        "org.agentteams.run":.object(["run_id":.string("A"),"blocks":.array([
            .object(["type":.string("tool_call"),"tool_name":.string("read_file"),"arguments":.object(["path":.string("docs/hello.md")])])])])]
    let linkedAnswer:Object = ["body":.string("完成"),"msgtype":.string("m.text"),"m.relates_to":relation,"org.agentteams.run_id":.string("A")]
    linked.ingest(try [sampleEvent("$p",1000,progress),sampleEvent("$other",1100,linkedAnswer,from:"@other:s"),
                       sampleEvent("$a",1500,linkedAnswer),sampleEvent("$explicit",1700,["body":.string("> <@me:s> 你好\n\n答复"),"m.relates_to":relation])])
    let linkedFeed = RoomFeed(linked,agents:["@agent:s","@other:s"])
    precondition(linkedFeed.elapsedLabel(for:"$a") == "用时不到 1 秒")
    precondition(linkedFeed.messages.first { $0.id == "$a" }?.visibleReply(agent:true) == nil)
    precondition(linkedFeed.messages.last?.visibleReply(agent:true) == "$question" && linkedFeed.messages.last?.body == "答复")
    precondition(linkedFeed.matchesTool("$p",query:"HELLO.md") && !linkedFeed.matchesTool("$a",query:"hello"))
    let run = Execution(id:"A",agent:"@agent:s",group:false,capabilities:["stop","steer"])
    precondition(linkedFeed.controlAnchor(run) == "$p")
    print("PASS · scoped run duration, explicit quotes, tool search and active controls")
    var worker = ChatRoom(id:"!worker:s")
    var published = linkedAnswer
    published["org.agentteams.progress_only"] = .bool(true)
    published["org.agentteams.reply_txn"] = .string("task-reply:one")
    published["org.agentteams.run"] = .object(["version":.string("1"),"run_id":.string("A"),"blocks":.array([
        .object(["type":.string("text"),"text":.string("完成")])])])
    worker.ingest(try [sampleEvent("$p",1000,progress),sampleEvent("$other",1100,progress,from:"@other:s"),
                       sampleEvent("$a",2500,published),sampleEvent("$handoff",2600,["body":.string("交接下一节点")])])
    let combined = RoomFeed(worker,agents:["@agent:s","@other:s"])
    precondition(combined.bubbles.map(\.id) == ["$other","$p","$handoff"])
    precondition(combined.bubbles[1].message.id == "$a" && combined.bubbles[1].text == "完成")
    precondition(combined.process["$a"]?.count == 1 && combined.elapsedLabel(for:"$a") == "用时 1 秒")
    precondition(combined.root(for:"$a",in:worker) == "$p")
    print("PASS · Worker reply keeps its process and durable message together")
    var room = ChatRoom(id:"!room:s")
    let agents: Set<String> = ["@agent:s","@second:s"]
    func feed() -> RoomFeed { RoomFeed(room,agents:agents) }
    let root = try sampleEvent("$r",1,["body":.string("收到"),"org.agentteams.streaming":.bool(true)])
    func edit(_ id: String,_ ts: Int,_ text: String,live: Bool = true,from: String = "@agent:s") throws -> MatrixEvent {
        var replacement: Object = ["body":.string(text)]
        if live { replacement["m.streaming"] = .bool(true) }
        return try sampleEvent(id,ts,["body":.string("* " + text),"m.new_content":.object(replacement),
            "m.relates_to":.object(["rel_type":.string("m.replace"),"event_id":.string("$r")])],from:from)
    }
    let first = try edit("$e1",2,"收到补充")
    let next = try edit("$e2",4,"收到补充。正在核对")
    let final = try edit("$e3",6,"已完成核对",live:false)
    room.ingest([first])
    precondition(feed().messages.isEmpty)
    room.ingest([root])
    precondition(feed().messages.first?.body == "收到补充" && feed().receipt == "$e1")
    let other = try sampleEvent("$u",3,["body":.string("用户补充")],from:"@me:s")
    room.ingest([other,next])
    precondition(feed().messages.map(\.id) == ["$r","$u"] && feed().receipt == "$e2")
    room.ingest([final,next,final,try edit("$bad",7,"冒充",from:"@other:s")])
    precondition(feed().messages.first?.body == "已完成核对" && feed().receipt == "$e3")
    precondition(!feed().messages[0].streaming)
    let remove = try sampleEvent("$redact",8,["redacts":.string("$e3")],type:"m.room.redaction")
    room.ingest([remove])
    precondition(feed().messages.first?.body == "收到补充。正在核对" && feed().receipt == "$e2")
    let stop = try sampleEvent("$stop",9,["com.agentteams.execution":.object([
        "run_id":.string("run"),"status":.string("stopped"),"message_id":.string("$r")])])
    room.ingest([stop,try edit("$stale",10,"迟到片段")])
    precondition(feed().stopped.contains("$r") && feed().messages[0].body == "收到补充。正在核对")
    room.ingest([try sampleEvent("$hide",11,["redacts":.string("$r")],type:"m.room.redaction"),root])
    precondition(!feed().messages.contains { $0.id == "$r" })
    let group = try sampleEvent("$group",12,["version":.number(1),"action":.string("steer"),"body":.string("定向补充")],
                                from:"@me:s",type:"com.agentteams.group_control")
    room.ingest([group])
    precondition(feed().messages.last?.id == "$group")
    func tool(_ id:String,_ ts:Int,_ state:String,from:String = "@agent:s") throws -> MatrixEvent {
        let block: Object = ["type":.string("tool_call"),"tool_call_id":.string("call"),"status":.string(state)]
        return try sampleEvent(id,ts,["org.agentteams.progress_only":.bool(true),"org.agentteams.run":.object([
            "version":.string("1"),"run_id":.string("flow"),"blocks":.array([.object(block)])])],from:from)
    }
    room.ingest([try tool("$t1",13,"running"),try tool("$t2",14,"failed",from:"@second:s"),try tool("$t3",15,"succeeded")])
    let result = feed()
    precondition(result.process["$t1"]?.first?.text("status") == "succeeded")
    precondition(result.process["$t2"]?.first?.text("status") == "failed")
    precondition(result.owner["$t3"] == "$t1")
    let cancel = try sampleEvent("$cancel",17,["com.agentteams.execution":.object([
        "run_id":.string("flow"),"status":.string("stopped")])])
    var interrupted = ChatRoom(id:room.id)
    interrupted.ingest([try tool("$t1",13,"running"),try tool("$t2",14,"running",from:"@second:s"),cancel])
    let stopped = RoomFeed(interrupted,agents:agents)
    precondition(stopped.stopped.contains("$t1") && !stopped.stopped.contains("$t2"))
    let firstStep = stopped.process["$t1"]!.first!
    precondition(ToolActivity(firstStep,index:0).status == "结果未确认")
    precondition(stopped.process["$t2"]?.first?.text("status") == "running")
    room.ingest([cancel])
    precondition(feed().process["$t1"]?.first?.text("status") == "succeeded")
    precondition(feed().process["$t2"]?.first?.text("status") == "failed")
    print("PASS · stopped tool has no inferred result, confirmed and concurrent calls are unchanged")
    print("PASS · interleaved stream and receipts, stop, edit redaction, group steer, scoped tool updates")
    var direct = ChatRoom(id:"!dm:s")
    let control = try sampleEvent("$ask",3,["com.agentteams.control":.object([
        "agent_id":.string("@agent:s"),"run_id":.string("run"),"action":.string("stop")]),"body":.string("停止")],from:"@me:s")
    direct.ingest([root,control])
    precondition(RoomFeed(direct,agents:agents).bubbles.map(\.id) == ["$r","$ask"])
    direct.ingest([stop])
    let confirmed = RoomFeed(direct,agents:agents)
    precondition(confirmed.bubbles.map(\.id) == ["$r"] && confirmed.stopped.contains("$r"))
    print("PASS · a direct stop request remains visible until the matching Agent confirms it")
    var turns = ChatRoom(id:room.id)
    func partial(_ id:String,_ ts:Int,_ text:String,segment:Bool = true) throws -> MatrixEvent {
        try sampleEvent(id,ts,["body":.string(text),"msgtype":.string("m.notice"),
            "org.agentteams.progress_only":.bool(true),"org.agentteams.streaming":.bool(true),
            "org.agentteams.answer_segment":.bool(segment),"org.agentteams.answer_preview":.bool(true),
            "org.agentteams.run":.object(["run_id":.string("task"),"blocks":.array([
                .object(["type":.string("text"),"text":.string(text)])])])])
    }
    func ending(_ kind:String) throws -> MatrixEvent {
        try sampleEvent("$end",9,["body":.string("结束"),"org.agentteams.progress_only":.bool(true),
            "org.agentteams.run":.object(["run_id":.string("task"),"blocks":.array([
                .object(["type":.string("error"),"payload":.object(["kind":.string(kind)])])])])])
    }
    let answer: Object = ["body":.string("正式回复"),"msgtype":.string("m.text"),"org.agentteams.run_id":.string("task")]
    var streaming = ChatRoom(id:room.id)
    let streamThought: Object = ["org.agentteams.progress_only":.bool(true),
        "org.agentteams.run":.object(["run_id":.string("task"),
            "blocks":.array([.object(["type":.string("thinking"),"content":.string("检查")])])])]
    streaming.ingest(try [sampleEvent("$t1",1,streamThought),partial("$a",2,"正文\n\n"),
        partial("$b",3,"\n    code"),sampleEvent("$t2",4,streamThought)])
    let live = RoomFeed(streaming,agents:agents)
    precondition(live.bubbles.count == 1 && live.bubbles.first?.text == "正文\n\n    code")
    precondition(live.process["$b"]?.count == 2 && live.root(for:"$t2",in:streaming) == "$a")
    let firstPreview = try partial("$p",1,"准备执行",segment:false)
    turns.ingest([firstPreview])
    func conversation() -> RoomFeed { RoomFeed(turns,agents:agents) }
    precondition(conversation().bubbles.first?.streaming == true && conversation().bubbles.first?.text == "准备执行")
    turns.ingest([try partial("$s1",2,"第一段"),other,try partial("$s2",4,"第二段"),
                  try sampleEvent("$foreign",5,answer,from:"@second:s")])
    precondition(conversation().bubbles.map(\.id) == ["$p","$u","$foreign"])
    precondition(conversation().bubbles.first?.text == "第一段\n第二段")
    turns.ingest([try ending("quiet")])
    precondition(conversation().bubbles.allSatisfy { !$0.streaming } && conversation().process.isEmpty)
    turns.ingest([try sampleEvent("$final",10,answer)])
    let finished = conversation()
    precondition(finished.bubbles.map(\.id) == ["$p","$u","$foreign"])
    precondition(finished.bubbles.first?.message.id == "$final" && finished.bubbles.first?.text == "正式回复")
    precondition(finished.root(for:"$final",in:turns) == "$p" && finished.root(for:"$s2",in:turns) == "$p")
    turns.events["$final"] = nil
    turns.ingest([try ending("failed")])
    precondition(!conversation().bubbles.contains { $0.id == "$p" } && conversation().process["$end"]?.count == 1)
    print("PASS · stable answer slot, segments, quiet terminal, failed turn, sender isolation and durable reply")
    try checkRunEndings(progress,published)
    var lateProcessRoom = ChatRoom(id:"!late:s")
    let thought: Object = ["org.agentteams.progress_only":.bool(true),"body":.string("思考"),
        "org.agentteams.run":.object(["run_id":.string("task"),"blocks":.array([
            .object(["type":.string("thinking"),"content":.string("核对回复")])])])]
    lateProcessRoom.ingest(try [firstPreview,sampleEvent("$thought",2,thought),
                                sampleEvent("$foreign-thought",3,thought,from:"@second:s"),
                                sampleEvent("$thought-next",4,thought),ending("quiet"),sampleEvent("$final",10,answer)])
    let lateProcessFeed = RoomFeed(lateProcessRoom,agents:agents)
    precondition(lateProcessFeed.bubbles.map(\.id) == ["$p","$foreign-thought"])
    precondition(lateProcessFeed.bubbles.first?.message.id == "$final" && lateProcessFeed.process["$final"]?.count == 2)
    precondition(lateProcessFeed.root(for:"$thought-next",in:lateProcessRoom) == "$p")
    precondition(lateProcessFeed.process["$foreign-thought"]?.count == 1)
    print("PASS · late thinking folds above the durable answer without moving the preview or another Agent's process")
    try checkConcurrentReplies()
}

private func checkRunEndings(_ progress:Object,_ published:Object) throws {
    let agents:Set<String> = ["@agent:s"]
    func terminal(_ type:String,_ kind:String,wrapped:Bool = false,progressOnly:Bool = true) throws -> MatrixEvent {
        let payload:Object = ["kind":.string(kind),"title":.string("结束原因")]
        var block:Object = wrapped ? ["payload":.object(payload)] : payload
        block["type"] = .string(type)
        return try sampleEvent("$end",3000,["body":.string("结束"),"msgtype":.string("m.notice"),
            "org.agentteams.progress_only":.bool(progressOnly),"org.agentteams.run":.object([
                "version":.string("1"),"run_id":.string("A"),"blocks":.array([.object(block)])])])
    }
    let start = try sampleEvent("$start",1000,progress)
    let reply = try sampleEvent("$reply",2000,published)
    for (type,kind) in [("end","completed"),("end","quiet"),("error","quiet")] {
        var room = ChatRoom(id:"!team:s")
        room.ingest([start,reply,try terminal(type,kind,wrapped:type == "end",progressOnly:false)])
        let feed = RoomFeed(room,agents:agents)
        precondition(feed.bubbles.map(\.id) == ["$start"] && feed.bubbles.first?.text == "完成")
        precondition(feed.phases["$reply"] == .completed && feed.process["$reply"]?.count == 1)
        precondition(feed.root(for:"$end",in:room) == "$start")
        var silent = ChatRoom(id:room.id)
        silent.ingest([try terminal(type,kind)])
        precondition(RoomFeed(silent,agents:agents).bubbles.isEmpty)
    }
    var preview = ChatRoom(id:"!preview:s")
    let partial = try sampleEvent("$preview",1500,["org.agentteams.streaming":.bool(true),
        "org.agentteams.answer_preview":.bool(true),"org.agentteams.run_id":.string("A"),"body":.string("初稿")])
    let other = try sampleEvent("$other",2500,progress,from:"@other:s")
    preview.ingest([start,partial,reply,other,try terminal("end","completed")])
    let merged = RoomFeed(preview,agents:["@agent:s","@other:s"])
    precondition(merged.bubbles.map(\.id) == ["$preview","$other"] && merged.phases["$other"] == nil)
    precondition(merged.root(for:"$end",in:preview) == "$preview" && merged.bubbles.first?.text == "完成")
    for type in ["end","error"] {
        var failed = ChatRoom(id:"!failed:s")
        failed.ingest([start,try terminal(type,"failed",wrapped:true)])
        let feed = RoomFeed(failed,agents:agents)
        precondition(feed.phases["$start"] == .failed && feed.bubbles.count == 1)
        let failure = ToolActivity(feed.process["$start"]!.last!,index:1)
        precondition(failure.failed && failure.summary == "结束原因")
        var cancelled = ChatRoom(id:"!cancelled:s")
        cancelled.ingest([start,try terminal(type,"cancelled")])
        let stopped = RoomFeed(cancelled,agents:agents)
        precondition(stopped.phases["$start"] == .stopped && stopped.bubbles.count == 1 && stopped.process["$start"]?.count == 1)
    }
    var error = ChatRoom(id:"!error:s")
    error.ingest([try terminal("error","model_error")])
    let feed = RoomFeed(error,agents:agents)
    precondition(feed.bubbles.count == 1 && ToolActivity(feed.process["$end"]!.first!,index:0).failed)
    print("PASS · run end markers merge with replies, preserve real errors and stop without false failures")
}

private func checkConcurrentReplies() throws {
    var room = ChatRoom(id:"!r:s")
    func reply(_ id:String,_ time:Int,_ text:String,supplement:String? = nil,live:Bool = false) throws -> MatrixEvent {
        var run:Object = ["run_id":.string("work")]
        if let supplement { run["supplement_event_id"] = .string(supplement) }
        return try sampleEvent(id,time,["org.agentteams.run":.object(run),"body":.string(text),
            "msgtype":.string(live ? "m.notice" : "m.text"),"org.agentteams.answer_preview":.bool(live),
            "org.agentteams.streaming":.bool(live)])
    }
    func feed() -> RoomFeed { RoomFeed(room,agents:["@agent:s"]) }
    room.ingest([try reply("$p",1,"主答复",live:true),
                 try reply("$q",2,"第一次补充",supplement:"$m1",live:true),
                 try reply("$r",3,"第二次补充",supplement:"$m2",live:true),
                 try reply("$answer",4,"第一次补充的终稿",supplement:"$m1")])
    precondition(feed().bubbles.map(\.text) == ["主答复","第一次补充的终稿","第二次补充"])
    precondition(feed().bubbles.map(\.streaming) == [true,false,true])
    precondition(feed().root(for:"$answer",in:room) == "$q")
    let stop = try sampleEvent("$stop",5,["com.agentteams.execution":.object([
        "run_id":.string("controller"),"message_run_id":.string("work"),"status":.string("stopped")])])
    let late = try reply("$late",6,"迟到的增量",live:true)
    room.ingest([late,stop,late])
    let stopped = feed()
    precondition(stopped.bubbles.map(\.text) == ["主答复","第一次补充的终稿","第二次补充"])
    precondition(stopped.bubbles.allSatisfy { !$0.streaming })
    precondition(stopped.receipt == "$stop")
    print("PASS · main and two supplements keep separate slots, stop freezes late answer segments")

    let root = try sampleEvent("$original",10,["body":.string("原文"),
        "m.relates_to":.object(["rel_type":.string("m.thread"),"event_id":.string("$topic"),
                                 "m.in_reply_to":.object(["event_id":.string("$quoted")])])])
    let edit = try sampleEvent("$rev",11,["m.relates_to":.object(["rel_type":.string("m.replace"),"event_id":.string("$original")]),
        "m.new_content":.object(["body":.string("新文"),
            "m.relates_to":.object(["rel_type":.string("m.thread"),"event_id":.string("$other")])])])
    let fallback = try sampleEvent("$thread",12,["body":.string("话题内"),
        "m.relates_to":.object(["rel_type":.string("m.thread"),"event_id":.string("$topic"),
                       "is_falling_back":.bool(true),"m.in_reply_to":.object(["event_id":.string("$topic")])])])
    room.ingest([edit,root,fallback])
    let updated = feed().messages.first { $0.id == "$original" }!
    precondition(updated.body == "新文" && updated.content.thread == "$topic" && updated.reply == "$quoted")
    precondition(feed().messages.last?.reply == nil)
    print("PASS · edits preserve the original thread and quote, fallback replies do not duplicate the topic")
}
