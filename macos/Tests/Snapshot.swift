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
          {"event_id":"$prev1","type":"m.room.message","sender":"@me:s","origin_server_ts":1769999520000,"content":{"msgtype":"m.text","body":"客户支持知识库这周有哪些更新？"}},
          {"event_id":"$prev2","type":"m.room.message","sender":"@bot:s","origin_server_ts":1769999560000,"content":{"msgtype":"m.text","body":"更新了 3 篇常见问题，新增 2 篇配置指南。主要变化是账号登录、权限申请和工单转交。"}},
          {"event_id":"$prev3","type":"m.room.message","sender":"@bot:s","origin_server_ts":1769999570000,"content":{"msgtype":"m.text","body":"5 篇文档已归入对应目录，还有 18 条内部链接需要核对。"}},
          {"event_id":"$prev4","type":"m.room.message","sender":"@me:s","origin_server_ts":1769999640000,"content":{"msgtype":"m.text","body":"这批先给客户支持团队试用。"}},
          {"event_id":"$prev5","type":"m.room.message","sender":"@bot:s","origin_server_ts":1769999650000,"content":{"msgtype":"m.text","body":"已记录首批开放范围。发布前还需要检查目录、链接和访问权限。"}},
          {"event_id":"$a","type":"m.room.message","sender":"@me:s","origin_server_ts":1770000000000,"content":{"body":"请检查客户支持知识库，准备发布验收报告。","msgtype":"m.text","com.agentteams.read_audience":{"version":1,"members":[{"user_id":"@bot:s","display_name":"助手","kind":"agent"}]}}},
          {"event_id":"$read","type":"com.agentteams.session_receipt","sender":"@bot:s","origin_server_ts":1770000001000,"content":{"version":1,"status":"read","m.relates_to":{"rel_type":"com.agentteams.session_receipt","event_id":"$a"}}},
          {"event_id":"$b","type":"m.room.message","sender":"@bot:s","origin_server_ts":1770000030000,"content":{"body":"目录和链接已核对。准备检查发布权限，再确认首批开放范围。","msgtype":"m.text","org.agentteams.run":{"blocks":[{"type":"thinking","content":"我先核对知识库的目录和内部链接。"},{"type":"tool_call","tool_name":"execute_command","arguments":{"command":"kb verify --team support --scope knowledge-base --check directory,links --read-only"},"started_at":1000,"finished_at":1003,"status":"completed","result":"目录和链接已核对。"}]}}},
          {"event_id":"$c","type":"m.room.message","sender":"@bot:s","origin_server_ts":1770000050000,"content":{"body":"允许检查知识库的发布权限吗？","msgtype":"m.text","org.agentteams.approval":{"version":1,"status":"pending","runtime":"qwenpaw","request_id":"sample","tool_name":"execute_command","parameters":"{\"command\":\"kb access check --team support --read-only\",\"cwd\":\"/workspace/knowledge-base\"}","severity":"LOW","risk_details":"读取客户支持团队的权限配置，不修改发布范围。"}}}
        ]}}}}}
        """#
        store.apply(try JSONDecoder().decode(SyncResponse.self,from:Data(fixture.utf8)))
        store.hydrated = ["!chat:s"]
        for (i,label) in ["客户支持","产品设计","研发协作"].enumerated() {
            let id = "!assistant\(i):s",name = "helper\(i)",sender = "@\(name):s"
            store.teams.append(["leaderDMRoomID":.string(id),"teamName":.string(label),"leaderName":.string(name),
                                "admin":.object(["matrixUserId":.string("@me:s")])])
            store.workers.append(["name":.string(name),"matrixUserID":.string(sender)])
            var room = ChatRoom(id:id)
            let preview = ["已整理本周客户反馈。","首页的两版方案已更新。","发布检查已完成。"][i]
            let data = #"{"event_id":"$preview","type":"m.room.message","sender":"\#(sender)","origin_server_ts":\#(1769999800000-i*60000),"content":{"msgtype":"m.text","body":"\#(preview)"}}"#
            room.ingest([try JSONDecoder().decode(MatrixEvent.self,from:Data(data.utf8))])
            store.matrix.rooms[id] = room
            store.hydrated.insert(id)
            store.rebuild(id)
        }
        store.matrix.rooms["!chat:s"]?.unread = 2
        store.markers["!chat:s"] = "$a"
        store.switchSection(.assistant)
        let view = NSHostingView(rootView:AnyView(RootView(store:store)))
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1160,height:780),styleMask:[.borderless],backing:.buffered,defer:false)
        let login = NSHostingView(rootView:RootView(store:Workspace(restore:false))
            .defaultAppStorage(UserDefaults(suiteName:"AgentTeamsSnapshot")!))
        window.contentView = login
        window.orderBack(nil)
        try await Task.sleep(for:.milliseconds(250))
        login.layoutSubtreeIfNeeded()
        let screen = login.bitmapImageRepForCachingDisplay(in:login.bounds)!
        login.cacheDisplay(in:login.bounds,to:screen)
        try screen.representation(using:.png,properties:[:])!.write(to:URL(filePath:CommandLine.arguments[1]).appending(path:"login.png"))
        window.contentView = view
        for file in ["chat.png","chat-tools.png","running.png","chat-dark.png","decisions.png","chat-compact.png","attachment.png","report.png","assignment.png","board.png","task-detail.png","graph.png","cancelled.png","output.png","tree.png","file.png","images.png","inbox-jump.png","inbox.png","answered.png","team-avatars.png","group-control.png","retry-target.png"] {
            let dark = file == "chat-dark.png"
            if file == "chat-tools.png" { store.expandedTools["!chat:s"] = ["$b"] }
            if file == "running.png" {
                store.matrix.rooms["!chat:s"]?.members = ["@me:s":"林晓","@bot:s":"平台助手"]
                let live = #"""
                {"next_batch":"running","rooms":{"join":{"!chat:s":{"timeline":{"events":[
                  {"event_id":"$control","sender":"@bot:s","type":"m.room.message","origin_server_ts":1770000051000,"content":{"com.agentteams.execution":{"status":"running","run_id":"verify","capabilities":["stop","steer"]}}},
                  {"event_id":"$progress","sender":"@bot:s","type":"m.room.message","origin_server_ts":1770000052000,"content":{"body":"检查目录","org.agentteams.progress_only":true,"org.agentteams.run":{"run_id":"verify","blocks":[{"type":"tool_call","tool_name":"read_file","status":"running","arguments":{"path":"发布清单.md"}}]}}}
                ]}}}}}
                """#
                store.apply(try JSONDecoder().decode(SyncResponse.self,from:Data(live.utf8)))
                let runs = Execution.active(store.matrix.rooms["!chat:s"]!,user:store.user,agents:store.agentIDs)
                precondition(runs.count == 1 && runs[0].stop && runs[0].steer && store.feeds["!chat:s"]?.controlAnchor(runs[0]) == "$progress")
                store.drafts["!chat:s"] = Draft(text:"请一并核对文件版本。")
            }
            if dark {
                for key in ["$control","$progress"] { store.matrix.rooms["!chat:s"]?.events[key] = nil }
                store.rebuild("!chat:s")
                store.drafts["!chat:s"] = nil
            }
            if dark { store.expandedTools["!chat:s"] = nil }
            if file == "attachment.png" {
                store.drafts["!chat:s"] = Draft(file:Attachment(name:"知识库首页.png",bytes:Data(count:286400)),text:"请核对配图。")
                let progress = Progress(totalUnitCount:286400)
                progress.localizedDescription = store.drafts["!chat:s"]?.file?.name
                progress.localizedAdditionalDescription = store.drafts["!chat:s"]?.file?.detail
                progress.completedUnitCount = 126000
                store.uploads["!chat:s"] = progress
                store.sending.insert("!chat:s")
            }
            if file == "report.png" {
                store.drafts["!chat:s"] = nil
                store.uploads["!chat:s"] = nil
                store.sending.remove("!chat:s")
                let report = #"""
                {"next_batch":"report","rooms":{"join":{"!chat:s":{"timeline":{"events":[
                  {"event_id":"$report","type":"m.room.message","sender":"@bot:s","origin_server_ts":1770000160000,"content":{"msgtype":"m.text","body":"发布前复核完成，还有两项需要处理。","org.agentteams.run":{"blocks":[{"type":"review.report","payload":{"title":"知识库验收报告","round":2,"verdict":"revision_needed","issues":[{"id":"A","severity":"blocker","anchor":"用户手册 · 访问权限","repro":"从支持群打开手册，首次访问会要求单独授权。","owner_node":"权限检查"},{"id":"B","severity":"suggestion","anchor":"附录 · 常用链接","repro":"给旧版用户补充迁移说明。","owner_node":"文档校对"}]}}]}}}
                ]}}}}}
                """#
                window.setContentSize(NSSize(width:1160,height:780))
                store.apply(try JSONDecoder().decode(SyncResponse.self,from:Data(report.utf8)))
            }
            if file == "chat-compact.png" {
                let reminder = #"""
                {"next_batch":"notice","rooms":{"join":{"!chat:s":{"unread_notifications":{"notification_count":1},"timeline":{"events":[
                  {"event_id":"$notice","type":"m.room.message","sender":"@bot:s","origin_server_ts":1770000120000,"content":{"msgtype":"m.text","body":"验收报告草稿已生成，请确认开放范围。","org.agentteams.assistant_reminder":{"title":"发布检查","recipient":"@me:s"}}}
                ]}}}}}
                """#
                store.markers["!chat:s"] = "$q"
                store.apply(try JSONDecoder().decode(SyncResponse.self,from:Data(reminder.utf8)))
                window.setContentSize(NSSize(width:800,height:540))
            }
            if file == "decisions.png" {
                let question = #"""
                {"next_batch":"question","rooms":{"join":{"!chat:s":{"timeline":{"events":[
                  {"event_id":"$q","type":"m.room.message","sender":"@bot:s","origin_server_ts":1770000090000,"content":{"msgtype":"m.text","body":"还需要确认两个发布细节。","org.agentteams.run":{"version":"1","blocks":[{"type":"confirmation","confirmation_id":"scope","questions":[{"id":"scope","question":"首批向哪些团队开放？","multi_select":true,"options":[{"id":"support","label":"客户支持"},{"id":"sales","label":"销售"},{"id":"service","label":"售后服务"}]},{"id":"time","question":"计划什么时候发布？"}]}]}}}
                ]}}}}}
                """#
                store.apply(try JSONDecoder().decode(SyncResponse.self,from:Data(question.utf8)))
                store.questionDrafts["question/!chat:s/@bot:s/scope"] = QuestionDraft(selected:["scope":["support","service"]],custom:["time":"明天上午 10 点"])
            }
            if file == "file.png" {
                let sample = WorkFile(source:.personal("林晓"),path:"知识库验收报告.md",size:1850)
                view.rootView = AnyView(FilePreview(store:store,file:sample).frame(width:760,height:620).background(Color.surface))
                window.setContentSize(NSSize(width:760,height:620))
            }
            if file == "assignment.png" {
                window.setContentSize(NSSize(width:1160,height:780))
                store.taskIndexComplete = true
                store.tasks = ["发布客户支持知识库","检查目录与链接","核对开放范围","检查发布权限","生成验收报告"].enumerated().map { i,title in
                    ["task_id":.string("KB-10\(i)"),"title":.string(title),"team_id":.string("客户支持"),
                     "task_kind":.string(i == 0 ? "main" : "execution"),"parent_task_id":.string(i == 0 ? "" : "KB-100"),
                     "assigned_to":.string("知识库助手"),"room_id":.string("!chat:s"),
                     "status":.string(["in_progress","completed","submitted","in_progress","pending"][i]),
                     "depends_on":.array([[],[],["KB-101"],["KB-101"],["KB-102","KB-103"]][i].map(JSONValue.string)),
                     "spec":.string("整理主要条目，确认发布权限和首批开放范围，完成后提交验收报告。")]
                }
                store.matrix.rooms["!chat:s"]?.members["@bot:s"] = "平台助手"
                store.matrix.rooms["!delivery:s"] = ChatRoom(id:"!delivery:s",name:"知识库协作")
                store.tasks[0]["room_id"] = .string("!delivery:s")
                store.tasks[0]["source_room_id"] = .string("!chat:s")
                store.tasks[0]["originEventId"] = .string("$a")
                store.tasks[0]["samplePermissions"] = .object(["is_task_room":.bool(true),"can_archive":.bool(true),"archived":.bool(false)])
                let assignment = #"""
                {"next_batch":"dispatch","rooms":{"join":{"!chat:s":{"timeline":{"events":[
                  {"event_id":"$dispatch","type":"m.room.message","sender":"@bot:s","origin_server_ts":1770000210000,"content":{"msgtype":"m.text","body":"已安排知识库助手处理发布检查。","org.agentteams.coordination":{"channel_meta":{"sender_id":"@bot:s","agent_matrix_user_id":"@worker:s","teamharness_coordination":{"kind":"task_assigned","task_id":"KB-100","main_task_id":"KB-100"}}}}}
                ]}}}}}
                """#
                store.apply(try JSONDecoder().decode(SyncResponse.self,from:Data(assignment.utf8)))
            }
            if file == "board.png" {
                store.tasks[1]["spec"] = .string("逐项检查知识库目录中的页面跳转与站内引用，记录访问失败的链接。")
                store.tasks[1]["summary"] = .string("## 目录与链接检查通过\n- 已验证 **5 个目录** 和 **18 条链接**。\n- 所有链接均可打开，未发现失效引用。")
                store.tasks[1]["handoff"] = .string("下一步由客户支持团队确认首批开放范围。")
                store.tasks[3]["spec"] = .string("核对客户支持团队的只读权限，确认是否具备发布条件。")
                store.openTask(store.records[0])
            }
            if file == "task-detail.png" { store.work.select(store.records[1]) }
            if file == "graph.png" {
                store.work.select(store.records[0])
                store.work.tab = "拓扑"
                store.work.graphNode = store.records[3].id
            }
            if file == "cancelled.png" {
                store.work.tab = "概要"
                store.tasks[0]["cancellation"] = .object(["reason":.string("本周暂停发布，已完成的核对结果保留。"),
                                                        "cancelledAt":.string("2026-12-12T10:08:00Z")])
                store.tasks[0]["created_at"] = .string("2026-12-12T10:01:00Z")
                for i in [0,2,4] { store.tasks[i]["status"] = .string("cancelled") }
                store.tasks[3]["status"] = .string("blocked")
            }
            if file == "output.png" {
                let task = store.records[0]
                store.sampleFiles = ["验收报告.pdf","检查结果.json","知识库目录.md","首批发布范围.xlsx"].enumerated().map { i,name in
                    WorkFile(source:.task(task,[:]),path:name,size:[1728190,5874,6745,58129][i])
                }
                store.work.outputs.project = task.group
                store.work.outputs.task = task.id
                store.work.page = .outputs
            }
            if file == "tree.png" {
                store.sampleFiles = ["客户支持/知识库验收报告.pdf","客户支持/发布检查/检查结果.json","客户支持/发布检查/首批发布范围.xlsx",
                                     "客户支持/知识库目录.md","会议记录/支持组会议.md","工作简报.md"].enumerated().map { i,path in
                    WorkFile(source:.personal("林晓"),path:path,size:[1728190,5874,58129,6745,2593,936][i])
                }
                store.work.files.layout = "树形"
                store.work.files.expanded = ["客户支持/","客户支持/发布检查/"]
                store.work.page = .files
            }
            if file == "images.png" {
                let uri = "mxc://s/example"
                let sample = URL(filePath:CommandLine.arguments[1]).appending(path:"graph.png")
                let image = NSImage(contentsOf:sample)!.cgImage(forProposedRect:nil,context:nil,hints:nil)!
                store.messageImages.setObject(image,forKey:(store.session!.id.uuidString + uri) as NSString)
                let photos = #"""
                {"next_batch":"photos","rooms":{"join":{"!chat:s":{"timeline":{"events":[
                  {"event_id":"$photo1","type":"m.room.message","sender":"@me:s","origin_server_ts":1770000250000,"content":{"msgtype":"m.image","url":"mxc://s/example","filename":"验收步骤.png","body":"帮我核对这张图里的验收步骤。"}},
                  {"event_id":"$photo2","type":"m.room.message","sender":"@bot:s","origin_server_ts":1770000350000,"content":{"msgtype":"m.image","url":"mxc://s/example","filename":"任务拓扑.png","body":"有两个步骤可以并行。\n权限检查结束后就能生成报告。"}}
                ]}}}}}
                """#
                store.apply(try JSONDecoder().decode(SyncResponse.self,from:Data(photos.utf8)))
                store.openRoom("!chat:s")
                view.rootView = AnyView(RootView(store:store))
                window.setContentSize(NSSize(width:1160,height:780))
            }
            if file == "inbox-jump.png" {
                window.setContentSize(NSSize(width:800,height:540))
                let target = store.inbox("!chat:s").first { $0.message.id == "$c" }!
                store.openInbox(target)
            }
            if file == "inbox.png" {
                precondition(store.inboxJump == nil)
                let entries = store.inbox("!chat:s")
                precondition(entries.filter(\.pending).count == 2)
                view.rootView = AnyView(InboxList(store:store,rooms:store.conversations,entries:entries) { _ in }
                    .frame(width:370,height:350).background(Color.surface))
                window.setContentSize(NSSize(width:370,height:350))
            }
            if file == "answered.png" {
                let messages = #"""
                {"next_batch":"answer","rooms":{"join":{"!chat:s":{"timeline":{"events":[
                  {"event_id":"$reply","type":"m.room.message","sender":"@me:s","origin_server_ts":1770000091000,"content":{"msgtype":"m.text","body":"已选择","m.relates_to":{"rel_type":"m.reference","event_id":"$q"},"com.agentteams.answer":{"kind":"ask_user","confirmation_id":"scope","agent_id":"@bot:s","responses":[{"id":"scope","selected":["support","service"]},{"id":"time","custom":"明天上午 10 点"}]}}},
                  {"event_id":"$ack","type":"m.room.message","sender":"@bot:s","origin_server_ts":1770000092000,"content":{"msgtype":"m.text","body":"收到","org.agentteams.run":{"version":"1","blocks":[{"type":"confirmation","confirmation_id":"scope","status":"answered"}]}}}
                ]}}}}}
                """#
                store.apply(try JSONDecoder().decode(SyncResponse.self,from:Data(messages.utf8)))
                let ask = store.feeds["!chat:s"]!.messages.first { $0.id == "$q" }!
                let request = QuestionRequest.parse(ask,roomID:"!chat:s")[0]
                precondition(store.status(.question(request),source:ask) == .answered)
                view.rootView = AnyView(DecisionCard(store:store,decision:.question(request),message:ask)
                    .padding(12).frame(width:380).background(Color.surface))
                window.setContentSize(view.fittingSize)
            }
            if file == "team-avatars.png" {
                let team = #"""
                {"next_batch":"teams","rooms":{"invite":{"!invite:s":{"invite_state":{"events":[
                  {"type":"m.room.name","state_key":"","content":{"name":"文档协作组"}},
                  {"type":"m.room.avatar","state_key":"","content":{"url":"mxc://s/docs"}},
                  {"type":"m.room.member","state_key":"@me:s","sender":"@chen:s","content":{"membership":"invite"}}
                ]}}},"join":{"!support:s":{"timeline":{"events":[
                  {"type":"m.room.message","event_id":"$ask","sender":"@me:s","origin_server_ts":1770000450000,"content":{"msgtype":"m.text","body":"今天还需要核对哪些内容？"}},
                  {"type":"m.room.message","event_id":"$answer","sender":"@reviewer:s","origin_server_ts":1770000510000,"content":{"msgtype":"m.text","body":"链接已检查完毕，发布前还需要确认访问范围。"}}
                ]}}}}}
                """#
                store.teams += [["teamRoomID":.string("!support:s"),"teamName":.string("客户支持"),
                                "leaderName":.string("support"),"workerNames":.array([.string("reviewer"),.string("docs")])]]
                store.workers += [["matrixUserID":.string("@reviewer:s"),"name":.string("reviewer")]]
                store.apply(try JSONDecoder().decode(SyncResponse.self,from:Data(team.utf8)))
                store.matrix.rooms["!support:s"]?.members["@reviewer:s"] = "文档审核助手"
                store.hydrated.insert("!support:s")
                store.openRoom("!support:s")
                view.rootView = AnyView(RootView(store:store))
                window.setContentSize(NSSize(width:1060,height:640))
            }
            if file == "group-control.png" {
                let controls = #"""
                {"next_batch":"controls","rooms":{"join":{"!support:s":{"timeline":{"events":[
                  {"type":"com.agentteams.group_control","event_id":"$steer","sender":"@me:s","origin_server_ts":1770000520000,"content":{"version":1,"action":"steer","targets":[{"agent_id":"@reviewer:s","run_id":"check"}],"msgtype":"m.text","body":"请再核对一次权限设置。"}},
                  {"type":"com.agentteams.group_control_ack","event_id":"$accepted","sender":"@reviewer:s","origin_server_ts":1770000521000,"content":{"version":1,"request_event_id":"$steer","run_id":"check","status":"accepted"}},
                  {"type":"com.agentteams.group_control","event_id":"$late","sender":"@me:s","origin_server_ts":1770000540000,"content":{"version":1,"action":"steer","targets":[{"agent_id":"@reviewer:s","run_id":"check"}],"msgtype":"m.text","body":"也检查一下外部链接。"}},
                  {"type":"com.agentteams.group_control_ack","event_id":"$rejected","sender":"@reviewer:s","origin_server_ts":1770000542000,"content":{"version":1,"request_event_id":"$late","run_id":"check","status":"rejected","reason":"run_ended"}}
                ]}}}}}
                """#
                store.apply(try JSONDecoder().decode(SyncResponse.self,from:Data(controls.utf8)))
            }
            if file == "retry-target.png" {
                let prior = Execution(id:"check",agent:"@reviewer:s",group:true,capabilities:["group_steer"],messageRunID:"before")
                store.drafts["!support:s"] = Draft(text:"请再确认外部链接。",target:prior.agent,attempt:.supplement(prior))
                window.setContentSize(NSSize(width:800,height:540))
            }
            window.appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
            try await Task.sleep(for:.milliseconds(450))
            view.layoutSubtreeIfNeeded()
            let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds)!
            view.cacheDisplay(in:view.bounds,to:bitmap)
            try bitmap.representation(using:.png,properties:[:])!.write(to:URL(filePath:CommandLine.arguments[1]).appending(path:file))
        }
        let preferences = NSHostingView(rootView:HStack(alignment:.top,spacing:12) {
            VoicePreferences(cloud:.constant(false),language:.constant(.zh),access:.unconfigured)
                .background(Color.surface,in:RoundedRectangle(cornerRadius:12))
            VoicePreferences(cloud:.constant(true),language:.constant(.auto),access:.available)
                .background(Color.surface,in:RoundedRectangle(cornerRadius:12))
        }.padding(12).background(Color.canvas))
        window.contentView = preferences
        window.setContentSize(preferences.fittingSize)
        preferences.layoutSubtreeIfNeeded()
        let options = preferences.bitmapImageRepForCachingDisplay(in:preferences.bounds)!
        preferences.cacheDisplay(in:preferences.bounds,to:options)
        try options.representation(using:.png,properties:[:])!.write(to:URL(filePath:CommandLine.arguments[1]).appending(path:"voice-options.png"))
        var voice = VoiceSession()
        let token = voice.begin()
        voice.record(token,at:Date().addingTimeInterval(-12))
        voice.result(token,text:"请核对首批开放范围",final:false,failed:false)
        let recording = voice
        voice.stop()
        let waiting = voice
        voice.result(token,text:"",final:true,failed:true)
        var ready = waiting
        ready.result(token,text:"请核对首批开放范围，整理一份验收报告。",final:true,failed:false)
        let states = [recording,waiting,voice,ready]
        let panel = NSHostingView(rootView:VStack(spacing:14) {
            ForEach(states.indices,id:\.self) { index in
                VoicePanel(state:states[index],levels:[0.1,0.3,0.4,0.9,0.7,0.4,0.6,0.3,0.2,0.1],cancel:{},stop:{},send:{},insert:{})
                if index < states.count - 1 { Divider() }
            }
        }.padding(14).frame(width:420).background(Color.surface))
        window.contentView = panel
        window.setContentSize(panel.fittingSize)
        panel.layoutSubtreeIfNeeded()
        let voiceImage = panel.bitmapImageRepForCachingDisplay(in:panel.bounds)!
        panel.cacheDisplay(in:panel.bounds,to:voiceImage)
        try voiceImage.representation(using:.png,properties:[:])!.write(to:URL(filePath:CommandLine.arguments[1]).appending(path:"voice.png"))
        let original = store.feeds["!chat:s"]!.messages.first { $0.id == "$c" }!
        let approval = Approval(message:original,roomID:"!chat:s")!
        for (file,width,open) in [("approval",320,true),("approval-summary",620,false),("approval-details",620,true)] {
            let approvalView = DecisionCard(store:store,decision:.approval(approval),message:original,expanded:open)
            let size = NSHostingController(rootView:approvalView)
                .sizeThatFits(in:CGSize(width:width - 24,height:2000))
            precondition(size.width == min(420,CGFloat(width - 24)),"Unexpected approval width: \(size.width)")
            print("Approval \(file) · \(size.width) × \(size.height) pt")
            let card = NSHostingView(rootView:approvalView.padding(12).frame(width:CGFloat(width),alignment:.leading).background(Color.surface))
            window.contentView = card
            window.setContentSize(card.fittingSize)
            card.layoutSubtreeIfNeeded()
            let result = card.bitmapImageRepForCachingDisplay(in:card.bounds)!
            card.cacheDisplay(in:card.bounds,to:result)
            try result.representation(using:.png,properties:[:])!.write(to:URL(filePath:CommandLine.arguments[1]).appending(path:file + ".png"))
        }
        let samples = #"""
        [
          {"type":"thinking","content":"先核对发布范围，再检查知识库的访问权限。"},
          {"type":"tool_call","tool_name":"read_file","tool_call_id":"read","arguments":{"path":"客户支持/知识库/发布清单.md"},"started_at":1000,"finished_at":2400,"status":"succeeded","result":"已读取 5 条记录"},
          {"type":"tool_call","tool_name":"teamharness.task","tool_call_id":"submit","arguments":{"action":"submit","taskId":"TASK-107"},"started_at":2500,"finished_at":3300,"status":"succeeded","result":{"structuredContent":{"task":{"status":"submitted"}}}},
          {"type":"tool_call","tool_name":"web_search","tool_call_id":"search","arguments":{"query":"海外团队协作发布与权限管理流程"},"started_at":3300,"finished_at":4600,"status":"failed","result":"索引暂时不可用，稍后可重试。"},
          {"type":"tool_call","tool_name":"execute_command","tool_call_id":"check","arguments":{"command":"check-access --scope support"},"status":"waiting_approval"}
        ]
        """#
        let tools = try JSONDecoder().decode([Object].self,from:Data(samples.utf8))
        let steps = tools.enumerated().map { ToolActivity($0.element,index:$0.offset) }
        for width in [320,680] {
            let card = NSHostingView(rootView:ToolProcess(steps:steps,phase:.running,expanded:.constant(true))
                .padding(12).frame(width:CGFloat(width),alignment:.leading).background(Color.surface))
            window.contentView = card
            print("Tool process \(width) pt · \(card.fittingSize.height - 24) pt")
            if width == 680 { precondition(card.fittingSize.height <= 244) }
            window.setContentSize(card.fittingSize)
            card.layoutSubtreeIfNeeded()
            let image = card.bitmapImageRepForCachingDisplay(in:card.bounds)!
            card.cacheDisplay(in:card.bounds,to:image)
            try image.representation(using:.png,properties:[:])!.write(to:URL(filePath:CommandLine.arguments[1]).appending(path:"tools-\(width).png"))
        }
        // A jump from chat must reveal a task far outside the initial viewport.
        let board = Workspace(restore:false)
        board.signed = store.signed
        board.tasks = (1...60).map { number in
            let title = String(format:"发布检查 %02d",number)
            return ["title":.string(title),"task_id":.string("task-\(number)"),"team_id":.string("客户支持"),
                    "spec":.string("核对知识库条目，检查链接和访问权限。"),
                    "summary":.string(number <= 20 ? "" : "## 发布检查通过\n- 已确认 **15 个链接** 可访问。\n- 权限范围为 \u{60}客户支持团队\u{60}。"),
                    "status":.string(number <= 20 ? "in_progress" : "completed")]
        }
        board.openTask(board.records[41])
        board.work.query = "发布"
        let list = NSHostingView(rootView:Workbench(store:board).background(Color.surface))
        window.contentView = list
        window.setContentSize(NSSize(width:840,height:540))
        for file in ["board-jump.png","board-back.png"] {
            if file == "board-back.png" {
                board.work.boardTop = board.records[38].id
                try await Task.sleep(for:.milliseconds(350))
                board.openTask(board.records[3])
                try await Task.sleep(for:.milliseconds(350))
                precondition(board.work.task == board.records[3].id && board.work.boardTop == board.records[3].id)
                board.goBack()
            }
            try await Task.sleep(for:.milliseconds(500))
            precondition(board.work.query == "发布" && board.work.task == board.records[41].id)
            if file == "board-back.png" { precondition(board.work.boardTop == board.records[38].id) }
            list.layoutSubtreeIfNeeded()
            let image = list.bitmapImageRepForCachingDisplay(in:list.bounds)!
            list.cacheDisplay(in:list.bounds,to:image)
            try image.representation(using:.png,properties:[:])!.write(to:URL(filePath:CommandLine.arguments[1]).appending(path:file))
        }
        board.showTaskBoard()
        for width in [800,1260] {
            window.setContentSize(NSSize(width:width,height:680))
            try await Task.sleep(for:.milliseconds(350))
            list.layoutSubtreeIfNeeded()
            let image = list.bitmapImageRepForCachingDisplay(in:list.bounds)!
            list.cacheDisplay(in:list.bounds,to:image)
            try image.representation(using:.png,properties:[:])!.write(to:URL(filePath:CommandLine.arguments[1]).appending(path:"board-\(width).png"))
        }
        let signIn = NSHostingView(rootView:Login(store:Workspace(restore:false)))
        window.contentView = signIn
        for (width,height) in [(800,540),(1160,780),(1440,900)] {
            window.setContentSize(NSSize(width:width,height:height))
            signIn.layoutSubtreeIfNeeded()
            let image = signIn.bitmapImageRepForCachingDisplay(in:signIn.bounds)!
            signIn.cacheDisplay(in:signIn.bounds,to:image)
            try image.representation(using:.png,properties:[:])!.write(to:URL(filePath:CommandLine.arguments[1]).appending(path:"sign-in-\(width).png"))
        }
        window.orderOut(nil)
    }
}
