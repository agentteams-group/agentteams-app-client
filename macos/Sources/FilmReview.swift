import SwiftUI
import AVKit
import ATCore

private struct FilmSurface: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context:Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.player = player
        return view
    }
    func updateNSView(_ view:AVPlayerView,context:Context) {
        if view.player !== player { view.player = player }
    }
}

private struct FilmFramesKey: Equatable {
    let url: URL?
    let shots: [FilmShot]
}

struct FilmReview: View {
    let store: Workspace
    let room: String
    let files: [WorkFile]
    let preferred: WorkFile?
    let layout: FilmLayout
    let jump: FilmJump?
    let loading, failed: Bool
    let refresh: () -> Void
    let sources: [WorkFile]
    @State private var selection: String?
    @State private var player: AVPlayer?
    @State private var local: FileDownload?
    @State private var elapsed = 0.0
    @State private var duration = 0.0
    @State private var playing = false
    @State private var ratio = 16.0/9
    @State private var plan: [FilmShot] = []
    @State private var thumbs: [String:CGImage] = [:]
    @State private var poster: CGImage?
    @State private var mark: FilmPoint?
    @State private var error: String?
    @State private var fileSheet: WorkFile?
    @State private var handled: UUID?
    @State private var following = true
    @State private var interval: ClosedRange<Double>?

    private var selected: WorkFile? { files.first { $0.id == selection } ?? preferred }
    private var draft: WorkFile? {
        let drafts = files.filter { file in
            guard case .task(let task,let entry) = file.source else { return false }
            return entry.text("kind") == "intermediate" && task.stage == "进行中" && file.path.hasPrefix("preview/")
        }
        return drafts.first { $0.path == selected?.path } ?? (drafts.count == 1 ? drafts.first : nil)
    }
    private var active: WorkFile? { following ? draft ?? selected : selected }
    private var script: WorkFile? { sources.first { $0.type == "md" } }
    private var locator: WorkFile? {
        guard following,let draft,case .task(let node,_) = draft.source else { return nil }
        return sources.first {
            guard case .task(let item,_) = $0.source else { return false }
            return item.id == node.id && $0.path == "preview/current.json"
        }
    }
    private var shots: [FilmShot] { FilmShot.segments(duration,plan:plan) }
    private var current: FilmShot? { shots.first { elapsed < $0.end } ?? shots.last }
    private var showPlan: Bool { !plan.isEmpty && (active == nil || plan.contains { $0.id == active?.clipID }) }
    private var scenes: [FilmShot] { showPlan ? plan : shots }
    private var versions: [WorkFile] { files.filter { $0.path == active?.path } }

    var body: some View {
        HStack(spacing:0) {
            if layout == .list {
                VStack(alignment:.leading,spacing:0) {
                    HStack {
                        Text(showPlan || scenes.first?.id.hasPrefix("S") == true ? "分镜列表" : "时间片段").bold()
                        Spacer()
                        if let last = scenes.last {
                            Text("\(scenes.count) 段 · \(last.end.formatted(.number.precision(.fractionLength(0...1)))) 秒")
                                .foregroundStyle(Color.muted).font(.caption)
                        }
                    }.padding(16).frame(height:60)
                    if scenes.isEmpty { Text("暂无分镜").foregroundStyle(Color.muted).padding() }
                    GeometryReader { area in
                        ScrollView {
                            LazyVStack(spacing:4) { shotButtons }.frame(minHeight:area.size.height)
                        }.padding(.horizontal,10)
                    }
                }.frame(width:225)
                Divider()
            }
            VStack(spacing:0) {
                toolbar
                if let error {
                    ContentUnavailableView(error,systemImage:"film")
                } else if active == nil {
                    ContentUnavailableView(loading ? "读取任务文件中" : "等待视频交付",systemImage:"film",
                                           description:Text("可以先在任务群聊中查看制作进度。"))
                } else if let player {
                    screen(player)
                    controls(player)
                    if layout == .timeline {
                        ScrollView(.horizontal) { HStack(spacing:8) { shotButtons } }.padding(.horizontal,12)
                    }
                    HStack {
                        if let interval {
                            Text("本次更新  \(FilmPoint.clock(interval.lowerBound)) – \(FilmPoint.clock(interval.upperBound))")
                                .foregroundStyle(Color.running)
                        }
                        Text("静音预览　点击画面标记位置").foregroundStyle(Color.muted)
                        Spacer()
                    }.font(.caption).padding([.horizontal,.bottom],18)
                } else { ProgressView("正在加载视频…").frame(maxWidth:.infinity,maxHeight:.infinity) }
                if failed { Text("部分文件读取失败，请刷新重试。").foregroundStyle(Color.danger) }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
        }
        .sheet(item:$fileSheet) { FilePreview(store:store,file:$0) }
        .task(id:script?.id) {
            plan = []
            if let script, let login = store.signed, let bytes = try? await script.read(login,limit:128*1024), !Task.isCancelled {
                plan = FilmShot.plan(String(decoding:bytes,as:UTF8.self))
            }
        }
        .task(id:active?.id) { await load() }
        .task(id:[locator?.id,active?.id,local?.url.path]) { await followPosition() }
        .task(id:FilmFramesKey(url:local?.url,shots:shots)) { await thumbnails() }
        .task(id:playing) {
            guard playing,let player else { return }
            while !Task.isCancelled {
                let value = player.currentTime().seconds
                if value.isFinite { elapsed = value }
                if player.status == .failed { error = "视频播放失败，请选择其他版本"; playing = false; return }
                if player.rate == 0 && player.timeControlStatus == .paused { playing = false; return }
                try? await Task.sleep(for:.milliseconds(100))
            }
        }
        .onChange(of:jump?.id,initial:true) { handleJump() }
        .onChange(of:loading) { handleJump() }
        .onChange(of:elapsed.rounded(.down),initial:true) {
            if elapsed.isFinite { store.speechFocus = (room, "视频 第\(Int(elapsed))秒") }
        }
        .onDisappear {
            player?.pause(); playing = false
            if store.speechFocus?.room == room { store.speechFocus = nil }
        }
    }

    private var toolbar: some View {
        HStack {
            let shot = plan.first { $0.id == active?.clipID } ?? current
            Text(shot.map { ($0.id.hasPrefix("S") ? $0.id+"  " : "") + $0.title } ?? "视频预览").bold().lineLimit(1)
            Spacer()
            if draft != nil {
                Button(following ? "跟随更新中" : "跟随最新稿") {
                    selection = active?.id; mark = nil; following.toggle()
                }.buttonStyle(.link)
            }
            if versions.count > 1, let i = versions.firstIndex(where:{ $0.id == active?.id }) {
                Button(i == versions.count-1 ? "对照初剪" : "对照修订版") {
                    select(versions[(i+1)%versions.count],at:elapsed)
                }.buttonStyle(.link)
            }
            if let active {
                Picker("视频产物及版本",selection:Binding(get:{ active.id },set:{ id in
                    if let file = files.first(where:{ $0.id == id }) { select(file,at:elapsed) }
                })) {
                    ForEach(files) { file in
                        if case .task(let item,let entry) = file.source {
                            Text(file.name + " · " + String(entry.text("version").prefix(7)) + " · " + item.title).tag(file.id)
                        }
                    }
                }.labelsHidden().frame(maxWidth:240)
                Button { player?.pause(); fileSheet = active } label: { Image(systemName:"ellipsis.circle") }
                    .help("文件操作")
            }
            Button(action:refresh) { Image(systemName:"arrow.clockwise") }.disabled(loading).help("刷新任务文件")
        }.buttonStyle(.plain).padding(.horizontal,18).frame(height:60)
    }

    private var shotButtons: some View {
        ForEach(scenes) { shot in
            let clip = files.first { $0.clipID == shot.id }
            let chosen = showPlan ? active?.clipID == shot.id : current?.id == shot.id
            Button {
                if showPlan, let clip { select(clip,at:0) }
                else { seek(shot.start) }
            } label: {
                let horizontal = layout == .timeline
                let stack = horizontal ? AnyLayout(VStackLayout(alignment:.leading,spacing:4)) : AnyLayout(HStackLayout(spacing:10))
                stack {
                    if !showPlan {
                        ZStack {
                            Color.canvas
                            if let image = thumbs[shot.id] {
                                Image(decorative:image,scale:1).resizable().scaledToFill()
                            }
                        }.frame(width:horizontal ? 120 : 82,height:horizontal ? 68 : 46).clipShape(RoundedRectangle(cornerRadius:6))
                    }
                    VStack(alignment:.leading,spacing:4) {
                        Text(shot.title).lineLimit(1)
                        Text((shot.id.hasPrefix("S") ? shot.id+"  " : "") + FilmPoint.clock(shot.start,precise:false)
                             + (showPlan ? (clip == nil ? " · 待发布" : " · 已发布") : ""))
                            .foregroundStyle(Color.muted).font(.caption)
                    }
                }.padding(9).frame(maxWidth:horizontal ? 140 : .infinity,alignment:.leading)
                    .background(chosen ? Color.canvas : Color.clear,in:RoundedRectangle(cornerRadius:9))
                    .overlay(alignment:.leading) { if chosen { Color.tabIndicator.frame(width:2,height:24) } }
            }.buttonStyle(.plain).disabled(showPlan && clip == nil).help(shot.title)
        }
    }

    private func screen(_ player:AVPlayer) -> some View {
        GeometryReader { geo in
            let width = max(1,min(geo.size.width,geo.size.height*ratio))
            let height = width/ratio
            ZStack {
                FilmSurface(player:player).allowsHitTesting(false)
                if let poster { Image(decorative:poster,scale:1).resizable().scaledToFit() }
                if let mark,let point = mark.position, abs(mark.seconds-elapsed) < 0.1 {
                    Circle().fill(Color.tabIndicator.opacity(0.75)).stroke(.white,lineWidth:2)
                        .frame(width:18,height:18).position(x:point.x*width,y:point.y*height)
                }
            }.frame(width:width,height:height).clipShape(RoundedRectangle(cornerRadius:6))
                .contentShape(Rectangle()).onTapGesture { point in
                    annotate(CGPoint(x:max(0,min(1,point.x/width)),y:max(0,min(1,point.y/height))))
                }.position(x:geo.size.width/2,y:geo.size.height/2)
        }.padding(.horizontal,18)
    }

    private func controls(_ player:AVPlayer) -> some View {
        HStack(spacing:10) {
            Button {
                poster = nil
                if playing { player.pause(); playing = false }
                else {
                    if elapsed >= duration - 0.02 { seek(0) }
                    player.play()
                    playing = true
                }
            } label: { Image(systemName:playing ? "pause.fill" : "play.fill") }.accessibilityLabel(playing ? "暂停" : "播放")
            Text(FilmPoint.clock(elapsed))
            Slider(value:Binding(get:{ min(duration,max(0,elapsed)) },set:{ seek($0) }),in:0...max(duration,0.001))
                .tint(Color.tabIndicator).accessibilityLabel("视频时间线")
            Text(FilmPoint.clock(duration,precise:false))
            Button("＋ 批注") { annotate(nil) }.disabled(!canAnnotate)
        }.buttonStyle(.plain).font(.system(size:12,design:.monospaced)).padding(18)
    }

    private var canAnnotate: Bool {
        let draft = store.drafts[room]
        return store.selected == room && store.canPost(room) && !store.isArchived(room)
            && draft?.edit == nil && draft?.attempt == nil && !store.sending.contains(room)
    }
    private func annotate(_ position:CGPoint?) {
        guard let active,canAnnotate,let player else { return }
        if playing { player.pause() }
        let time = playing ? player.currentTime().seconds : elapsed
        guard time.isFinite else { return }
        let point = FilmPoint(seconds:time,position:position)
        // Pin the displayed frame without seeking or replacing a paused poster.
        playing = false
        selection = active.id
        following = false
        elapsed = time
        mark = point
        var draft = store.drafts[room] ?? Draft()
        let token = point.token(for:active)
        if !draft.text.contains(token) {
            draft.text += (draft.text.isEmpty ? "" : "\n") + token + " "
            draft.transaction = UUID().uuidString
            store.drafts[room] = draft
        }
    }
    private func handleJump() {
        guard let jump,jump.id != handled,!loading else { return }
        let matches = files.filter { $0.reviewReference == jump.reference }
        guard matches.count == 1,let file = matches.first else { return }
        handled = jump.id
        select(file,at:jump.point.seconds,point:jump.point)
    }
    private func select(_ file:WorkFile,at time:Double,point:FilmPoint? = nil) {
        let same = active?.id == file.id
        player?.pause()
        playing = false
        selection = file.id
        following = false
        elapsed = time
        mark = point
        if same { seek(time,point:point) }
    }
    private func seek(_ time:Double,point:FilmPoint? = nil,manual:Bool = true) {
        if manual { selection = active?.id; following = false }
        player?.pause()
        playing = false
        poster = nil
        elapsed = max(0,min(time,duration))
        mark = point
        player?.seek(to:CMTime(seconds:elapsed,preferredTimescale:1000),toleranceBefore:.zero,toleranceAfter:.zero)
    }

    private func load() async {
        player?.pause()
        player = nil; playing = false; local = nil; duration = 0; error = nil; poster = nil
        guard let active,let login = store.signed else { return }
        guard !active.tooLargeToPreview else { error = "视频超过 32 MB 预览上限，可从文件操作下载"; return }
        do {
            let bytes = try await active.read(login,limit:WorkFile.previewLimit)
            try Task.checkCancellation()
            let file = try FileDownload(previewing:bytes,name:active.name)
            let asset = AVURLAsset(url:file.url)
            let length = try await asset.load(.duration).seconds
            guard length.isFinite,length > 0,try await asset.load(.isPlayable) else { throw APIError.invalidResponse }
            let generator = AVAssetImageGenerator(asset:asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width:1920,height:1080)
            let image = try? await generator.image(at:CMTime(seconds:min(elapsed,length),preferredTimescale:1000)).image
            try Task.checkCancellation()
            guard store.session?.id == login.account.id else { return }
            let movie = AVPlayer(playerItem:AVPlayerItem(asset:asset))
            movie.isMuted = true
            duration = length
            local = file
            player = movie
            if let image { ratio = Double(image.width)/Double(image.height) }
            seek(elapsed,point:mark,manual:false)
            poster = image
        } catch {
            if !Task.isCancelled { self.error = "此视频无法播放，请检查文件或选择其他版本。" }
        }
    }

    private func thumbnails() async {
        thumbs = [:]
        guard let asset = player?.currentItem?.asset else { return }
        let generator = AVAssetImageGenerator(asset:asset)
        generator.maximumSize = CGSize(width:300,height:180)
        generator.appliesPreferredTrackTransform = true
        for shot in shots {
            if Task.isCancelled { return }
            let time = CMTime(seconds:(shot.start+shot.end)/2,preferredTimescale:1000)
            if let image = try? await generator.image(at:time).image,!Task.isCancelled { thumbs[shot.id] = image }
        }
    }

    private func followPosition() async {
        interval = nil
        guard local != nil, let active, let locator, let login = store.signed,
              case .task(_,let file) = active.source,
              let data = try? await locator.read(login,limit:4096),
              let json = try? JSONDecoder().decode(Object.self,from:data), !Task.isCancelled,
              json.text("name") == active.path,!file.text("version").isEmpty,json.text("version") == file.text("version") else { return }
        let location = json["location"]?.object ?? json
        guard case .number(let t) = location["seconds"],t >= 0,t < duration else { return }
        seek(t,manual:false)
        if case .number(let end) = location["endSeconds"], end > t,end <= duration { interval = t...end }
    }
}
