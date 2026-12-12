import ATCore
import Foundation

private struct CheckFailure: LocalizedError {
    let errorDescription: String?
    init(_ message:String) { errorDescription = message }
}

// The Go fixture creates both endpoints and all identities for this single run.
@MainActor func checkIsolatedLifecycle() async throws {
    let input = try JSONDecoder().decode([String:String].self,from:FileHandle.standardInput.readDataToEndOfFile())
    guard let matrix = input["matrix"],let controller = input["controller"],
          [matrix,controller].allSatisfy({ $0.wholeMatch(of:#/http:\/\/127\.0\.0\.1:[0-9]+/#) != nil }),
          let room = input["room"],room.hasSuffix(":mac-lifecycle.invalid"),
          let decline = input["decline"],decline.hasSuffix(":mac-lifecycle.invalid"),
          let password = input["password"] else { throw APIError.invalidResponse }
    let api = APIClient()
    func login(_ name:String) async throws -> AccountSession {
        let session = try await api.macLogin(matrix:ServerAddress(matrix),controller:ServerAddress(controller),user:name,password:password)
        guard session.userID == "@\(name):mac-lifecycle.invalid" else { throw APIError.invalidResponse }
        return session
    }
    func workspace(_ session:AccountSession) async throws -> Workspace {
        let store = Workspace(restore:false,api:api)
        store.signed = LoginSession(account:session,cookie:nil)
        store.profile = try await api.me(session)
        store.teams = try await api.list(session,"teams")
        store.apply(try await api.macSync(session,since:nil).sync)
        store.archived = try await api.controllerJSON(session,["task-rooms","archived"]).rows("rooms")
        return store
    }
    let alice = try await login("alice"), bob = try await login("bob")
    let admin = try await workspace(alice), member = try await workspace(bob)
    guard member.visibleInvites.contains(room),member.visibleInvites.contains(decline),
          member.inviters[room] == alice.userID,member.matrix.invites[room] == "Mac lifecycle"
    else { throw CheckFailure("invitation name or sender") }
    try await api.rejectInvite(bob,room:decline)
    try await api.join(bob,room:room)
    member.apply(try await api.macSync(bob,since:member.matrix.nextBatch).sync)
    guard member.visibleInvites.isEmpty,member.inviters.isEmpty,member.conversations.contains(where:{ $0.id == room }),
          member.matrix.rooms[decline] == nil else { throw CheckFailure("invitation sync") }
    print("PASS · invitation sender, name, join, decline and incremental sync")
    let photo = try Attachment.image(samplePhoto)
    let uri = try await photo.upload(alice,transport:.shared,progress:Progress(totalUnitCount:1))
    _ = try await api.matrixJSON(alice,["profile",alice.userID,"avatar_url"],method:"PUT",body:["avatar_url":.string(uri)])
    _ = try await api.send(alice,room:room,body:"After avatar update",transactionID:UUID().uuidString)
    member.apply(try await api.macSync(bob,since:member.matrix.nextBatch).sync)
    guard let chat = member.matrix.rooms[room],let signed = member.signed,
          member.portrait(alice.userID,in:chat).mxc == uri,
          let picture = member.pictures(chat).first,picture.mxc == uri,
          await picture.load(signed) != nil else { throw CheckFailure("Matrix member avatar") }
    _ = try await api.matrixJSON(alice,["rooms",room,"state","m.room.avatar"],method:"PUT",body:["url":.string(uri)])
    member.apply(try await api.macSync(bob,since:member.matrix.nextBatch).sync)
    guard let updatedRoom = member.matrix.rooms[room],
          member.pictures(updatedRoom) == [Portrait(kind:nil,name:room,mxc:uri)]
    else { throw CheckFailure("Matrix room avatar precedence") }
    print("PASS · Matrix profile and room avatar update, member thumbnail and room precedence")
    let path = ["task-rooms",room,"archive"]
    let rights = try await api.controllerJSON(alice,path), other = try await api.controllerJSON(bob,path)
    guard RoomOperation.archive.allowed(rights,room:room,records:[]),
          !RoomOperation.archive.allowed(other,room:room,records:[]) else { throw CheckFailure("archive rights") }
    do {
        try await member.changeRoom(.archive,room:room,session:bob)
        throw APIError.invalidResponse
    } catch APIError.http(409,_) {}
    print("PASS · two Human logins, Team Admin and ordinary member have distinct rights")
    admin.tasks = try await api.list(alice,"tasks")
    guard let main = admin.records.first(where:{ $0.key == "main" && $0.room == room }),
          let child = admin.records.first(where:{ $0.key == "t1" && $0.root == main.key }),
          let report = try await api.outputs(alice,task:child).first,
          let login = admin.signed else { throw CheckFailure("active task or report") }
    let original = try await report.read(login)
    let detail = try await api.controllerJSON(alice,main.path,query:main.query)["task"]?.object ?? [:]
    guard original == Data("Verified report\n".utf8),
          main.canCancel(detail,level:admin.profile?.permissionLevel,teams:admin.teams)
    else { throw CheckFailure("report bytes or cancellation permissions") }
    let reason = "Mac lifecycle acceptance"
    let result = try await api.cancelTask(alice,task:main,reason:reason)
    let updated = try await api.controllerJSON(alice,main.path,query:main.query)["task"]?.object ?? [:]
    admin.tasks = try await api.list(alice,"tasks")
    guard result == .applied,updated.text("status") == "cancelled",
          updated["cancellation"]?.object?.text("reason") == reason,
          admin.records.contains(where:{ $0.id == child.id && $0.status == "completed" }),
          try await report.read(login) == original else { throw CheckFailure("cancellation projection") }
    print("PASS · main cancellation, reason, accepted execution and exact artifact bytes")
    let first = try await api.send(alice,room:room,body:"Before archive",transactionID:UUID().uuidString)
    try await admin.changeRoom(.archive,room:room,session:alice)
    let archived = try await workspace(bob)
    guard let entry = archived.archived.first(where:{ $0.text("room_id") == room }),
          ArchiveScope.member.matches(entry,user:bob.userID),ArchiveScope.admin.matches(entry,user:alice.userID),
          entry["can_delete"] == .bool(false),archived.matrix.rooms[room] == nil,
          !admin.canPost(room),try await report.read(login) == original else { throw CheckFailure("archive visibility or artifact") }
    await archived.openHistory(room)
    guard archived.feeds[room]?.bubbles.contains(where:{ $0.id == first }) == true,
          !archived.canPost(room) else { throw CheckFailure("archived history") }
    print("PASS · archived room hidden from sync, readable history, retained file and member/admin filters")
    try await admin.changeRoom(.unarchive,room:room,session:alice)
    let restored = try await api.macSync(bob,since:archived.matrix.nextBatch).sync
    guard restored.rooms?.join?[room] != nil,admin.canPost(room) else { throw CheckFailure("restored membership") }
    let next = try await api.send(bob,room:room,body:"After restore",transactionID:UUID().uuidString)
    admin.apply(try await api.macSync(alice,since:nil).sync)
    guard admin.feeds[room]?.bubbles.contains(where:{ $0.id == next }) == true else { throw CheckFailure("restored message") }
    print("PASS · unarchive, member incremental sync and new message visible to admin")
    try await admin.changeRoom(.archive,room:room,session:alice)
    archived.apply(restored)
    await archived.refresh(bob)
    guard archived.records.contains(where:{ $0.id == child.id }),
          let memberReport = try await api.outputs(bob,task:child).first,let memberLogin = archived.signed,
          try await memberReport.read(memberLogin) == original else { throw CheckFailure("member task access") }
    archived.work.select(main)
    archived.work.outputs.task = child.id
    archived.preview = memberReport
    archived.submitted = ["approval/\(room)/test","question/\(decline)/test"]
    admin.work.select(main)
    admin.preview = report
    admin.work.outputs.task = child.id
    try await admin.changeRoom(.delete,room:room,session:alice)
    let delta = try await api.request(SyncResponse.self,server:bob.matrix,path:["_matrix","client","v3","sync"],
        token:bob.accessToken,query:["timeout":"0","since":restored.next_batch])
    archived.apply(delta)
    await archived.refresh(bob)
    guard archived.matrix.rooms[room] == nil,!archived.canPost(room),archived.feeds[room] == nil
    else { throw CheckFailure("deleted room on second client, leave event = \(delta.rooms?.leave?[room] != nil)") }
    guard archived.preview == nil,archived.work.outputs.task.isEmpty,archived.work.task == nil,
          archived.submitted == ["question/\(decline)/test"]
    else { throw CheckFailure("stale selection on second client, index complete = \(archived.taskIndexComplete)") }
    let remaining = try await api.list(alice,"tasks")
    let final = try await workspace(bob)
    guard !remaining.contains(where:{ ["main","t1"].contains($0.text("task_id")) }),
          admin.work.task == nil,admin.preview == nil,admin.work.outputs.task.isEmpty,admin.matrix.rooms[room] == nil,
          final.matrix.rooms[room] == nil,!final.isArchived(room) else { throw CheckFailure("post-delete state") }
    print("PASS · delete removed the test room, main task, execution, output selection and preview")
}
