import Foundation
import ATCore

@main struct Checks {
    static func main() async throws {
        if CommandLine.arguments.contains("--isolated-lifecycle") {
            do { try await checkIsolatedLifecycle() }
            catch {
                print("FAIL · isolated lifecycle · \(error.localizedDescription)")
                exit(1)
            }
            return
        }
        try await checkVoiceNavigation()
        try checkDevelopment()
        checkFilmReview()
        checkSlideReview()
        let events = #"""
        [
          {"event_id":"$a","type":"m.room.message","sender":"@bot:s","origin_server_ts":1,"content":{"body":"首段","org.agentteams.streaming":true}},
          {"event_id":"$b","type":"m.room.message","sender":"@bot:s","origin_server_ts":2,"content":{"m.relates_to":{"rel_type":"m.replace","event_id":"$a"},"m.new_content":{"body":"终稿"}}},
          {"event_id":"$c","type":"m.room.message","sender":"@other:s","origin_server_ts":3,"content":{"m.relates_to":{"rel_type":"m.replace","event_id":"$a"},"m.new_content":{"body":"伪造"}}},
          {"event_id":"$d","type":"m.room.message","sender":"@bot:s","origin_server_ts":4,"content":{"com.agentteams.execution":{"run_id":"run","status":"running","capabilities":["stop","steer"]}}}
        ]
        """#
        let decoded = try JSONDecoder().decode([MatrixEvent].self, from: Data(events.utf8))
        var room = ChatRoom(id: "!r:s")
        room.ingest([decoded[0]])
        precondition(room.messages.first?.streaming == true)
        room.ingest(decoded.reversed())
        let messages = room.messages
        precondition(messages.first?.body == "终稿" && messages.first?.streaming == false)
        precondition(room.receipt(for: messages[0]) == "$b")
        room.members = ["@me:s":"我", "@bot:s":"助手"]
        let runs = Execution.active(room, user: "@me:s", agents: ["@bot:s"])
        precondition(runs.count == 1 && runs.first?.id == "run")
        var updated = room
        let end = try JSONDecoder().decode(MatrixEvent.self,from:Data(#"{"event_id":"$e","type":"m.room.message","sender":"@bot:s","origin_server_ts":5,"content":{"com.agentteams.execution":{"run_id":"run","status":"completed","capabilities":["stop","steer"]}}}"#.utf8))
        updated.ingest([end])
        precondition(runs[0].confirmation(in:updated,user:"@me:s") == "completed" && runs[0].confirmation(in:room,user:"@me:s") == nil)
        precondition(Execution.active(updated,user:"@me:s",agents:["@bot:s"]).isEmpty)
        let image = Attachment(name:"验收.png",bytes:Data([1,2,3]))
        let payload = image.content(uri:"mxc://s/id",caption:"说明")
        precondition(payload.text("msgtype") == "m.image" && payload.text("body") == "说明" && payload.text("filename") == "验收.png")
        let batch = #"""
        {"next_batch":"s","rooms":{"join":{"!r:s":{"ephemeral":{"events":[{"type":"m.receipt","content":{"$b":{"m.read":{"@other:s":{"ts":6}}}}}]},"timeline":{"events":[
          {"event_id":"$tool","sender":"@bot:s","type":"m.room.message","content":{"body":"TASK_ASSIGNED: T-1 - 验收","org.agentteams.run":{"blocks":[{"type":"tool_call","tool_call_id":"call","status":"running"},{"type":"tool_call","tool_call_id":"call","status":"succeeded"}]}}}
        ]}}}}}
        """#
        let packet = try JSONDecoder().decode(MacSync.self,from:Data(batch.utf8))
        var state = MatrixState()
        state.apply(packet.sync)
        let notice = state.rooms["!r:s"]!.messages[0]
        precondition(notice.mentionedTask == "T-1" && notice.blocks.count == 1 && notice.blocks[0].text("status") == "succeeded")
        precondition(packet.receipts["!r:s"]?[ReaderKey(user:"@other:s",thread:nil)]?.event == "$b")
        precondition(Execution.active(room, user: "@me:s", agents: []).isEmpty)
        room.members["@other:s"] = "他人"
        precondition(Execution.active(room, user: "@me:s", agents: ["@bot:s"]).isEmpty)
        let group = Execution(id:"run",agent:"@bot:s",group:true,capabilities:["group_steer"])
        let routeGroup = group.control("steer")
        precondition(routeGroup["version"] == .number(1) && routeGroup.rows("targets").first?.text("run_id") == "run")
        precondition(group.route("AB-CD") == ["com.agentteams.group_control","agentteams_group_abcd"])
        let data: Object = ["m.relates_to":.object(["rel_type":.string("m.thread"),"event_id":.string("$root")])]
        precondition(data.thread == "$root")
        let route = try ServerAddress("https://example.com/at")
        precondition(route.url(["rooms","!r:s"]).absoluteString.hasSuffix("/at/rooms/%21r%3As"))
        precondition(Portrait(kind:"agent",name:"default").preset == "agentteams")
        precondition(Portrait(kind:"human",name:"alice").preset == "open-peeps-6")
        let presets = ["agentteams"] + (1...16).map { "animal-\($0)" } + (1...6).map { "open-peeps-\($0)" }
        for preset in presets {
            precondition(BundledPortrait.image(preset)?.isValid == true, "Missing portrait \(preset)")
        }
        precondition(Portrait.media("mxc://matrix.local:8448/abc") == ["matrix.local:8448","abc"])
        precondition(Portrait.media("https://example.com/image") == nil)
        precondition(Portrait.media("mxc://matrix.local/..") == nil)
        precondition(Portrait.media("mxc://matrix.local/abc/xyz") == nil)
        let agent: Object = ["name":.string("default"),"matrixUserID":.string("@bot:s")]
        precondition(Portrait.member("@bot:s",in:room,agents:[agent],user:"@me:s",account:"me").name == "default")
        precondition(Portrait.member("@bot:elsewhere",in:room,agents:[agent],user:"@me:s",account:"me").kind == nil)
        print("PASS · streaming edits, sender validation, receipts, controls, thread and prefix")
        let env = ProcessInfo.processInfo.environment
        if env["AT_TEST_VAULT"] == "1" {
            let vault = SessionVault()
            let original = LoginSession(account:AccountSession(matrix:route,controller:route,accessToken:"test",userID:"@sample:s"),cookie:"test")
            try vault.save(original)
            do {
                let restored = try vault.load()
                guard restored?.account.id == original.account.id,restored?.cookie == original.cookie else { throw APIError.invalidResponse }
            } catch {
                try? vault.clear()
                throw error
            }
            try vault.clear()
            let cleared = try vault.load()
            precondition(cleared == nil)
            print("PASS · isolated test Keychain item persisted, restored and cleared")
        }
        try await checkWorkspace()
        try await checkTeamAccess()
        try await checkGroupControls()
        try await checkHistory()
        try await checkReadingPosition()
        try checkChatHeading()
        checkToolLayout()
        try checkFeed()
        try checkTools()
        try await checkOfficePreview()
        try checkAssignments()
        try checkReads()
        try checkProjects()
        try await checkFiles()
        try checkPortraits()
        try await checkLifecycle()
        try checkReview()
        checkComposerReturn()
        checkVoiceDrafts()
        try await checkDashboardSpeech()
        #if compiler(>=6.2)
        if #available(macOS 26.0,*),let path = ProcessInfo.processInfo.environment["AT_TEST_SPEECH"] {
            try await checkLocalSpeech(path)
        }
        if #available(macOS 26.0,*),let path = env["AT_TEST_NAVIGATION_AUDIO"] {
            try await checkNavigationAudio(path)
        }
        #endif
        try await checkMediaDrafts()
        let task = WorkItemRecord(["task_id":.string("a"),"team_id":.string("x"),"status":.string("submitted")])
        let other = WorkItemRecord(["task_id":.string("a"),"team_id":.string("y")])
        precondition(task.stage == "待验收" && task.id != other.id && !task.related(other))
        precondition(WorkFile.safePath("docs/../hidden") == nil && WorkFile.safePath("/root") == nil)
        precondition(WorkFile.safePath("项目/验收.pdf") == ["项目","验收.pdf"])
        guard let base = env["AT_TEST_LOCAL"], let name = env["AT_TEST_USER"], let password = env["AT_TEST_PASSWORD"] else { return }
        let api = APIClient()
        let server = try ServerAddress(base)
        precondition(server.base.host == "127.0.0.1")
        if let key = env["AT_TEST_DEVELOPMENT_TASK"],let team = env["AT_TEST_DEVELOPMENT_TEAM"] {
            let login = try await Dashboard.login(server,user:name,password:password)
            do { try await checkDevelopmentRoom(login,key:key,team:team) }
            catch { await Dashboard.logout(login); throw error }
            await Dashboard.logout(login)
            return
        }
        if env["AT_TEST_SPEECH_RECOVERY"] == "1" {
            try await checkSpeechRecovery(server:server,user:name,password:password)
            return
        }
        if env["AT_TEST_SPEECH_ACCESS"] == "1" {
            let signed = try await Dashboard.login(server,user:name,password:password)
            do {
                let me = try await api.me(signed.account)
                let result = await DashboardSpeech(signed:signed,level:me.permissionLevel).access()
                print("Dashboard speech access · \(result) · no audio uploaded")
            } catch {
                await Dashboard.logout(signed)
                throw error
            }
            await Dashboard.logout(signed)
            return
        }
        let s = try await api.macLogin(matrix: server, controller: server, user: name, password: password)
        do {
            if env["AT_TEST_AVATARS"] == "1" || env["AT_TEST_PERSONAL_COPY"] == "1" || env["AT_TEST_SHARED_FILES"] == "1" {
                let signed = try await Dashboard.login(server,user:name,password:password)
                do {
                    let me = try await api.me(signed.account)
                    precondition(signed.cookie != nil)
                    precondition(signed.account.userID == s.userID)
                    let workers = try await api.list(signed.account,"workers")
                    let groups = try await api.list(signed.account,"teams")
                    if let team = groups.first {
                        let files = try await Dashboard.folder(signed,team:team.text("name"),prefix:"",title:team.text("teamName"))
                        print("PASS · team directory: \(files.count) entries")
                    }
                    if env["AT_TEST_PERSONAL_COPY"] == "1" {
                        try await checkPersonalCopy(api,login:signed,reader:s,owner:me.name)
                    }
                    if env["AT_TEST_SHARED_FILES"] == "1" {
                        try await checkSharedFiles(api,login:signed,teams:groups,owner:me.name)
                    }
                    let portraits = [Portrait(kind:"human",name:me.name),Portrait(kind:"agent",name:"default")]
                        + workers.map { Portrait(kind:"agent",name:$0.text("name")) }
                    let avatarStore = Workspace(restore:false)
                    avatarStore.signed = signed
                    avatarStore.profile = me
                    for portrait in portraits {
                        let bytes = try await Dashboard.avatar(portrait,session:signed.account,cookie:signed.cookie)
                        guard let image = Portrait.thumbnail(bytes) else { throw APIError.invalidResponse }
                        if env["AT_TEST_AVATARS"] == "1" {
                            let key = portrait.kind == "human" ? avatarStore.accountPortrait : portrait
                            try await checkAvatarView(avatarStore,key:key,image:image)
                            if key.useOwnProfile { try await checkAvatarView(avatarStore,key:key,image:image,size:24) }
                        }
                    }
                    print("PASS · \(portraits.count) authenticated Dashboard avatars decoded" + (env["AT_TEST_AVATARS"] == "1" ? " and rendered" : ""))
                } catch {
                    await Dashboard.logout(signed)
                    throw error
                }
                await Dashboard.logout(signed)
            }
            let batch = try await api.macSync(s, since:nil)
            let initial = batch.sync
            var state = MatrixState()
            state.apply(initial)
            let teams = try await api.list(s, "teams")
            let tasks = try await api.list(s, "tasks")
            let projectData = try await api.projectTasks(s)
            let board = ProjectTasks.merge(index:tasks,workflows:projectData.rows).map(WorkItemRecord.init)
            let graphs = board.filter(\.main).map { TaskGraph($0,records:board) }
            precondition(Set(board.map(\.id)).count == board.count)
            print("PASS · \(projectData.rows.count) workflow entries, \(projectData.unavailable) unavailable, \(graphs.count) main graphs, \(graphs.reduce(0) { $0 + $1.edges.count }) dependency edges, \(graphs.reduce(0) { $0 + $1.unresolved.count }) unresolved")
            let assistants = try await api.list(s, "managers")
            let access = Workspace(restore:false,api:api)
            access.signed = LoginSession(account:s,cookie:nil)
            access.profile = try await api.me(s)
            access.teams = teams
            access.managers = assistants
            access.apply(initial)
            let privateRooms = teams.filter { !$0.text("leaderDMRoomID").isEmpty }
            for team in privateRooms {
                let id = team.text("leaderDMRoomID")
                let admin = team["admin"]?.object
                let owner = admin?.text("matrixUserId") ?? ""
                let eligible = owner.isEmpty ? admin?.text("name") == access.profile?.name : owner == s.userID
                let conversation = access.conversations.first { $0.id == id }
                precondition((conversation != nil) == (eligible && state.rooms[id] != nil))
                precondition(conversation?.assistant != false)
            }
            print("PASS · \(privateRooms.count) team assistant rooms checked against signed-in admin identity and Matrix membership")
            var verifiedReminders = 0
            let reminderRooms = assistants.map { ($0.text("roomID"),ReminderScope.manager($0.text("name"))) }
                + teams.map { ($0.text("leaderDMRoomID"),ReminderScope.team($0.text("name"))) }
            for (id,scope) in reminderRooms where !id.isEmpty && state.rooms[id] != nil {
                do {
                    _ = try await api.reminders(s,scope:scope,room:id)
                    verifiedReminders += 1
                } catch APIError.http(403,_) { continue }
            }
            print("PASS · \(verifiedReminders) read-only reminder contexts matched room, recipient and interval")
            let workers = try await api.list(s,"workers")
            let agents = Set((assistants + workers).compactMap { $0["matrixUserID"]?.string })
            var history = MatrixState()
            if ["AT_TEST_ASSIGNMENTS","AT_TEST_CONTROLS","AT_TEST_DELIVERIES","AT_TEST_DECISIONS"].contains(where:{ env[$0] == "1" }) {
                let filter = #"{"room":{"timeline":{"limit":100},"state":{"lazy_load_members":true}},"presence":{"types":[]}}"#
                let batch = try await api.request(SyncResponse.self,server:s.matrix,path:["_matrix","client","v3","sync"],
                    token:s.accessToken,query:["timeout":"0","filter":filter])
                history.apply(batch)
            }
            if env["AT_TEST_DECISIONS"] == "1" {
                access.workers = workers
                checkDecisionHistory(access,history:history)
            }
            if env["AT_TEST_DELIVERIES"] == "1" {
                access.workers = workers
                access.tasks = board.map(\.raw)
                let login = LoginSession(account:s,cookie:nil)
                var linked = 0, fallback = 0, compared = 0
                for room in history.rooms.values {
                    for entry in RoomFeed(room,agents:agents).bubbles {
                        let message = entry.message
                        guard message.taskArtifact != nil,let media = message.media,
                              let file = access.chatFile(message,in:room.id) else { continue }
                        guard let task = file.task else {
                            precondition(file.id == media.id)
                            if fallback == 0, file.size > 0, file.size < 2_000_000 {
                                let bytes = try await file.read(login,limit:2_000_000)
                                precondition(bytes.count == file.size)
                            }
                            fallback += 1
                            continue
                        }
                        precondition(task.room == room.id || task.sourceRoom == room.id)
                        linked += 1
                        if compared < 3, file.size > 0, file.size < 2_000_000 {
                            let bytes = try await file.read(login,limit:2_000_000)
                            guard try await media.read(login,limit:2_000_000) == bytes else { throw APIError.invalidResponse }
                            compared += 1
                        }
                    }
                }
                print("Local deliveries · \(linked) linked, \(fallback) Matrix fallback, \(compared) matched byte for byte")
            }
            if env["AT_TEST_CONTROLS"] == "1" {
                var direct = 0,group = 0,stops = 0
                for var room in history.rooms.values {
                    let events = room.events.values.filter { $0.content["com.agentteams.execution"] != nil }
                    guard !events.isEmpty else { continue }
                    room.ingestMac(try await api.roomState(s,room:room.id))
                    for event in events {
                        guard let id = event.event_id,let data = event.content["com.agentteams.execution"]?.object,
                              data.text("status") == "running" else { continue }
                        var start = room
                        start.events = [id:event]
                        guard let run = Execution.active(start,user:s.userID,agents:agents).first,
                              let status = run.confirmation(in:room,user:s.userID) else { continue }
                        precondition(!Execution.active(room,user:s.userID,agents:agents).contains(where:run.matches))
                        if run.group { group += 1 } else { direct += 1 }
                        if status == "stopped" { stops += 1 }
                    }
                }
                print("Local execution replay · \(direct) direct and \(group) group start/end pairs including \(stops) stops")
            }
            if env["AT_TEST_ASSIGNMENTS"] == "1" {
                access.workers = workers
                access.tasks = board.map(\.raw)
                var linked = 0,waiting = 0
                for room in history.rooms.values {
                    let feed = RoomFeed(room,agents:agents)
                    for entry in feed.bubbles where agents.contains(entry.message.sender) && entry.message.assignment != nil {
                        guard let task = access.linkedTask(entry.message,in:room.id) else { waiting += 1; continue }
                        precondition(task.room == room.id || task.sourceRoom == room.id)
                        access.openTask(task)
                        precondition(access.work.task == task.id)
                        linked += 1
                    }
                }
                print("Local assignment sample · \(linked) linked to exact tasks, \(waiting) awaiting matching records")
            }
            let feeds = state.rooms.values.map { RoomFeed($0,agents:agents) }
            let previewCount = feeds.reduce(0) { $0 + $1.messages.filter(\.answerPreview).count }
            let livePreviews = feeds.reduce(0) { $0 + $1.bubbles.filter { $0.message.answerPreview && $0.streaming }.count }
            let replacements = feeds.reduce(0) { $0 + $1.bubbles.filter { $0.id != $0.message.id && !$0.message.answerPreview }.count }
            precondition(feeds.allSatisfy { feed in
                !feed.process.values.joined().contains { $0.text("type") == "error" && $0.text("kind") == "quiet" }
            })
            print("PASS · \(previewCount) preview events, \(replacements) durable replies in preview slots, \(livePreviews) live previews")
            guard feeds.allSatisfy({ f in Set(f.messages.map(\.id)).count == f.messages.count }) else { throw APIError.invalidResponse }
            print("PASS · live feed: \(feeds.reduce(0) { $0 + $1.messages.count }) unique roots, \(feeds.reduce(0) { $0 + $1.process.count }) process groups, \(feeds.reduce(0) { $0 + $1.missing.count }) missing roots")
            let client = Workspace(restore:false,api:api)
            if env["AT_TEST_RECOVERY"] == "1" {
                // An invalid prior token exercises the real 401 without logging out
                // a live device or requesting a second password login.
                let trial = AccountSession(matrix:server,controller:server,accessToken:"expired-test-session",userID:s.userID)
                client.signed = LoginSession(account:trial,cookie:nil)
                client.apply(initial)
                client.managers = assistants
                client.tasks = tasks
                guard let room = client.conversations.first,let task = client.records.first else { throw APIError.invalidResponse }
                client.openRoom(room.id)
                client.drafts[room.id] = Draft(text:"过期后仍需我确认")
                client.openTask(task)
                client.work.tab = "事件"
                await client.perform { invalid in _ = try await api.macSync(invalid,since:nil) }
                precondition(client.session == nil && client.matrix.rooms.isEmpty && client.drafts.isEmpty)
                client.signed = LoginSession(account:s,cookie:nil)
                client.apply(initial)
                await client.refresh(s)
                precondition(client.work.task == task.id && client.section == .work && client.work.tab == "事件")
                precondition(client.drafts[room.id]?.text == "过期后仍需我确认" && client.queues.isEmpty)
                print("PASS · isolated local Matrix 401, restored task, tab and unsent draft after same-account authentication")
            }
            client.signed = LoginSession(account:s,cookie:nil)
            client.managers = assistants
            client.workers = workers
            client.apply(initial)
            client.receipts = batch.receipts
            client.markers = batch.markers
            if try await api.me(s).isControllerAdmin { client.humans = try await api.list(s,"humans") }
            var messagesWithAudience = 0, readers = 0, relations = 0
            for (id,feed) in client.feeds {
                guard var room = client.matrix.rooms[id] else { continue }
                for item in feed.messages where item.sender == s.userID && room.events[item.id]?.content["com.agentteams.read_audience"] != nil {
                    messagesWithAudience += 1
                    let events = try await api.sessionReceipts(s,room:id,target:feed.latestID[item.id] ?? item.id)
                    relations += events.count
                    room.ingestMac(events)
                    let list = RoomFeed(room,agents:agents).readers(item,in:room,positions:batch.receipts[id] ?? [:],
                                                                  agents:agents,humans:client.humanIDs)
                    precondition(Set(list.map(\.id)).count == list.count && !list.contains { $0.id == s.userID })
                    readers += list.count
                }
            }
            print("PASS · \(batch.markers.count) room markers, \(messagesWithAudience) audience snapshots, \(relations) session receipts, \(readers) reader entries")
            let isolatedEdits = client.feeds.filter { !$0.value.missing.isEmpty }
            for id in isolatedEdits.keys { await client.loadState(id) }
            let unrecovered = client.feeds.values.reduce(0) { $0 + $1.missing.count }
            print("Live history · \(isolatedEdits.count) rooms with orphan edits, \(unrecovered) unresolved roots after hydration")
            let archived = try await api.controllerJSON(s,["task-rooms","archived"]).rows("rooms")
            var inspected = 0
            for room in Set(board.filter(\.main).map(\.room)) where room.hasPrefix("!") {
                let state = try await api.controllerJSON(s,["task-rooms",room,"archive"])
                guard state["is_task_room"] == .bool(true) else { continue }
                if state["archived"] != .bool(true) {
                    precondition(!RoomOperation.delete.allowed(state,room:room,records:board))
                }
                inspected += 1
            }
            print("PASS · read-only task room permissions: \(inspected) task rooms, \(archived.count) archived rooms")
            let cancelled = board.filter { $0.main && $0.stage == "已取消" }
            var retained = 0
            for item in cancelled {
                let info = try await api.controllerJSON(s,item.path,query:item.query)
                guard let detail = info["task"]?.object,detail.text("id") == item.key,detail.text("team") == item.team,
                      detail.text("status") == "cancelled" else { throw APIError.invalidResponse }
                let progress = AssignmentProgress(task:item,records:board,complete:false)
                precondition(progress.current == nil && !progress.awaitingReview)
                retained += board.filter { $0.group == item.group && $0.parent == item.key && ["受阻","需修订"].contains($0.stage) }.count
                if let stamp = detail["cancellation"]?.object?["cancelledAt"]?.string {
                    precondition(!stamp.isEmpty && item.endTime(detail:detail,meta:[:]) == stamp)
                }
            }
            print("Local cancellation · \(cancelled.count) confirmed, \(retained) blocked or revision records retained without prompting next steps")
            if let main = tasks.map(WorkItemRecord.init).first(where:{$0.main}) {
                let info = try await api.controllerJSON(s,main.path,query:main.query)
                let meta = try await api.controllerJSON(s,main.path + ["meta"],query:main.query)
                guard info["task"]?.object?.text("id") == main.key, meta.text("task_id") == main.key else { throw APIError.invalidResponse }
                print("PASS · task detail, \(meta.rows("history").count) events")
                do {
                    let trace = try await api.controllerJSON(s,main.tracePath,query:main.query)
                    print("PASS · \(trace.rows("traces").count) traces")
                } catch APIError.http(503,let reason) { print("UNAVAILABLE · Trace: \(reason)") }
            }
            let login = LoginSession(account:s,cookie:nil)
            if env["AT_TEST_IMAGES"] == "1" {
                let files = feeds.flatMap(\.bubbles).compactMap { $0.message.media }.filter { $0.imageMessage }
                var decoded = 0
                for file in files.prefix(10) {
                    if let image = await access.thumbnail(file) {
                        precondition(image.width <= 600 && image.height <= 600)
                        decoded += 1
                    }
                }
                print("Local image history · \(decoded) of \(min(files.count,10)) Matrix thumbnails decoded")
            }
            let me = try await api.me(s)
            let personal = try await api.personalFiles(s,owner:me.name)
            print("PASS · personal directory: \(personal.count) entries")
            for task in tasks.map(WorkItemRecord.init) {
                if let file = try await api.outputs(s,task:task).first, file.size < 4_000_000 {
                    let data = try await file.read(login)
                    precondition(data.count == file.size)
                    let location = try await Dashboard.download(file.request(login))
                    defer { try? FileManager.default.removeItem(at:location) }
                    let downloaded = try Data(contentsOf:location)
                    guard downloaded == data else { throw APIError.invalidResponse }
                    print("PASS · versioned task file download: \(data.count) bytes")
                    break
                }
            }
            print("PASS · local sign-in and sync: \(state.rooms.count) rooms, \(teams.count) teams, \(tasks.count) tasks, \(assistants.count) managers")
            precondition(state.nextBatch != nil)
            if let id = state.rooms.keys.first {
                do {
                    let results = try await api.search(s,room:id,term:"任务")
                    print("PASS · room-scoped search: \(results.count) matches")
                } catch APIError.http(404,_) { print("UNAVAILABLE · server search") }
            }
            if env["AT_TEST_SELF_ROOM"] == "1" {
                try await checkSelfRoom(api, s)
            }
        } catch {
            try? await api.logout(s)
            throw error
        }
        try await api.logout(s)
    }

    @MainActor static func checkPersonalCopy(_ api:APIClient,login:LoginSession,reader:AccountSession,owner:String) async throws {
        let file = WorkFile(source:.media("mxc://s/test"),path:"Mac自测.gif",size:samplePhoto.count)
        let target = try file.copyTarget(owner:owner,team:"",prefix:UUID().uuidString)
        let before = try await api.personalFiles(reader,owner:owner)
        guard !before.contains(where:{ $0.id == target.id }) else { throw APIError.invalidResponse }
        let progress = Progress(totalUnitCount:Int64(samplePhoto.count))
        let saved = try await target.uploadCopy(samplePhoto,login:login,progress:progress)
        let listed = try await api.personalFiles(reader,owner:owner)
        guard saved.id == target.id,let found = listed.first(where:{ $0.id == target.id }),
              found.displayName == file.name,found.size == samplePhoto.count,
              try await found.read(LoginSession(account:reader,cookie:nil)) == samplePhoto else { throw APIError.invalidResponse }
        let store = Workspace(restore:false)
        store.signed = login
        store.profile = try await api.me(login.account)
        store.showCopy(saved)
        let visible = store.work.files.rows(listed).contains { $0.id == saved.id }
        // Move only this invocation's generated, byte-verified sample to the personal recycle bin.
        guard let url = try target.request(login).url else { throw APIError.invalidResponse }
        _ = try await Dashboard.fetch(url,token:login.account.accessToken,method:"DELETE")
        let after = try await api.personalFiles(reader,owner:owner)
        guard !after.contains(where:{ $0.id == target.id }),visible,store.work.files.selected == saved.id,
              progress.isFinished else { throw APIError.invalidResponse }
        print("PASS · personal copy upload progress, other-session listing, byte verification, selection and recycle bin")
    }

    @MainActor static func checkSharedFiles(_ api:APIClient,login:LoginSession,teams:[Object],owner:String) async throws {
        let batch = try await api.macSync(login.account,since:nil)
        var state = MatrixState()
        state.apply(batch.sync)
        let photos = state.rooms.values.flatMap { RoomFeed($0,agents:[]).bubbles }.compactMap { $0.message.media }
            .filter { $0.imageMessage && $0.size > 0 && $0.size < 1_000_000 }
        let personal = try await api.personalFiles(login.account,owner:owner)
        var checked = 0,matched = 0
        for team in teams {
            let folder = try await Dashboard.folder(login,team:team.text("name"),prefix:"聊天附件/",title:team.text("teamName"))
            for entry in folder.prefix(10) where !entry.directory {
                guard let image = photos.first(where:{ $0.size == entry.size && $0.name == entry.displayName }) else { continue }
                let bytes = try await image.read(login,limit:1_000_000)
                guard try await entry.read(login,limit:1_000_000) == bytes else { continue }
                checked += 1
                for copy in personal where copy.size == entry.size && copy.name.hasSuffix("-" + entry.displayName) {
                    if try await copy.read(login,limit:1_000_000) == bytes { matched += 1; break }
                }
            }
        }
        print("Local image copies · \(checked) team copies identical to Matrix originals, \(matched) also identical in personal files")
    }

    @MainActor static func checkSelfRoom(_ api: APIClient, _ s: AccountSession) async throws {
        let room = try await api.matrixJSON(s,["createRoom"],method:"POST",body:[
            "preset":.string("private_chat"),"visibility":.string("private"),"name":.string("Mac 客户端自测")
        ])
        guard let id = room["room_id"]?.string else { throw APIError.invalidResponse }
        let path = ["rooms",id]
        do {
            let members = try await api.matrixJSON(s,path + ["joined_members"])
            guard let joined = members["joined"]?.object, joined.count == 1, joined[s.userID] != nil else { throw APIError.invalidResponse }
            let first = try await api.send(s,room:id,body:"初稿",transactionID:UUID().uuidString)
            var state = MatrixState()
            let initial = try await api.sync(s,since:nil)
            state.apply(initial)
            var edits: [String] = []
            for body in ["补充中","最终回复"] {
                let edit = try await api.send(s,room:id,body:"* "+body,transactionID:UUID().uuidString,extra:[
                    "m.relates_to":.object(["rel_type":.string("m.replace"),"event_id":.string(first)]),
                    "m.new_content":.object(["msgtype":.string("m.text"),"body":.string(body)])
                ])
                for _ in 0..<4 {
                    state.apply(try await api.sync(s,since:state.nextBatch))
                    if state.rooms[id]?.events[edit] != nil { break }
                }
                guard let current = state.rooms[id], current.messages.count == 1,
                      let row = current.messages.first, row.id == first, row.body == body,
                      current.receipt(for:row) == edit else { throw APIError.invalidResponse }
                let feed = RoomFeed(current,agents:[])
                guard feed.messages.count == 1,feed.messages.first?.body == body,feed.receipt == edit else { throw APIError.invalidResponse }
                try await api.markRead(s,room:id,event:edit)
                edits.append(edit)
            }
            if ProcessInfo.processInfo.environment["AT_TEST_BACKFILL"] == "1" {
                let login = LoginSession(account:s,cookie:nil)
                let resumed = Workspace(restore:false,api:api)
                resumed.signed = login
                resumed.apply(initial)
                resumed.reading[id] = ["":ReadingSpot(id:first)]
                resumed.drafts[id] = Draft(text:"保留草稿")
                let filter = #"{"room":{"timeline":{"limit":1,"types":["m.room.message"]}},"presence":{"types":[]}}"#
                let limited = try await api.request(SyncResponse.self,server:s.matrix,path:["_matrix","client","v3","sync"],
                    token:s.accessToken,query:["timeout":"0","since":initial.next_batch,"filter":filter])
                resumed.apply(limited)
                guard resumed.missingHistory(id),resumed.matrix.rooms[id]?.events[edits[0]] == nil,
                      resumed.matrix.rooms[id]?.events[edits[1]] != nil else {
                    print("UNAVAILABLE · server did not return a one-event limited sync")
                    throw APIError.invalidResponse
                }
                await resumed.loadState(id)
                guard !resumed.missingHistory(id),resumed.hydrated.contains(id),
                      resumed.matrix.rooms[id]?.events[edits[0]] != nil,resumed.feeds[id]?.bubbles.count == 1,
                      resumed.feeds[id]?.bubbles.first?.text == "最终回复",resumed.feeds[id]?.receipt == edits[1],
                      resumed.reading[id]?[""]?.id == first,resumed.drafts[id]?.text == "保留草稿" else { throw APIError.invalidResponse }
                print("PASS · real limited sync, backfilled skipped edit and retained final bubble, read anchor and draft")
            }
            if ProcessInfo.processInfo.environment["AT_TEST_SELF_MEDIA"] == "1" {
                let store = Workspace(restore:false,api:api)
                let login = LoginSession(account:s,cookie:nil)
                store.signed = login
                store.matrix = state
                let attachment = try Attachment.image(samplePhoto)
                store.drafts[id] = Draft(file:attachment,text:"自测配图")
                await store.send(id)
                guard store.drafts[id]?.file == nil,store.drafts[id]?.attempt == nil else { throw APIError.invalidResponse }
                let batch = try await api.macSync(s,since:nil)
                var history = MatrixState()
                history.apply(batch.sync)
                guard let messages = history.rooms[id]?.messages,messages.count == 2,
                      messages.first?.body == "最终回复",let photo = messages.last,photo.body == "自测配图",
                      photo.content.text("msgtype") == "m.image",let media = photo.media,media.name == attachment.name,
                      media.size == samplePhoto.count,try await media.read(login) == samplePhoto else { throw APIError.invalidResponse }
                print("PASS · isolated image, caption, filename, size and exact media bytes after fresh sync")
            }
        } catch {
            try? await api.rejectInvite(s,room:id)
            _ = try? await api.matrixJSON(s,path+["forget"],method:"POST",body:[:])
            throw error
        }
        try await api.rejectInvite(s,room:id)
        _ = try await api.matrixJSON(s,path+["forget"],method:"POST",body:[:])
        print("PASS · isolated Matrix send, two replacements, read receipts, leave and forget")
    }
}
