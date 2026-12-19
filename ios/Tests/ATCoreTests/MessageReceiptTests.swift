import Testing
@testable import ATCore

struct MessageReceiptTests {
    @Test func privateAddressIsPresentationOnlyAndRequiresExactRecipient() {
        let message = ChatMessage(id:"$message",sender:"@me:x",timestamp:1,
            body:"@bot 请继续，@helper",content:["m.mentions":.object(["user_ids":.array([.string("@bot:x"),.string("@helper:y")])])])
        let peer = message.redundantAssistantRecipient(user:"@me:x",peer:"@bot:x")
        #expect(message.hidingAssistantAddress(in:message.body,recipient:peer) == "请继续，@helper")
        #expect(message.hidingAssistantAddress(in:message.body,recipient:nil) == message.body)
        #expect(message.hidingAssistantAddress(in:message.body,recipient:"@bot:y") == message.body)
        #expect(message.hidingAssistantAddress(in:"请问 @bot",recipient:peer) == "请问 @bot")
        #expect(message.body == "@bot 请继续，@helper")
    }

    @Test func genericGroupRoomsKeepAllOriginalReadersAndWaitOnlyAfterAnAgentReads() throws {
        let other = "@external:x"
        var room = ChatRoom(id:"!group:x")
        room.members = ["@me:x":"我","@bot:x":"助手"]
        var matrix = MatrixState()
        matrix.rooms[room.id] = room
        #expect(matrix.usesGroupReadStatus(room:room.id,assistant:false))
        #expect(!matrix.usesGroupReadStatus(room:room.id,assistant:true))
        matrix.directRooms["@bot:x"] = [room.id]
        #expect(!matrix.usesGroupReadStatus(room:room.id,assistant:false))
        matrix.rooms[room.id]?.members[other] = "旁听者"
        #expect(matrix.usesGroupReadStatus(room:room.id,assistant:false))
        let outgoing = event("$p","m.room.message",["body":.string("检查进展"),"msgtype":.string("m.text"),
            "com.agentteams.read_audience":audience("@bot:x","@me:x","@human:x")],at:5)
        let receiptType = "com.agentteams.session_receipt"
        func receipt(_ from: String) -> MatrixEvent {
            event("$read" + from,receiptType,["status":.string("read"),"version":.number(1),
                "m.relates_to":.object(["rel_type":.string(receiptType),"event_id":.string("$p")])],from:from,at:6)
        }
        room.ingest([outgoing,receipt("@human:x"),receipt(other)])
        let message = try #require(room.messages.first)
        let agents: Set<String> = ["@bot:x"]
        let readers = room.readers(of:message,agents:agents,includeUnconfirmed:true)
        #expect(readers.map(\.id) == ["@bot:x","@human:x"])
        #expect(readers.map(\.read) == [false,true])
        #expect(room.awaitingAssistantReply(in:room.messages,user:"@me:x",agents:agents) == nil)
        room.ingest([receipt("@bot:x")])
        #expect(room.awaitingAssistantReply(in:room.messages,user:"@me:x",agents:agents)?.id == "$p")
        room.ingest([event("$preview","m.room.message",["msgtype":.string("m.notice"),"body":.string("首段"),
            "org.agentteams.run":.object(["version":.string("1"),"blocks":.array([.object(["type":.string("text")])])])],
            from:"@bot:x",at:8)])
        #expect(room.awaitingAssistantReply(in:room.messages,user:"@me:x",agents:agents) == nil)
    }

    @Test func foldedReceiptEndsWaitingOnlyForItsOwnTurnAndAgent() throws {
        var room = ChatRoom(id:"!r:x")
        let agents: Set<String> = ["@bot:x"]
        room.members = ["@me:x":"我","@bot:x":"助手"]
        let type = "com.agentteams.session_receipt"
        room.ingest([event("$turn","m.room.message",["body":.string("进度"),"msgtype":.string("m.text"),
            "com.agentteams.read_audience":audience("@bot:x","@me:x")]),
            event("$read",type,["status":.string("read"),"version":.number(1),
                "m.relates_to":.object(["rel_type":.string(type),"event_id":.string("$turn")])],from:"@bot:x",at:2)])
        let displayed = room.messages
        func notice(_ run: String, _ sender: String) -> MatrixEvent {
            event(run + sender,"m.room.message",["com.agentteams.execution":.object([
                "status":.string("stopped"),"run_id":.string(run)])],from:sender,at:3)
        }
        room.ingest([notice("$previous","@bot:x"),notice("$turn","@other:x")])
        #expect(room.awaitingAssistantReply(in:displayed,user:"@me:x",agents:agents)?.id == "$turn")
        var active = room
        active.ingest([event("$running","m.room.message",["com.agentteams.execution":.object([
            "status":.string("running"),"run_id":.string("$turn")])],from:"@bot:x",at:4)])
        #expect(active.awaitingAssistantReply(in:displayed,user:"@me:x",agents:agents) == nil)
        var progress = room
        progress.ingest([event("$progress","m.room.message",["msgtype":.string("m.notice"),
            "org.agentteams.run_id":.string("qwenpaw:turn")],from:"@bot:x",at:4)])
        #expect(progress.awaitingAssistantReply(in:progress.messages.filter { $0.execution == nil },user:"@me:x",agents:agents) == nil)
        room.ingest([notice("$turn","@bot:x")])
        #expect(room.awaitingAssistantReply(in:displayed,user:"@me:x",agents:agents) == nil)
    }

    private func event(_ id: String, _ type: String, _ content: [String:JSONValue],
                       from sender: String = "@me:x", at time: Double = 1) -> MatrixEvent {
        MatrixEvent(event_id:id,sender:sender,type:type,origin_server_ts:time,state_key:nil,redacts:nil,content:content)
    }

    private func audience(_ users: String...) -> JSONValue {
        .object(["version":.number(1),"members":.array(users.map {
            .object(["user_id":.string($0),"display_name":.string("同名"),"kind":.string($0 == "@bot:x" ? "agent" : "human")])
        })])
    }

    private func ack(_ sender: String = "@bot:x", run: String = "r", status: String = "accepted", version: Double = 1) -> MatrixEvent {
        event("$ack","com.agentteams.group_control_ack",["version":.number(version),"request_event_id":.string("$q"),
              "status":.string(status),"run_id":.string(run)],from:sender)
    }

    private var control: MatrixEvent {
        event("$q","com.agentteams.group_control",["version":.number(1),"action":.string("steer"),"body":.string("继续"),
              "com.agentteams.read_audience":audience("@bot:x","@me:x","@bot:x"),
              "targets":.array([.object(["agent_id":.string("@bot:x"),"run_id":.string("r")]),
                                .object(["agent_id":.string("@other:x"),"run_id":.string("s")])])])
    }

    @Test func groupSupplementResultsKeepEachTargetAndItsOwnReceipt() throws {
        var room = ChatRoom(id:"!a:x")
        let rejection = event("$reject","com.agentteams.group_control_ack",[
            "version":.number(1),"request_event_id":.string("$q"),"status":.string("rejected"),
            "run_id":.string("s"),"reason":.string("run_ended")],from:"@other:x")
        room.ingest([rejection,control,rejection])
        let message = try #require(room.messages.first)
        let pending = room.supplementReceipts(for:message)
        #expect(pending.map(\.id) == ["@bot:x","@other:x"])
        #expect(pending.map(\.status) == [.unconfirmed,.rejected("run_ended")])
        #expect(room.readers(of:message).isEmpty)
        room.ingest([ack(),ack()])
        let results = room.supplementReceipts(for:message)
        #expect(results.map(\.status) == [.accepted,.rejected("run_ended")])
        #expect(results.map(\.receiptID) == ["$ack","$reject"])
        #expect(room.readers(of:message).map(\.id) == ["@bot:x"])
        room.ingest([event("$undo","m.room.redaction",["redacts":.string("$reject")]),rejection])
        #expect(room.supplementReceipts(for:message).map(\.status) == [.accepted,.unconfirmed])
        room.ingest([event("$remove","m.room.redaction",["redacts":.string("$q")])])
        #expect(room.supplementReceipts(for:message).isEmpty)
    }

    @Test func ordinaryReadsAndUnrelatedReceiptsDoNotConfirmSupplements() throws {
        let type = "com.agentteams.session_receipt"
        let read = event("$read",type,["version":.number(1),"status":.string("read"),
                         "m.relates_to":.object(["rel_type":.string(type),"event_id":.string("$q")])],from:"@bot:x")
        var foreign = ack()
        foreign.room_id = "!b:x"
        for invalid in [foreign,ack("@bot:y"),ack(run:"s"),ack(status:"stopped"),ack(version:2),
                        ack("@bot:y",status:"rejected"),ack(run:"s",status:"rejected")] {
            var room = ChatRoom(id:"!a:x")
            room.ingest([control,read,invalid])
            let message = try #require(room.messages.first)
            #expect(room.readers(of:message).first?.read == true)
            #expect(room.supplementReceipts(for:message).map(\.status) == [.unconfirmed,.unconfirmed])
        }
        var room = ChatRoom(id:"!a:x")
        room.ingest([event("$q","m.room.message",control.content),ack()])
        let ordinary = try #require(room.messages.first)
        #expect(room.supplementReceipts(for:ordinary).isEmpty)
        var duplicate = control.content
        let target = JSONValue.object(["agent_id":.string("@bot:x"),"run_id":.string("r")])
        duplicate["targets"] = .array([target,target])
        room.ingest([event("$q",control.type,duplicate)])
        let malformed = try #require(room.messages.first)
        #expect(room.supplementReceipts(for:malformed).isEmpty)
        #expect(room.readers(of:malformed).isEmpty)
        var empty = control.content
        empty["body"] = .string("   ")
        room.ingest([event("$q",control.type,empty)])
        let blank = try #require(room.messages.first)
        #expect(room.supplementReceipts(for:blank).isEmpty)
        #expect(room.readers(of:blank).isEmpty)
    }

    @Test func acceptanceBeforeRequestAndRedaction() throws {
        var room = ChatRoom(id:"!a:x")
        room.ingest([ack(),ack()])
        room.ingest([control])
        let message = try #require(room.messages.first)
        #expect(room.messages.count == 1)
        #expect(room.readers(of:message).map(\.id) == ["@bot:x"])
        #expect(room.readers(of:message).first?.read == true)
        #expect(room.readers(of:message).first?.acceptedSupplement == false)
        room.ingest([event("$del","m.room.redaction",["redacts":.string("$ack")]),ack()])
        #expect(room.readers(of:message).isEmpty)
    }

    @Test func acceptedSingleTargetTakesPrecedenceOverSessionRead() throws {
        var content = control.content
        content["targets"] = .array([.object(["agent_id":.string("@bot:x"),"run_id":.string("r")])])
        let request = event("$q",control.type,content)
        let type = "com.agentteams.session_receipt"
        let read = event("$read",type,["version":.number(1),"status":.string("read"),
                         "m.relates_to":.object(["rel_type":.string(type),"event_id":.string("$q")])],from:"@bot:x")
        for order in [[read,ack()],[ack(),read]] {
            var room = ChatRoom(id:"!a:x")
            room.ingest([request] + order)
            let message = try #require(room.messages.first)
            #expect(room.readers(of:message).first?.acceptedSupplement == true)
            #expect(room.readers(of:message).first?.receiptID == "$ack")
        }
    }

    @Test func rejectsUnrelatedAcknowledgements() throws {
        var wrong = ack()
        wrong.room_id = "!b:x"
        var removed = ack()
        removed.unsigned = .init(transaction_id:nil,redacted_because:.object([:]))
        for invalid in [wrong,removed,ack("@bot:y"),ack(run:"s"),ack(status:"rejected"),ack(version:2),ack(run:"")] {
            var room = ChatRoom(id:"!a:x")
            room.ingest([control,invalid])
            let message = try #require(room.messages.first)
            #expect(room.readers(of:message).isEmpty)
        }
    }

    @Test func receivedIsUnreadAndLatestRevisionNeedsNewReceipt() throws {
        let type = "com.agentteams.session_receipt"
        func receipt(_ status: String, _ target: String) -> MatrixEvent {
            event("$" + status + target,type,["version":.number(1),"status":.string(status),
                "m.relates_to":.object(["rel_type":.string(type),"event_id":.string(target)])],from:"@bot:x")
        }
        var room = ChatRoom(id:"!a:x")
        room.ingest([event("$q","m.room.message",["body":.string("text")]),receipt("received","$q")])
        let original = try #require(room.messages.first)
        #expect(room.readers(of:original).first?.read == false)
        room.ingest([receipt("read","$q"),receipt("received","$q")])
        #expect(room.readers(of:original).first?.read == true)
        room.ingest([event("$edit","m.room.message",ChatMessage.editContent(event:"$q",text:"changed"),at:2)])
        let edited = try #require(room.messages.first)
        #expect(room.readers(of:edited).isEmpty)
        room.ingest([receipt("read","$edit")])
        #expect(room.readers(of:edited).first?.read == true)
    }

    @Test func humanPositionsRespectThreadsEditsAndAudience() throws {
        func position(_ id: String, thread: String) -> MatrixEvent {
            MatrixEvent(event_id:nil,sender:nil,type:"m.receipt",origin_server_ts:nil,state_key:nil,redacts:nil,
                        content:[id:.object(["m.read":.object(["@a:x":.object(["thread_id":.string(thread)])])])])
        }
        var room = ChatRoom(id:"!a:x")
        room.ingest([event("$q","m.room.message",["body":.string("hello"),
            "com.agentteams.read_audience":audience("@a:x","@b:x","@me:x","@bot:x"),
            "m.mentions":.object(["user_ids":.array([.string("@a:x"),.string("@bot:x")])])]),
            event("$later","m.room.message",["body":.string("later")],at:3),position("$q",thread:"$thread")])
        let message = try #require(room.messages.first)
        #expect(room.readers(of:message).map(\.read) == [false])
        room.ingest([position("$later",thread:"main")])
        #expect(room.readers(of:message).map(\.read) == [true])
        room.ingest([event("$edit","m.room.message",ChatMessage.editContent(event:"$q",text:"new"),at:2)])
        let edited = try #require(room.messages.first)
        #expect(room.readers(of:edited).map(\.read) == [false])
        room.ingest([position("$edit",thread:"main")])
        #expect(room.readers(of:edited).map(\.read) == [true])
    }

    @Test func historicalHumanReadNeedsExactIdentityAndActualMarker() throws {
        var room = ChatRoom(id:"!a:x")
        room.ingest([event("$q","m.room.message",["body":.string("hello")])])
        let message = try #require(room.messages.first)
        #expect(room.readers(of:message,humans:["@a:x"]).isEmpty)
        let marker = ["$q":JSONValue.object(["m.read":.object(["@a:x":.object([:])])])]
        room.ingest([event("$spoof","m.receipt",marker)])
        #expect(room.readers(of:message,humans:["@a:x"]).isEmpty)
        room.ingest([MatrixEvent(event_id:nil,sender:nil,type:"m.receipt",origin_server_ts:nil,state_key:nil,redacts:nil,content:marker)])
        #expect(room.readers(of:message,humans:["@a:y"]).isEmpty)
        #expect(room.readers(of:message,agents:["@a:x"],humans:["@a:x"]).isEmpty)
        #expect(room.readers(of:message,humans:["@a:x"]).map(\.read) == [true])
    }

    @Test func inferOnlyUnambiguousLeadingMentions() throws {
        for (body,count) in [("@a text",1),("@b:x text",1),("@同名 text",2),("@a @room text",2),("@a @unknown text",2)] {
            var room = ChatRoom(id:"!a:x")
            room.ingest([event("$q","m.room.message",["body":.string(body),
                "com.agentteams.read_audience":audience("@a:x","@b:x")])])
            let message = try #require(room.messages.first)
            #expect(room.readers(of:message).count == count)
        }
    }
}
