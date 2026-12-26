import Foundation
import ATCore

private final class NavigationEndpoint: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        precondition(url.host == "example.invalid" && url.path == "/api/v1/navigation/resolve")
        precondition(request.httpMethod == "POST" && request.value(forHTTPHeaderField:"Authorization") == "Bearer sample")
        let response = #"{"action":"open_task_artifacts","scope":"current_task"}"#
        client?.urlProtocol(self,didReceive:HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,headerFields:nil)!,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:Data(response.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor func checkVoiceNavigation() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [NavigationEndpoint.self]
    let store = Workspace(restore:false,api:APIClient(transport:URLSession(configuration:config)))
    let server = try ServerAddress("https://example.invalid")
    let account = AccountSession(matrix:server,controller:server,accessToken:"sample",userID:"@me:s")
    store.signed = LoginSession(account:account,cookie:nil)
    store.tasks = [
        ["task_id":.string("one"),"team_id":.string("red"),"title":.string("上线"),"status":.string("blocked"),
         "room_id":.string("!task:s"),"source_room_id":.string("!team:s")],
        ["task_id":.string("two"),"team_id":.string("red"),"title":.string("上线回归"),"parent_task_id":.string("one")],
        ["task_id":.string("three"),"team_id":.string("red"),"title":.string("总结"),"status":.string("done")]
    ]
    store.teams = [["name":.string("red"),"teamName":.string("设计"),"teamRoomID":.string("!team:s"),"leaderDMRoomID":.string("!hidden:s")]]
    store.managers = [["name":.string("default"),"roomID":.string("!bot:s")]]
    for id in ["!task:s","!team:s","!hidden:s","!bot:s"] { store.matrix.rooms[id] = ChatRoom(id:id) }
    store.selected = "!task:s"
    precondition(!store.acceptsSpeech("!task:s"))
    store.listeningRoom = "!task:s"
    precondition(!store.listeningHere)
    store.visibleSpeechRoom = "!task:s"
    precondition(store.acceptsSpeech("!task:s"))
    store.selected = "!team:s"
    precondition(!store.acceptsSpeech("!task:s") && !store.acceptsSpeech("!team:s"))
    store.selected = "!task:s"
    precondition(store.listeningHere && store.acceptsSpeech("!task:s"))
    store.showAccountInfo = true
    precondition(!store.listeningHere && !store.acceptsSpeech("!task:s"))
    store.showAccountInfo = false
    precondition(store.listeningHere)
    store.listeningRoom = nil
    store.selected = nil
    func apply(_ action: VoiceNavigationAction) throws {
        let choices = try store.navigationChoices(action)
        precondition(choices.count == 1)
        try store.navigate(choices[0].destination)
    }
    func say(_ text:String) async throws {
        let context = store.navigationContext
        let action = try await store.api.resolveNavigation(text,session:account,page:context.page,hasCurrentTask:context.task != nil)
        try apply(action)
    }
    let hidden = try store.navigationChoices(.init(action:.openAssistant,target:"设计"))
    precondition(hidden.isEmpty)
    store.profile = try JSONDecoder().decode(Profile.self,from:Data(#"{"name":"admin","permissionLevel":1}"#.utf8))
    try await say("打开 Agent Teams 助手")
    precondition(store.selected == "!bot:s" && store.section == .assistant)
    try await say("切换会话")
    precondition(store.voiceTopicParent?.id == "!bot:s")
    store.voiceTopicParent = nil
    try await say("打开提醒设置")
    precondition(store.voiceRoom?.panel == "成员")
    try await say("跳到首页")
    precondition(store.section == .home && store.navigationContext.page == "home")
    try await say("继续对话")
    precondition(store.selected == "!bot:s")
    try await say("前往已归档会话")
    precondition(store.showArchivedChats)
    store.showArchivedChats = false
    try await say("打开账号与连接")
    precondition(store.showAccountInfo)
    store.showAccountInfo = false
    try await say("打开任务首页")
    precondition(store.section == .work && store.work.page == .tasks && store.work.task == nil)
    try await say("看看已完成的任务")
    precondition(store.work.task == "red//three")
    try await say("清除筛选")
    precondition(store.work.task == nil && store.work.stageFilter == nil)
    try await say("哪些任务卡住了")
    precondition(store.work.boardItems(store.records).map(\.key) == ["one"])
    let multiple = try store.navigationChoices(.init(action:.openTask,target:"上"))
    precondition(multiple.count == 2 && store.work.task == nil)
    try apply(.init(action:.openTask,target:"上线"))
    precondition(store.navigationContext.task == "red//one")
    try await say("查看该任务产物")
    precondition(store.work.page == .outputs && store.work.outputs.task == "red//one")
    try apply(.init(action:.openSubtask,target:"回归"))
    precondition(store.work.task == "red//two")
    try apply(.init(action:.openTaskSource,target:"上线"))
    precondition(store.selected == "!team:s")
    try apply(.init(action:.searchRoom,target:"同步",scope:"设计"))
    precondition(store.voiceRoom?.search == "同步" && store.voiceRoom?.room == "!team:s")
    try apply(.init(action:.previewFile,target:"周报",scope:"设计"))
    precondition(store.work.files.team == "red" && store.work.files.previewQuery == "周报")
    try await say("打开我的产物")
    precondition(store.work.page == .outputs && store.work.outputs.task.isEmpty)
    store.tasks = [
        ["task_id":.string("lake-a"),"title":.string("剪辑南湖十景短片")],
        ["task_id":.string("lake-b"),"title":.string("南湖十景原声配乐")]
    ]
    let lake = VoiceNavigationAction.quickNavigation("打开南湖市井的任务",titles:store.records.map(\.title),assistants:[])
    guard let lake else { preconditionFailure("spoken task title") }
    let candidates = try store.navigationChoices(lake)
    let names = candidates.map(\.title)
    precondition(names.count == 2 && VoiceNavigationAction.taskChoice("南湖十景",titles:names) == nil)
    precondition(VoiceNavigationAction.taskChoice("第二个",titles:names) == 1)
    precondition(VoiceNavigationAction.taskChoice("配乐那个",titles:names) == 1)
    precondition(VoiceNavigationAction.taskChoice("第五个",titles:names) == nil)
    print("PASS · spoken Mandarin task title, ambiguity, follow-up keyword and ordinal")
    let unknown = try JSONDecoder().decode(VoiceNavigationAction.self,from:Data(#"{"action":"future"}"#.utf8))
    do { try apply(unknown); preconditionFailure("unknown action") }
    catch NavigationFailure.unsupported { precondition(store.work.page == .outputs) }
    print("PASS · Mac voice shortcuts, Controller, permissions, matching, task context, files and fallback")
}
