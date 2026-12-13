import Foundation
import Testing
@testable import ATCore

struct HITLTests {
    func message(_ json: String, sender: String = "@worker:s", id: String = "$request") throws -> ChatMessage {
        ChatMessage(id: id, sender: sender, timestamp: 1, body: "Human input", content: try JSONDecoder().decode([String: JSONValue].self, from: Data(json.utf8)))
    }
    @Test func newHarnessUsesStructuredApprovalWithoutClientCommands() throws {
        let input = try message(#"{"org.agentteams.approval":{"version":1,"runtime":"future","reply_format":"com.agentteams.answer","request_id":"one","context_id":"ctx:1","status":"pending","tool_name":"shell"}}"#)
        let approval = try #require(Approval(message: input, roomID: "!room:s"))
        #expect(!approval.command(approve: true).hasPrefix("/"))
        let answer = approval.answerContent(approve: true, actor: "@human:s")["com.agentteams.answer"]?.object
        #expect(answer?["kind"]?.string == "tool_approval")
        #expect(answer?["context_id"]?.string == "ctx:1")
        #expect(answer?["agent_id"]?.string == "@worker:s")
    }
    @Test func questionAnswersKeepIDsOptionsAndReceiptOwnership() throws {
        let input = try message(#"{"org.agentteams.run":{"version":"1","blocks":[{"type":"confirmation","confirmation_id":"question-1","questions":[{"id":"multi","question":"Choose","multi_select":true,"options":[{"id":"a","label":"A"},{"id":"b","label":"B"}]},{"id":"free","question":"Explain"}]}]}}"#)
        let request = try #require(QuestionRequest.parse(input, roomID: "!room:s").first)
        let result = try #require(request.response(selected: ["multi": ["b", "a"]], custom: ["free": "detail"], actor: "@human:s"))
        #expect(result.0.contains("A；B"))
        #expect(result.1["com.agentteams.answer"]?.object?["confirmation_id"]?.string == "question-1")
        #expect(request.response(selected: ["multi": ["forged"]], custom: ["free": "detail"], actor: "@human:s") == nil)
        let receipt = #"{"org.agentteams.run":{"version":"1","blocks":[{"type":"confirmation","confirmation_id":"question-1","status":"answered"}]}}"#
        #expect(!request.resolved(in: [try message(receipt, sender: "@other:s")]))
        #expect(request.resolved(in: [try message(receipt)]))
    }

    @Test func approvalWaitsForReceiptFromExactRuntimeContextAndSender() throws {
        let raw = #"{"org.agentteams.approval":{"version":1,"runtime":"codex","request_id":"one","context_id":"ctx:1","reply_format":"com.agentteams.answer","status":"pending","tool_name":"shell","severity":"HIGH","risk_details":"写文件"}}"#
        let pending = try #require(Approval(message: message(raw), roomID:"!room:s"))
        #expect(pending.riskDetails == "写文件")
        let final = raw.replacingOccurrences(of:"pending",with:"rejected")
        let unrelated = try [message(final,sender:"@other:s"), message(final.replacingOccurrences(of:"ctx:1",with:"ctx:2")),
                             message(final.replacingOccurrences(of:"codex",with:"hermes"))]
        #expect(pending.status(in:unrelated,user:"@human:s") == .pending)
        let otherDevice = ChatMessage(id:"$reply",sender:"@human:s",timestamp:2,body:"拒绝",
                                      content:pending.answerContent(approve:false,actor:"@human:s"))
        #expect(pending.status(in:[otherDevice],user:"@human:s") == .submitted)
        let rejected = try message(final, id:"$receipt")
        #expect(pending.status(in:[rejected,otherDevice],user:"@human:s", submitted:true) == .rejected)
    }

    @Test func dashboardReferencesSubmitOnlyTheTargetedCardWithoutQuotingIt() throws {
        let raw = #"{"org.agentteams.approval":{"version":1,"runtime":"codex","request_id":"one","context_id":"ctx:1","reply_format":"com.agentteams.answer","status":"pending","tool_name":"shell"}}"#
        let card = try #require(Approval(message:message(raw),roomID:"!room:s"))
        let user = "@human:s"
        let reference: JSONValue = .object(["rel_type":.string("m.reference"),"event_id":.string("$request")])
        func decision(_ relation: JSONValue, sender: String = "@human:s") -> ChatMessage {
            var answer = card.answerContent(approve:true,actor:user)
            answer["m.relates_to"] = relation
            return ChatMessage(id:"$decision",sender:sender,timestamp:2,body:"批准",content:answer)
        }
        let sent = decision(reference)
        #expect(sent.replyID == nil)
        #expect(card.status(in:[sent],user:user) == .submitted)
        #expect(card.status(in:[decision(reference,sender:"@other:s")],user:user) == .pending)
        for relation: JSONValue in [
            .object(["rel_type":.string("m.thread"),"event_id":.string("$request")]),
            .object(["rel_type":.string("m.reference"),"event_id":.string("$other")]),
            .object(["rel_type":.string("m.reference"),"event_id":.string("$request"),
                     "m.in_reply_to":.object(["event_id":.string("$other")])])
        ] {
            #expect(card.status(in:[decision(relation)],user:user) == .pending)
        }
        let received = try message(raw.replacingOccurrences(of:"pending",with:"approved"),id:"$receipt")
        #expect(card.status(in:[sent,received],user:user) == .approved)
    }

    @Test func referencedQuestionAnswerWaitsForAgentReceipt() throws {
        let request = try message(#"{"org.agentteams.run":{"version":"1","blocks":[{"type":"confirmation","confirmation_id":"q","question":"继续？"}]}}"#)
        let question = try #require(QuestionRequest.parse(request,roomID:"!room:s").first)
        let answer = try message(#"{"m.relates_to":{"rel_type":"m.reference","event_id":"$request"},"com.agentteams.answer":{"agent_id":"@worker:s","kind":"ask_user","confirmation_id":"q","answer":"继续"}}"#,sender:"@human:s",id:"$answer")
        #expect(question.status(in:[answer],user:"@human:s") == .submitted)
        #expect(!question.resolved(in:[answer]))
    }

    @Test func questionChecksRecipientAndSeparatesAnswerFromReceipt() throws {
        let raw = #"{"org.agentteams.run":{"version":"1","blocks":[{"type":"confirmation","confirmation_id":"q","requested_of":"@human:s","question":"继续？","status":"pending"}]}}"#
        let pending = try #require(QuestionRequest.parse(message(raw),roomID:"!room:s").first)
        #expect(!pending.canAnswer(user:"@human:x",admin:false))
        #expect(pending.canAnswer(user:"@human:s",admin:false))
        #expect(pending.canAnswer(user:"@admin:s",admin:true))
        let response = try #require(pending.response(selected:[:],custom:["0":"继续"],actor:"@human:s"))
        let sent = ChatMessage(id:"$reply",sender:"@human:s",timestamp:2,body:response.0,content:response.1)
        #expect(pending.status(in:[sent],user:"@human:s") == .submitted)
        let receipt = try message(raw.replacingOccurrences(of:"pending",with:"cancelled"),id:"$receipt")
        #expect(pending.status(in:[sent,receipt],user:"@human:s") == .cancelled)
        let invalid = try message(raw.replacingOccurrences(of:"pending",with:"answered").replacingOccurrences(of:#""confirmation""#,with:#""text""#))
        #expect(!pending.resolved(in:[invalid]))
    }

    @Test func inlineQuestionUsesSourcePositionAndDashboardHints() throws {
        let raw = #"{"org.agentteams.run":{"version":"1","blocks":[{"type":"text","text":"before"},{"type":"confirmation","confirmation_id":"q","question":"继续？","options":[{"id":"yes","label":"是","recommended":true,"description":"说明"}]},{"type":"text","text":"after"},{"type":"confirmation","confirmation_id":"q2","tool_name":"select_team_admin","question":"谁？","expires_at":9000000,"options":[{"id":"p","label":"Alice","recommended":true}]}]}}"#
        let input = try message(raw)
        let items = QuestionRequest.parse(input,roomID:"!room:s")
        #expect(items.map(\.blockIndex) == [1,3])
        #expect(items.map(\.responseDeadline) == [1_800_001,9_000_000])
        #expect(items.first?.initialChoices == ["0":["yes"]])
        #expect(items.last?.initialChoices.isEmpty == true)
        #expect(items.first?.questions.first?.options.first?.detail == "说明")
        #expect(items.map { input.segments[$0.blockIndex].block["confirmation_id"]?.string } == ["q","q2"])
    }

    @Test func receiptUpdatesOriginalCardAndKeepsScrollTargets() throws {
        let raw = #"{"org.agentteams.run":{"version":"1","blocks":[{"type":"confirmation","confirmation_id":"q","question":"继续？","status":"pending"}]}}"#
        let pending = try message(raw)
        let receipt = try message(raw.replacingOccurrences(of:"pending",with:"answered"),id:"$receipt")
        var room = ChatRoom(id:"!room:s")
        room.ingest([pending,receipt].enumerated().map { index, m in
            MatrixEvent(event_id:m.id,sender:m.sender,type:"m.room.message",origin_server_ts:Double(index),
                        state_key:nil,redacts:nil,content:m.content)
        })
        let rows = room.conversation(agents:["@worker:s"])
        #expect(rows.map(\.id) == ["$request"])
        #expect(rows.first?.eventIDs.contains("$receipt") == true)
        room.events["$request"] = nil
        #expect(room.conversation(agents:["@worker:s"]).map(\.id) == ["$receipt"])
    }
}
