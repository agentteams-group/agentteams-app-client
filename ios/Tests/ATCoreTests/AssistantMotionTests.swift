import Testing
import ATCore
import Foundation

@Test func assistantTypingComesOnlyFromSyncAndClearsImmediately() throws {
    var state = MatrixState()
    for users in [#"["@lead:s"]"#, "[]"] {
        let raw = #"{"next_batch":"n","rooms":{"join":{"!r:s":{"ephemeral":{"events":[{"type":"m.typing","content":{"user_ids":\#(users)}}]}}}}}"#
        state.apply(try JSONDecoder().decode(SyncResponse.self,from:Data(raw.utf8)))
        let room = try #require(state.rooms["!r:s"])
        #expect((room.typingUntil["@lead:s"] != nil) == (users != "[]"))
    }
}

@Test func assistantMotionSwitchesWithoutIdleFrames() {
    let idle = AssistantMotion.resolve(online:true,status:nil,active:false,waiting:false)
    #expect(idle == .idle)
    #expect((0..<84).reduce(0) { $0 + idle.step($1).milliseconds } == 45000)
    let sequence = (0..<84).map { idle.step($0).frame }
    #expect(sequence.contains(15) && sequence.contains(19))
    #expect(sequence.allSatisfy { $0 < 3 || (12...19).contains($0) })
    #expect(idle.step(88).frame == 5)
    let working = AssistantMotion.resolve(online:true,status:"idle",active:true,waiting:false)
    #expect(working == .working)
    #expect((0..<200).allSatisfy { (6...11).contains(working.step($0).frame) })
    #expect(working.step(0).frame == 6)
    #expect(idle.step(0).frame == 0)
    #expect(AssistantMotion.resolve(online:false,status:"running",active:true,waiting:false) == .still)
    #expect(AssistantMotion.resolve(online:true,status:"running",active:true,waiting:true) == .still)
}

@Test func assistantUsesOnlyRoomActivity() {
    #expect(AssistantMotion.resolve(online:true,status:"running",active:false,waiting:false) == .idle)
    #expect(AssistantMotion.resolve(online:true,status:"waiting_user",active:true,waiting:false) == .working)
    #expect(AssistantMotion.resolve(online:true,status:nil,active:true,waiting:true) == .still)
    #expect(AssistantMotion.resolve(online:true,status:"disabled",active:true,waiting:false) == .still)
}
