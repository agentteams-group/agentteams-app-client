import Testing
import ATCore

@Test func taskRoomAccessSeparatesMembershipFromSync() {
    #expect(TaskRecord.roomAccessHint(joined:true,invited:false).contains("同步"))
    #expect(TaskRecord.roomAccessHint(joined:false,invited:true).contains("接受邀请"))
    #expect(TaskRecord.roomAccessHint(joined:false,invited:false).contains("尚未加入"))
}

@Test func taskAccountsSeparateAdminAndRequester() {
    #expect(TaskAccounts(admin:"alice", requester:"@bob:example").summary == "负责人 @alice  ·  发起人 @bob")
    #expect(TaskAccounts(admin:"alice", requester:"@alice:example").summary == "负责人兼发起人 @alice")
    #expect(TaskAccounts(admin:nil, requester:"@bob:example").summary == "负责人 未指定  ·  发起人 @bob")
}
