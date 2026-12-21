import SwiftUI
import ATCore

@MainActor func checkChatHeading() throws {
    let heading = MarkdownHeading("## 主持人结论")
    precondition(heading?.level == 2 && heading?.text == "主持人结论")
    precondition(MarkdownHeading("#议题") == nil)
    precondition(MarkdownHeading("####### 文本") == nil)
    var room = ChatRoom(id:"!markdown:s")
    let body = "## 主持人结论\n\n" + String(repeating:"双方完成了三轮交锋，主持人整理了双方的论证和仍待解决的分歧。",count:5)
    room.ingest([try sampleEvent("$heading",1000,["body":.string(body)])])
    let message = room.messages.first!
    let view = ChatMemberText(store:Workspace(restore:false),room:room,message:message,text:body,hiddenRecipient:nil)
        .font(.system(size:14)).frame(width:240)
    let size = NSHostingController(rootView:view).sizeThatFits(in:CGSize(width:240,height:500))
    precondition(size.height > 85,"Markdown paragraphs must wrap below the heading")
    print("PASS · chat headings display without syntax markers, with wrapped paragraphs below")
}

@MainActor func checkToolLayout() {
    for (name,asset) in [("github-dev-team.issue_read","Toolgh"),("mcp__github_agentteams_team__search_code","Toolgh"),
                         ("release-github.find_case_pr","Toolgh"),("mcp__docs__search","Toolmcp"),
                         ("mcp__notgithub__get","Toolmcp"),("spawn_agent","ToolBot"),("mcp__teamharness__a2a","Toola2a")] {
        let item = ToolActivity(["type":.string("tool_call"),"tool_name":.string(name),
                                 "arguments":.object(["action":.string("invoke"),"target":.string("reviewer")])],index:0)
        precondition(item.productImage == asset)
        if asset == "Toola2a" { precondition(item.title == "A2A · 调用智能体" && item.target == "reviewer") }
        if asset == "Toolgh" { precondition(item.title.hasPrefix("GitHub · ")) }
    }
    for alias in ["terminal","exec_command","execute_command","Bash"] {
        precondition(ToolActivity(["type":.string("tool_call"),"tool_name":.string(alias)],index:0).symbol == "terminal")
    }
    print("PASS · GitHub aliases, generic MCP, child bot and A2A invocation with recipient")

    let context = ToolActivity(["type":.string("tool_call"),"tool_name":.string("context_compaction"),
                                "status":.string("running")],index:0)
    precondition(context.title == "优化上下文" && context.running)
    let steps = ["核对目录","检查链接"].enumerated().map { index,name in
        ToolActivity(["type":.string("tool_call"),"name":.string(name),"status":.string("completed")],index:index)
    }
    func size(_ expanded:Bool,width:CGFloat) -> CGSize {
        let process = ToolProcess(steps:steps,phase:.completed,expanded:.constant(expanded))
        return NSHostingController(rootView:process).sizeThatFits(in:CGSize(width:width,height:800))
    }
    let compact = size(false,width:880)
    precondition(compact.width < 200 && compact.height <= 30,"Oversized tool summary \(compact)")
    let details = size(true,width:880)
    precondition(details.width <= 420 && details.height > compact.height)
    precondition(size(true,width:296).width <= 296)
    let mixed = ["failed","waiting_approval"].enumerated().map { index,status in
        ToolActivity(["type":.string("tool_call"),"name":.string("a_very_long_integration_tool_name"),
                      "status":.string(status)],index:index)
    }
    let pending = ToolProcess(steps:mixed,phase:.completed,expanded:.constant(false))
    let narrow = NSHostingController(rootView:pending).sizeThatFits(in:CGSize(width:296,height:800))
    precondition(narrow.width <= 296 && narrow.height <= 30,"Unexpected pending summary \(narrow)")
    let untimed = ToolActivity(["type":.string("thinking"),"text":.string("核对结果")],index:0)
    let timed = ToolActivity(["type":.string("tool_call"),"tool_name":.string("execute_command"),
                              "status":.string("failed"),"started_at":.number(1000),"finished_at":.number(1004)],index:1)
    precondition(untimed.elapsed == nil && timed.elapsed != nil)
    let compactSteps = ToolProcess(steps:[untimed,timed],phase:.running,expanded:.constant(false))
    let compactStepsSize = NSHostingController(rootView:compactSteps).sizeThatFits(in:CGSize(width:240,height:800))
    precondition(compactStepsSize.width <= 240 && (79...84).contains(compactStepsSize.height),
                 "Timed and untimed steps must fit on one line each: \(compactStepsSize)")
    let liveSteps = (0..<12).map { ToolActivity(["type":.string("thinking"),"content":.string("步骤 \($0)")],index:$0) }
    for phase in [RunPhase.running,nil] {
        let live = ToolProcess(steps:liveSteps,phase:phase,expanded:.constant(false),streaming:true)
        let liveSize = NSHostingController(rootView:live).sizeThatFits(in:CGSize(width:420,height:800))
        precondition((129...136).contains(liveSize.height),"A running process must open by default with room for four rows: \(liveSize)")
    }
    print("PASS · compact tool summary \(compact) and inline details \(details)")
}

@MainActor func checkReadingPosition() async throws {
    _ = NSApplication.shared
    let store = Workspace(restore:false)
    let server = try ServerAddress("https://example.invalid")
    store.signed = LoginSession(account:AccountSession(matrix:server,controller:server,accessToken:"",userID:"@me:s"),cookie:nil)
    let id = "!test:s"
    store.profile = try JSONDecoder().decode(Profile.self,from:Data(#"{"name":"me","permissionLevel":1}"#.utf8))
    store.managers = [["name":.string("default"),"roomID":.string(id),"matrixUserID":.string("@bot:s")]]
    var room = ChatRoom(id:id)
    room.ingest(try (0..<60).map { index in
        try sampleEvent("$\(index)",index*60000,["body":.string("第 \(index) 条历史消息")],from:"@bot:s")
    })
    let feed = RoomFeed(room,agents:store.agentIDs)
    precondition(feed.groups(feed.bubbles[1],after:feed.bubbles[0],user:"@me:s"))
    precondition(!feed.groups(feed.bubbles[2],after:feed.bubbles[0],user:"@me:s"))
    precondition(!feed.groups(feed.bubbles[1],after:feed.bubbles[0],user:"@bot:s"))
    store.matrix.rooms[id] = room
    store.feeds[id] = feed
    store.hydrated = [id]
    store.selectInitial()
    precondition(store.section == .home && store.selected == nil)
    store.openRoom(id)
    precondition(store.section == .assistant && store.selected == id)
    store.goBack()
    precondition(store.section == .home && store.selected == nil)
    store.switchSection(.assistant)
    let view = NSHostingView(rootView:RootView(store:store))
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1160,height:780),styleMask:.borderless,backing:.buffered,defer:false)
    window.alphaValue = 0
    window.contentView = view
    window.orderBack(nil)
    defer { window.orderOut(nil) }
    func timeline(_ view:NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView,scroll.bounds.width > 400,scroll.bounds.height > 300 { return scroll }
        for child in view.subviews {
            if let found = timeline(child) { return found }
        }
        return nil
    }
    try await Task.sleep(for:.milliseconds(300))
    let scroll = timeline(view)!
    precondition(scroll.bounds.width > 880,"Assistant chats must have only one sidebar")
    let clip = scroll.contentView
    precondition(clip.bounds.minY > 1000)
    func append(_ event: MatrixEvent) {
        room.ingest([event])
        store.matrix.rooms[id] = room
        store.feeds[id] = RoomFeed(room,agents:store.agentIDs)
    }
    for position in stride(from:clip.bounds.minY,through:517,by:-110) {
        clip.scroll(to:NSPoint(x:0,y:position))
        scroll.reflectScrolledClipView(clip)
        try await Task.sleep(for:.milliseconds(35))
    }
    try await Task.sleep(for:.milliseconds(250))
    let start = clip.bounds.minY
    precondition(start > 0 && start < 1000,"Initial scroll failed: \(start), document \(scroll.documentView!.bounds)")
    store.drafts[id] = Draft(file:Attachment(name:"预览.png",bytes:Data(count:1024)))
    try await Task.sleep(for:.milliseconds(200))
    precondition(abs(clip.bounds.minY - start) < 3,"Adding an attachment moved the reading position \(start) → \(clip.bounds.minY)")
    var original:ReadingSpot?
    for _ in 0..<5 {
        store.switchSection(.work)
        try await Task.sleep(for:.milliseconds(130))
        guard let saved = store.reading[id]?[""] else { preconditionFailure("Missing reading position") }
        if let original {
            precondition(saved.id == original.id && abs(saved.anchor - original.anchor) < 0.003)
        } else { original = saved }
        store.switchSection(.assistant)
        try await Task.sleep(for:.milliseconds(300))
        let end = timeline(view)!.contentView.bounds.minY
        // LazyVStack refines the estimated heights of offscreen rows as the view is rebuilt.
        precondition(abs(end - start) < 5,"Lost reading position \(start) → \(end)")
    }
    append(try sampleEvent("$passive",60*60000,["body":.string("翻看历史时收到的新回复")],from:"@bot:s"))
    try await Task.sleep(for:.milliseconds(250))
    precondition(abs(timeline(view)!.contentView.bounds.minY - start) < 5,"A new reply jumped away from restored history")
    store.switchSection(.work)
    try await Task.sleep(for:.milliseconds(150))
    store.reading[id] = [:]
    store.switchSection(.assistant)
    try await Task.sleep(for:.milliseconds(300))
    let latest = timeline(view)!.contentView
    append(try sampleEvent("$sent",61*60000,["body":.string("发送后的新消息")],from:"@me:s"))
    try await Task.sleep(for:.milliseconds(150))
    let afterSend = latest.bounds.minY
    append(try sampleEvent("$reply",62*60000,["body":.string("回复开始"),"org.agentteams.streaming":.bool(true)],from:"@bot:s"))
    try await Task.sleep(for:.milliseconds(250))
    let stream = timeline(view)!
    let longReply = (1...75).map { "回复第 \($0) 行" }.joined(separator:"\n\n")
    append(try sampleEvent("$reply-edit",63*60000,["m.relates_to":.object([
        "rel_type":.string("m.replace"),"event_id":.string("$reply")]),
        "m.new_content":.object(["body":.string(longReply)])],from:"@bot:s"))
    try await Task.sleep(for:.milliseconds(500))
    let distance = stream.documentView!.bounds.maxY - latest.bounds.maxY
    precondition(latest.bounds.minY > afterSend + 120 && abs(distance) < 4,
                 "A streamed reply grew beyond the visible bottom by \(distance) pt")
    print("PASS · follow a growing reply to its measured bottom and retain the chat reading offset through workbench round trips")
}
