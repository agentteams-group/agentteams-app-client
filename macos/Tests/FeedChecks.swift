import ATCore
import Foundation

func sampleEvent(_ id: String,_ time: Int,_ data: Object,from: String = "@agent:s",type: String = "m.room.message") throws -> MatrixEvent {
    let object: Object = ["event_id":.string(id),"origin_server_ts":.number(Double(time)),"sender":.string(from),
                          "type":.string(type),"content":.object(data)]
    return try JSONDecoder().decode(MatrixEvent.self,from:JSONEncoder().encode(object))
}

func checkFeed() throws {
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
    print("PASS · interleaved stream and receipts, stop, edit redaction, group steer, scoped tool updates")
}
