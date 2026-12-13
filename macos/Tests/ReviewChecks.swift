import Foundation
import ATCore

@MainActor func checkReview() throws {
    let store = Workspace(restore:false)
    let server = try ServerAddress("https://example.invalid")
    store.signed = LoginSession(account:AccountSession(matrix:server,controller:server,accessToken:"",userID:"@me:s"),cookie:nil)
    store.profile = try JSONDecoder().decode(Profile.self,from:Data(#"{"name":"me","permissionLevel":2}"#.utf8))
    let id = "!r:s"
    var room = ChatRoom(id:id)
    let report = #"""
    {"type":"review.report","payload":{"round":2,"verdict":"revision_needed","summary":"请复核","issues":[
        {"id":"X","severity":"new"},{"id":"B","severity":"blocker","anchor":"交付页","owner_node":"worker","repro":"打开链接"},
        {"id":"A","severity":"suggestion","anchor":"附录"},{"id":"B","severity":"suggestion","anchor":"冲突"}]}}
    """#
    let block = try JSONDecoder().decode(JSONValue.self,from:Data(report.utf8))
    let event = try sampleEvent("$report",10,["body":.string("报告"),"org.agentteams.run":.object(["blocks":.array([block])])])
    room.ingest([event])
    store.matrix.rooms[id] = room
    store.workers = [["matrixUserID":.string("@agent:s")]]
    store.rebuild(id)
    guard let item = store.feeds[id]?.messages.first,let parsed = ReviewReport(item.blocks[0]) else { throw APIError.invalidResponse }
    precondition(parsed.round == 2 && parsed.issues.map(\.id) == ["B","A"] && parsed.verdict == "需修订")
    precondition(ReviewReport(["round":.number(0),"verdict":.string("pass")]) == nil)
    store.drafts[id] = Draft(text:"已有内容",thread:"$thread")
    store.drafts["!other:s"] = Draft(text:"其他草稿")
    let token = store.drafts[id]?.transaction
    store.appendReview(parsed,selected:["B"],message:item,room:id)
    let draft = store.drafts[id]!
    for word in ["已有内容\n\n","第 2 轮","$report","阻断","交付页","打开链接","worker"] {
        precondition(draft.text.contains(word))
    }
    precondition(!draft.text.contains("附录") && draft.transaction != token && draft.thread == "$thread")
    precondition(store.drafts["!other:s"]?.text == "其他草稿" && store.sending.isEmpty)
    store.archived = [["room_id":.string(id)]]
    precondition(!store.canFollowReview(item,room:id))
    store.archived = []
    let power = try JSONDecoder().decode(MatrixEvent.self,from:Data(#"{"event_id":"$power","type":"m.room.power_levels","state_key":"","content":{"events":{"m.room.message":50}}}"#.utf8))
    store.matrix.rooms[id]?.ingestMac([power])
    precondition(!store.canFollowReview(item,room:id))
    store.appendReview(parsed,selected:["A"],message:item,room:id)
    precondition(store.drafts[id]?.text == draft.text)
    print("PASS · ordered review issues, selected repair draft, existing thread, archived and Matrix read-only rooms")
}
