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
    let pending = ToolProcess(steps:mixed,phase:.running,expanded:.constant(false))
    let narrow = NSHostingController(rootView:pending).sizeThatFits(in:CGSize(width:296,height:800))
    precondition(narrow.width <= 296 && narrow.height <= 30,"Unexpected pending summary \(narrow)")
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
    print("PASS · five workbench round trips retain the chat reading offset")
}
