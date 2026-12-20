import Foundation
import ATCore

func checkReads() throws {
    let packet = try JSONDecoder().decode(MacSync.self,from:Data(#"""
    {"next_batch":"s","rooms":{"join":{"!room:s":{
      "account_data":{"events":[{"type":"m.fully_read","content":{"event_id":"$r"}}]},
      "ephemeral":{"events":[{"type":"m.receipt","content":{
        "$r":{"m.read":{"@hi:s":{"ts":20,"thread_id":"main"}}},
        "$outdated":{"m.read":{"@hi:s":{"ts":15,"thread_id":"main"}}},
        "$other":{"m.read":{"@hi:s":{"ts":32,"thread_id":"$other"}}}
      }}]}
    }}}}
    """#.utf8))
    let rid = "!room:s"
    precondition(packet.markers[rid] == "$r")
    var positions = packet.receipts[rid]!
    let main = ReaderKey(user:"@hi:s",thread:"main")
    precondition(positions[main]?.event == "$r" && positions.count == 2)
    var room = ChatRoom(id:rid)
    let audience: Object = ["version":.number(1),"members":.array([
        .object(["user_id":.string("@hi:s"),"kind":.string("human"),"display_name":.string("林晓")]),
        .object(["user_id":.string("@hi:s"),"kind":.string("human")]),
        .object(["user_id":.string("@agent:s"),"kind":.string("agent")]),
        .object(["user_id":.string("@unknown:s"),"kind":.string("member")]),
        .object(["user_id":.string("@me:s"),"kind":.string("human")])])]
    let me = "@me:s"
    let original: Object = ["body":.string("请确认"),"com.agentteams.read_audience":.object(audience)]
    room.ingest([try sampleEvent("$r",1,original,from:me)])
    func readers(_ event: String = "$r") -> [MessageReader] {
        let feed = RoomFeed(room,agents:["@agent:s"])
        let message = feed.messages.first { $0.id == event }!
        return feed.readers(message,in:room,positions:positions,agents:["@agent:s"],humans:[])
    }
    precondition(readers().count == 1 && readers().first?.read == true)
    func ack(_ event: String, _ target: String, _ status: String) throws -> MatrixEvent {
        try sampleEvent(event,4,["version":.number(1),"status":.string(status),
            "m.relates_to":.object(["rel_type":.string("com.agentteams.session_receipt"),"event_id":.string(target)])],
            type:"com.agentteams.session_receipt")
    }
    room.ingestMac([try ack("$a","$r","received")])
    precondition(readers().count == 2 && readers().last?.read == false)
    room.ingestMac([try ack("$b","$r","read")])
    precondition(readers().allSatisfy(\.read))
    room.ingestMac([try sampleEvent("$edit",5,["m.relates_to":.object(["event_id":.string("$r"),"rel_type":.string("m.replace")]),
        "m.new_content":.object(["body":.string("@林晓 请复核")])],from:me),
        try ack("$c","$edit","read")])
    precondition(readers().count == 1 && readers().first?.read == false)
    positions[main] = ReadPosition(event:"$edit",ts:45)
    precondition(readers().first?.read == true)
    var thread = original
    thread["m.relates_to"] = .object(["rel_type":.string("m.thread"),"event_id":.string("$parent")])
    room.ingest([try sampleEvent("$reply",2,thread,from:me)])
    precondition(readers("$reply").first?.read == false)
    positions[ReaderKey(user:"@hi:s",thread:"$parent")] = ReadPosition(event:"$reply",ts:55)
    precondition(readers("$reply").first?.read == true)
    room.ingest([try sampleEvent("$later",6,thread,from:me)])
    let global = ReaderKey(user:"@hi:s",thread:nil)
    precondition(readers("$later").first?.read == false)
    positions[global] = ReadPosition(event:"$later",ts:60)
    precondition(readers("$later").first?.read == true)
    positions[global] = ReadPosition(event:"$r",ts:65)
    precondition(readers("$reply").first?.read == true && readers("$later").first?.read == false)
    print("PASS · an older thread receipt cannot hide an applicable room receipt or vice versa")
    var steer = original
    steer["targets"] = .array([.object(["agent_id":.string("@agent:s"),"run_id":.string("run")])])
    steer["version"] = .number(1)
    steer["action"] = .string("steer")
    steer["m.mentions"] = .object(["user_ids":.array([.string("@agent:s")])])
    func accepted(_ id: String,_ run: String) throws -> MatrixEvent {
        try sampleEvent(id,7,["version":.number(1),"request_event_id":.string("$steer"),
            "status":.string("accepted"),"run_id":.string(run)],type:"com.agentteams.group_control_ack")
    }
    room.ingestMac([try sampleEvent("$steer",6,steer,from:me,type:"com.agentteams.group_control"),
                 try accepted("$wrong","other")])
    precondition(readers("$steer").isEmpty)
    room.ingestMac([try accepted("$ok","run")])
    precondition(readers("$steer").first?.read == true)
    room.ingest([try sampleEvent("$redact",8,["redacts":.string("$ok")],type:"m.room.redaction")])
    precondition(readers("$steer").isEmpty)
    let rejected:Object = ["version":.number(1),"request_event_id":.string("$steer"),
        "run_id":.string("run"),"status":.string("rejected"),"reason":.string("run_ended")]
    room.ingestMac([try sampleEvent("$refused",9,rejected,type:"com.agentteams.group_control_ack")])
    let status = RoomFeed(room,agents:["@agent:s"])
    precondition(readers("$steer").isEmpty)
    precondition(status.supplementStatus("$steer",in:room,agents:["@agent:s"]) == .ended)
    precondition(status.supplementStatus("$steer",in:room,agents:[]) == nil)
    precondition(status.supplementStatus("$reply",in:room,agents:["@agent:s"]) == nil)
    print("PASS · original audience, mention, edits, read positions, thread isolation and scoped run receipts")
    var chat = ChatRoom(id:rid)
    let reminder: Object = ["recipient":.string(me),"title":.string("工作简报")]
    let message: Object = ["body":.string("有任务待验收"),"org.agentteams.assistant_reminder":.object(reminder)]
    let other: Object = ["recipient":.string("@me:elsewhere"),"title":.string("无关提醒")]
    chat.ingest([try sampleEvent("$mine",1,message,from:me),try sampleEvent("$one",2,message),
                 try sampleEvent("$else",3,["body":.string("别人的"),"org.agentteams.assistant_reminder":.object(other)]),
                 try sampleEvent("$two",4,["m.mentions":.object(["user_ids":.array([.string(me)])]),"body":.string("需要确认")]),
                 try sampleEvent("$edit",5,["m.new_content":.object(message),
                    "m.relates_to":.object(["rel_type":.string("m.replace"),"event_id":.string("$one")])])])
    let view = RoomFeed(chat,agents:["@agent:s"])
    let notices = view.notices(for:me)
    precondition(notices.map(\.id) == ["$two","$one"] && notices.first?.isMention == true)
    precondition(view.root(for:"$edit",in:chat) == "$one")
    precondition(view.root(for:"$missing",in:chat) == nil)
    precondition(view.unreadNotices(for:me,after:"$two",in:chat).map(\.id) == ["$one"])
    precondition(view.unreadNotices(for:me,after:"$edit",in:chat).isEmpty)
    let mention: Object = ["body":.string("新消息"),"m.mentions":.object(["user_ids":.array([.string(me)])])]
    chat.ingest([try sampleEvent("$next",6,mention),try sampleEvent("$later",7,mention)])
    chat.highlights = 3
    chat.fullyRead = "$next"
    let updated = RoomFeed(chat,agents:["@agent:s"])
    precondition(updated.unreadNotices(for:me,after:"$two",in:chat).map(\.id) == ["$later"])
    precondition(updated.root(for:"$later",in:chat) == "$later")
    chat.receipts[me] = "$later"
    precondition(updated.unreadNotices(for:me,after:"$next",in:chat).isEmpty)
    print("PASS · later mention survives older read, remote receipt clears stale highlights")
    print("PASS · exact reminder recipient, mention, original anchor and edited reminder boundary")
}
