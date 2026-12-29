import Foundation
import ATCore

func checkDevelopment() throws {
    let original = CGRect(x:90,y:60,width:800,height:820)
    let screen = CGRect(x:0,y:0,width:1512,height:949)
    let wide = developmentFrame(original,within:screen)
    precondition(wide.width == 1460 && wide.height == 821 && screen.contains(wide))
    precondition(developmentFrame(wide,within:screen) == wide)
    precondition(developmentFrame(original,within:CGRect(x:0,y:0,width:1000,height:900)) == original)
    let item = WorkItemRecord(["task_id":.string("a"),"team_id":.string("dev"),"title":.string("代码"),"room_id":.string("!r:m")])
    precondition(TaskWorkspaceContext(item,detail:["workbenches":.array([])]) == nil)
    let main = WorkItemRecord(["task_id":.string("a"),"task_kind":.string("main"),"room_id":.string("!r:m")])
    precondition(TaskWorkspaceContext(main,detail:["id":.string("a")],kind:.video,manual:true) != nil)
    precondition(TaskWorkspaceContext(main,detail:["workbenches":.array([])],kind:.video,manual:true) == nil)
    precondition(TaskWorkspaceContext(item,detail:["id":.string("a")],kind:.video,manual:true) == nil)
    precondition(TaskWorkspaceContext(item,detail:["workbenches":.array([.string("ppt"),.string("video")])]) == nil)
    precondition(TaskWorkspaceContext(item,detail:["workbenches":.array([.string("development")])])?.room == "!r:m")
    precondition(TaskWorkspaceContext(item,detail:["id":.string("a")]) != nil)
    let media: Object = ["workbenches":.array([.string("ppt"),.string("video")])]
    let deck = WorkFile(source:.task(item,[:]),path:"talk.pptx",size:20)
    let movie = WorkFile(source:.task(item,[:]),path:"clip.mp4",size:20)
    let hidden = WorkFile(source:.task(item,["sensitive":.bool(true)]),path:"secret.mp4",size:20)
    let files = [deck,movie,hidden]
    precondition(TaskWorkspaceContext(item,detail:media,kind:.ppt,files:files)?.files.map(\.name) == ["talk.pptx"])
    precondition(TaskWorkspaceContext(item,detail:media,kind:.video,files:files)?.files.map(\.name) == ["clip.mp4"])
    precondition(TaskWorkspaceContext(item,detail:media,kind:.video)?.files.isEmpty == true)
    precondition(TaskWorkspaceContext(item,detail:["workbenches":.array([])],kind:.ppt,files:files) == nil)
    print("PASS · media tags, draft waiting, sensitive files and opt-out")
    let audio = WorkFile(source:.task(item,["version":.string("v2")]),path:"mix.mp3",size:20)
    let privateAudio = WorkFile(source:.task(item,["sensitive":.bool(true)]),path:"secret.wav",size:20)
    let music: Object = ["workbenches":.array([.string("music")])]
    precondition(TaskWorkspaceContext(item,detail:music,kind:.music)?.files.isEmpty == true)
    precondition(TaskWorkspaceContext(item,detail:music,kind:.music,files:files+[audio,privateAudio])?.files.map(\.name) == ["mix.mp3"])
    precondition(TaskWorkspaceContext(item,detail:["workbenches":.array([])],kind:.music,files:[audio]) == nil)
    precondition(TaskWorkspaceContext(item,detail:["id":.string("a")],kind:.music,files:[audio]) != nil)
    precondition(audio.musicMark(from:1.234,to:62) == "【改歌 00:01.234–01:02.000 · mix.mp3 · a · v2】")
    precondition(audio.musicMark(from:3,to:1) == nil && privateAudio.musicMark(from:1,to:2) == nil)
    let replay = MusicJump.parse("请调整 【改歌 00:01.234–01:02.000 · mix.mp3 · a · v2】 请用 HappyShrimp 2.0 只修改该段")!
    let oldMix = WorkFile(source:.task(item,["version":.string("v1")]),path:"mix.mp3",size:20)
    precondition(replay.resolve([oldMix,audio])?.id == audio.id)
    precondition(replay.resolve([oldMix]) == nil && replay.resolve([audio,audio]) == nil)
    precondition(replay.start == 1.234 && replay.end == 62 && replay.fits(duration:62))
    precondition(!replay.fits(duration:61) && !replay.fits(duration:.nan))
    precondition(MusicJump.parse("【改歌 00:02.000–00:02.000 · mix.mp3 · a · v2】") == nil)
    precondition(MusicJump.parse("【改歌 00:60.000–01:03.000 · mix.mp3 · a · v2】") == nil)
    precondition(MusicJump.parse("【改歌 00:00.000–00:02.000 · secret.wav · a】")?.resolve([privateAudio]) == nil)
    precondition(MusicJump.parse(audio.musicMark(from:0.025,to:1.5)!)?.resolve([audio])?.id == audio.id)
    let score = WorkItemRecord(["task_id":.string("score"),"team_id":.string("dev"),"room_id":.string("!r:m")])
    let take = WorkFile(source:.task(score,["version":.string("v1")]),path:"demo.wav",size:20)
    let dashboardMark = "【改歌 00:10.500–01:25.200 · demo.wav · score · v1】"
    precondition(take.musicMark(from:10.5,to:85.2) == dashboardMark)
    precondition(MusicJump.parse("@leader " + dashboardMark + " 调整鼓点")?.resolve([take])?.id == take.id)
    print("PASS · Dashboard music chat links, version ambiguity, privacy and duration bounds")
    print("PASS · music selection, preview privacy and Dashboard range references")
    let agents: Set<String> = ["@alice:m","@bob:m"]
    let now = Date(timeIntervalSince1970:100)
    var room = ChatRoom(id:"!r:m")
    func ingest(_ json:String) throws {
        let event = try JSONDecoder().decode(MatrixEvent.self,from:Data(json.utf8))
        room.ingestMac([event])
    }
    func edits() -> [DevelopmentEdit] { DevelopmentEdit.collect(room,agents:agents,now:now) }
    let native = #"{"org.agentteams.run":{"version":"1","run_id":"r","blocks":[{"type":"tool_call","tool_call_id":"t","tool_name":"Edit","status":"running","started_at":99000,"arguments":{"file_path":"/private/tmp/test.py","new_string":"pass"}}]}}"#
    try ingest(#"{"event_id":"$a","type":"m.room.message","sender":"@alice:m","origin_server_ts":99000,"content":\#(native)}"#)
    try ingest(#"{"event_id":"$b","type":"m.room.message","sender":"@bob:m","origin_server_ts":99000,"content":\#(native)}"#)
    try ingest(#"{"event_id":"$human","type":"m.room.message","sender":"@user:m","content":\#(native)}"#)
    precondition(edits().count == 2 && edits().allSatisfy { $0.status == "running" && $0.file.path == "test.py" })
    precondition(Set(edits().map(\.file)).count == 2)
    let finished = #"{"org.agentteams.run":{"version":"1","run_id":"r","blocks":[{"type":"tool_call","tool_call_id":"t","tool_name":"Edit","status":"succeeded","started_at":99000,"finished_at":100000,"file_activity":{"path":"test.py","branch":"feat","base_branch":"main"}}]}}"#
    for sender in ["bob","alice"] {
        try ingest(#"{"event_id":"$edit\#(sender)","type":"m.room.message","sender":"@\#(sender):m","origin_server_ts":100000,"content":{"m.relates_to":{"rel_type":"m.replace","event_id":"$a"},"m.new_content":\#(finished)}} "#)
        if sender == "bob" { precondition(edits().allSatisfy { $0.status == "running" }) }
    }
    guard let edit = edits().first else { fatalError() }
    precondition(edits().count == 2 && edit.snippet == "pass" && edit.file.branch == "feat" && edit.base == "main")
    let data = #"{"nodes":[{"taskId":"node","assignedTo":"alice","status":"completed"}],"artifacts":[{"taskId":"node","kind":"output","version":"v","artifactId":"id","name":"test.py","sensitive":false}]}"#
    func output(_ data:String) throws -> DevelopmentOutput? {
        DevelopmentOutput(edit,detail:try JSONDecoder().decode(Object.self,from:Data(data.utf8)),team:"dev")
    }
    let versions = try [data,data.replacingOccurrences(of:"false",with:"true"),data.replacingOccurrences(of:"alice",with:"bob")].compactMap(output)
    precondition(versions.count == 1 && versions[0].version == "v")
    let accepted = #"{"nodes":[{"taskId":"node","assignedTo":"alice","status":"completed"}],"acceptedResults":[{"id":"node","assignedTo":"alice","status":"completed","candidate":{"artifacts":[{"kind":"output","version":"candidate","artifactId":"id","name":"test.py"}]}}]}"#
    let early = try output(accepted)
    precondition(early?.version == "candidate")
    try ingest(#"{"event_id":"$redact","type":"m.room.redaction","sender":"@alice:m","redacts":"$a","content":{}}"#)
    precondition(edits().count == 1 && edits().first?.agent == "@bob:m")
    let shell = #"{"type":"tool_call","tool_name":"shell","tool_call_id":"s","arguments":{"command":"echo hello > guessed.txt","path":"guessed.txt"},"started_at":99999,"finished_at":100000,"status":"succeeded""#
    func command(_ id:String,_ info:String) throws {
        try ingest(#"{"event_id":"$\#(id)","type":"m.room.message","sender":"@alice:m","content":{"org.agentteams.run":{"version":"1","run_id":"\#(id)","blocks":[\#(shell)\#(info)}]}}}"#)
    }
    try command("unknown","")
    try command("bad",#","file_activity":{"path":"a/../secret"}"#)
    precondition(edits().count == 1)
    try command("shell",#","file_activity":{"path":"src/a"},"additional_files":[{"path":"src/b"}]"#)
    precondition(Set(edits().map(\.file.path)) == ["test.py","src/a","src/b"])
    try ingest(#"{"event_id":"$receipt","type":"m.room.message","sender":"@alice:m","content":{"org.agentteams.run":{"version":"1","run_id":"shell","blocks":[{"type":"tool_call","tool_name":"task","tool_call_id":"submit","arguments":{"action":"submit","taskId":"node","files":["src/a","test.py"]},"started_at":100000,"finished_at":100010,"status":"succeeded"}]}}}"#)
    let deliveries = edits().filter { $0.submission != nil }
    precondition(deliveries.count == 1 && deliveries[0].file.path == "test.py" && deliveries[0].label == "已交付")
    print("PASS · development tags, concurrent native edits, revisions, redaction, version binding and observed shell files")
}

// Opt-in against a real local deployment. No new tasks, messages or sample events.
@MainActor func checkDevelopmentRoom(_ login: LoginSession, key: String, team: String) async throws {
    let store = Workspace(restore:false)
    store.signed = login
    let session = login.account
    await store.refresh(session)
    store.apply(try await store.api.macSync(session,since:nil))
    guard let item = store.records.first(where:{ $0.team == team && $0.key == key }) else { throw APIError.invalidResponse }
    let info = try await store.api.controllerJSON(session,item.path,query:item.query)
    guard let detail = info["task"]?.object,detail.text("id") == key,detail.text("team") == team,
          detail["workbenches"]?.strings.contains("development") == true,
          let context = TaskWorkspaceContext(item,detail:detail) else { throw APIError.invalidResponse }
    store.openTask(item)
    store.openWorkspace(context)
    guard store.taskWorkspace?.room == context.room else { throw APIError.invalidResponse }
    for _ in 0..<4 {
        guard let cursor = store.room?.previousBatch,await store.older(context.room),
              store.room?.previousBatch != cursor else { break }
    }
    guard let room = store.room else { throw APIError.invalidResponse }
    let edits = DevelopmentEdit.collect(room,agents:store.agentIDs).filter { $0.submission == nil }
    let authors = Set(edits.map(\.agent))
    let outputs = Set(edits.compactMap { DevelopmentOutput($0,detail:detail,team:team) })
    guard authors.count >= 2,!outputs.isEmpty else { throw APIError.invalidResponse }
    for key in outputs.prefix(3) {
        let text = try await key.read(store.api,session:session)
        precondition(text.utf8.count <= 4096)
    }
    store.goBack()
    precondition(store.section == .work && store.work.task == item.id && store.taskWorkspace == nil)
    print("PASS · development room · \(authors.count) authors, \(edits.count) edits, \(min(3,outputs.count)) versioned reads and back navigation")
}
