import SwiftUI
import ATCore

@main struct Snapshot {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let store = Workspace(restore:false)
        let server = try ServerAddress("https://example.invalid")
        store.signed = LoginSession(account:AccountSession(matrix:server,controller:server,accessToken:"",userID:"@me:s"),cookie:nil)
        store.profile = try JSONDecoder().decode(Profile.self,from:Data(#"{"name":"林晓","permissionLevel":1}"#.utf8))
        store.managers = [["name":.string("default"),"roomID":.string("!chat:s"),"matrixUserID":.string("@bot:s")]]
        let fixture = #"""
        {"next_batch":"demo","rooms":{"join":{"!chat:s":{"timeline":{"events":[
          {"event_id":"$a","type":"m.room.message","sender":"@me:s","origin_server_ts":1770000000000,"content":{"body":"请检查客户支持知识库，准备发布验收报告。","msgtype":"m.text"}},
          {"event_id":"$b","type":"m.room.message","sender":"@bot:s","origin_server_ts":1770000030000,"content":{"body":"目录和链接已核对。准备检查发布权限，再确认首批开放范围。","msgtype":"m.text","org.agentteams.run":{"blocks":[{"type":"tool_call","name":"核对目录","status":"completed"},{"type":"tool_call","name":"检查链接","status":"completed"}]}}},
          {"event_id":"$c","type":"m.room.message","sender":"@bot:s","origin_server_ts":1770000050000,"content":{"body":"允许检查知识库的发布权限吗？","msgtype":"m.text","org.agentteams.approval":{"version":1,"status":"pending","runtime":"qwenpaw","request_id":"sample","tool_name":"发布权限检查","parameters":"客户支持知识库 · 只读"}}}
        ]}}}}}
        """#
        store.matrix.apply(try JSONDecoder().decode(SyncResponse.self,from:Data(fixture.utf8)))
        store.hydrated = ["!chat:s"]
        store.selectInitial()
        let view = NSHostingView(rootView:RootView(store:store))
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1160,height:780),styleMask:[.borderless],backing:.buffered,defer:false)
        window.contentView = view
        window.orderBack(nil)
        for dark in [false,true] {
            window.appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
            try await Task.sleep(for:.milliseconds(450))
            view.layoutSubtreeIfNeeded()
            let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds)!
            view.cacheDisplay(in:view.bounds,to:bitmap)
            let file = dark ? "chat-dark.png" : "chat.png"
            try bitmap.representation(using:.png,properties:[:])!.write(to:URL(filePath:CommandLine.arguments[1]).appending(path:file))
        }
        window.orderOut(nil)
    }
}
