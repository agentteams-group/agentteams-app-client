import SwiftUI
import ImageIO
import AVKit
import ATCore

extension WorkFile {
    func scaledImage(_ login:LoginSession,transport:URLSession) async throws -> CGImage? {
        if case .team = source {
            guard size > 0, size <= 16 * 1024 * 1024 else { return nil }
            let data = try await read(login,limit:16 * 1024 * 1024)
            guard let image = CGImageSourceCreateWithData(data as CFData,nil) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(image,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:800] as CFDictionary)
        }
        guard case .media(let raw) = source,let parts = Portrait.media(raw) else { return nil }
        let account = login.account
        let url = account.matrix.url(["_matrix","client","v1","media","thumbnail"] + parts,
                                     query:["width":"600","height":"440","method":"scale"])
        let data:Data
        let limit = 4 * 1024 * 1024
        do {
            data = try await Dashboard.fetch(url,token:account.accessToken,transport:transport).0
        } catch APIError.http(404,_) where size > 0 && size <= limit {
            try Task.checkCancellation()
            data = try await read(login,limit:limit)
        }
        try Task.checkCancellation()
        guard data.count <= limit,let source = CGImageSourceCreateWithData(data as CFData,nil) else { return nil }
        let options:[CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,
                                     kCGImageSourceCreateThumbnailWithTransform:true,
                                     kCGImageSourceThumbnailMaxPixelSize:600,
                                     kCGImageSourceShouldCacheImmediately:true]
        return CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary)
    }
}

extension Workspace {
    func thumbnail(_ file:WorkFile) async -> CGImage? {
        guard file.imageMessage,let login = signed else { return nil }
        let key = (login.account.id.uuidString + file.id) as NSString
        if let cached = messageImages.object(forKey:key) { return cached }
        guard let image = try? await file.scaledImage(login,transport:mediaTransport),
              !Task.isCancelled,login.account.id == session?.id else { return nil }
        messageImages.setObject(image,forKey:key,cost:image.bytesPerRow * image.height)
        return image
    }
}

struct GalleryThumbnail:View {
    let store:Workspace
    let file:WorkFile
    @State private var image:CGImage?
    var body:some View {
        Color.canvas.frame(width:44,height:44).overlay {
            if let image { Image(decorative:image,scale:1).resizable().scaledToFill() }
            else { Image(systemName:"photo") }
        }.clipShape(RoundedRectangle(cornerRadius:7))
            .task(id:file.id) { image = await store.thumbnail(file) }
    }
}

struct ChatImage:View {
    let store:Workspace
    let file:WorkFile
    let mine:Bool
    @State private var image:CGImage?
    @State private var loading = true

    var body:some View {
        Button { store.preview = file } label: {
            VStack(alignment:mine ? .trailing : .leading,spacing:4) {
                if let image {
                    Color.canvas.aspectRatio(16/9,contentMode:.fit).frame(maxWidth:320)
                        .overlay { Image(decorative:image,scale:1).resizable().scaledToFit() }
                        .clipShape(RoundedRectangle(cornerRadius:10))
                } else if loading {
                    ProgressView().controlSize(.small).frame(width:88,height:66)
                } else {
                    Label("查看原图",systemImage:"photo").padding(8)
                        .background(Color.canvas,in:RoundedRectangle(cornerRadius:8))
                }
                if image == nil {
                    Text(file.name).lineLimit(1).truncationMode(.middle).font(.caption).foregroundStyle(.secondary)
                }
            }
        }.buttonStyle(.plain).help(file.name + " · 查看原图")
        .accessibilityLabel("查看原图 " + file.name)
        .overlay(alignment:.topTrailing) {
            if image != nil { ChatMediaActions { store.preview = file } }
        }
        .task(id:store.session?.id) {
            image = nil
            loading = true
            let result = await store.thumbnail(file)
            guard !Task.isCancelled else { return }
            image = result
            loading = false
        }
    }
}

private struct ChatMediaActions:View {
    let action: () -> Void
    var body:some View {
        Button(action:action) {
            Image(systemName:"ellipsis").font(.system(size:14,weight:.semibold))
                .foregroundStyle(.white).frame(width:28,height:28)
                .background(.black.opacity(0.65),in:Circle()).padding(5)
        }.buttonStyle(.plain).accessibilityLabel("文件操作").help("文件操作")
    }
}

// Put file actions on AVKit's own controls so they travel with the
// player into its full-screen window.
struct ChatMoviePlayer: NSViewRepresentable {
    let player: AVPlayer
    let download: () -> Void
    let save: () -> Void

    @MainActor final class Coordinator: NSObject {
        var parent: ChatMoviePlayer
        init(_ parent: ChatMoviePlayer) { self.parent = parent }
        @objc func downloadVideo() { parent.download() }
        @objc func saveVideo() { parent.save() }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .floating
        view.showsFullScreenToggleButton = true
        view.showsSharingServiceButton = true
        let menu = NSMenu()
        menu.addItem(withTitle:"下载视频",action:#selector(Coordinator.downloadVideo),keyEquivalent:"").target = context.coordinator
        menu.addItem(withTitle:"保存到文件区…",action:#selector(Coordinator.saveVideo),keyEquivalent:"").target = context.coordinator
        view.actionPopUpButtonMenu = menu
        view.player = player
        return view
    }

    func updateNSView(_ view:AVPlayerView,context:Context) {
        context.coordinator.parent = self
        if view.player !== player { view.player = player }
    }
}

struct SharedVideo: Transferable {
    let file: WorkFile
    let login: LoginSession
    let source: URL?

    func original() async throws -> Data {
        if let source, let data = try? Data(contentsOf:source,options:.mappedIfSafe) { return data }
        return try await file.read(login,limit:WorkFile.previewLimit)
    }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType:.movie) { video in
            try await video.original()
        }.suggestedFileName { $0.file.displayName }
    }
}

struct ChatVideo:View {
    let store:Workspace
    let file:WorkFile
    @State private var player:AVPlayer?
    @State private var source:URL?
    @State private var poster:CGImage?
    @State private var duration:Duration?
    @State private var requested = false
    @State private var failed = false
    @State private var hovering = false
    @State private var exporting = false
    @State private var exportError:String?
    @State private var saved:String?
    @State private var confirmTeam:String?

    private func teamTitle(_ id:String) -> String {
        let name = store.teams.first { $0.text("name") == id }?.text("teamName") ?? ""
        return name.isEmpty ? id : name
    }

    var body:some View {
        VStack(alignment:.leading,spacing:5) {
            Group {
                if let player {
                    ChatMoviePlayer(player:player,download:{ Task { await download() } },save:{ store.preview = file })
                        .accessibilityLabel("播放 " + file.name)
                } else {
                    Button {
                        if let source { startPlayback(source) }
                        else { requested = true }
                    } label: {
                        ZStack {
                            Color.black
                            if let poster { Image(decorative:poster,scale:1).resizable().scaledToFit() }
                            if requested { ProgressView().controlSize(.small).tint(.white) }
                            else {
                                Image(systemName:"play.circle.fill").foregroundStyle(.white)
                                    .font(.system(size:34)).shadow(radius:4)
                            }
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("播放视频 " + file.name)
                }
            }.aspectRatio(16/9,contentMode:.fit).frame(maxWidth:320)
                .clipShape(RoundedRectangle(cornerRadius:10))
                .overlay(alignment:.topTrailing) {
                    Menu {
                        Button("下载",systemImage:"arrow.down.to.line") { Task { await download() } }
                        Menu("保存",systemImage:"folder") {
                            Button("个人文件",systemImage:"person") { Task { await save(to:"") } }
                            if !store.copyTeams.isEmpty {
                                Menu("团队文件区",systemImage:"person.2") {
                                    ForEach(store.copyTeams,id:\.self) { team in
                                        Button(teamTitle(team)) { confirmTeam = team }
                                    }
                                }
                            }
                        }.disabled(store.signed?.cookie == nil || store.profile == nil)
                        if let login = store.signed {
                            ShareLink(item:SharedVideo(file:file,login:login,source:source),
                                      preview:SharePreview(file.displayName)) {
                                Label("分享",systemImage:"square.and.arrow.up")
                            }
                        }
                    } label: {
                        Image(systemName:"ellipsis").font(.system(size:14,weight:.semibold))
                            .foregroundStyle(.white).frame(width:28,height:28)
                            .background(.black.opacity(0.65),in:Circle())
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .padding(5).disabled(exporting).accessibilityLabel("文件操作")
                }
                .overlay(alignment:.topLeading) {
                    if hovering {
                        HStack {
                            Text(file.displayName).lineLimit(1).truncationMode(.middle)
                                .font(.caption).foregroundStyle(.white)
                                .padding(.horizontal,7).padding(.vertical,4)
                                .background(.black.opacity(0.7),in:RoundedRectangle(cornerRadius:4))
                            Spacer(minLength:40)
                        }.padding(7).allowsHitTesting(false)
                    }
                }
                .overlay(alignment:.bottomLeading) {
                    if player == nil, let duration {
                        Text(duration,format:.time(pattern:duration >= .seconds(3600) ? .hourMinuteSecond : .minuteSecond))
                            .font(.caption2.monospacedDigit()).foregroundStyle(.white)
                            .padding(.horizontal,5).padding(.vertical,2)
                            .background(.black.opacity(0.65),in:RoundedRectangle(cornerRadius:4))
                            .padding(6).allowsHitTesting(false)
                    }
                }
                .onHover { hovering = $0 }
            if failed { Text("视频加载失败，点按重试。").font(.caption).foregroundStyle(Color.danger) }
            if let exportError { Text(exportError).font(.caption).foregroundStyle(Color.danger) }
            if let saved { Text(saved).font(.caption).foregroundStyle(.secondary) }
        }
        .confirmationDialog("保存后团队成员可见",isPresented:Binding(get:{ confirmTeam != nil },
            set:{ if !$0 { confirmTeam = nil } }),titleVisibility:.visible,presenting:confirmTeam) { team in
            Button("保存到 " + teamTitle(team)) { Task { await save(to:team) } }
            Button("取消",role:.cancel) {}
        }
        .task(id:requested) {
            if requested || (file.size > 0 && file.size <= 16 * 1024 * 1024) { await prepare() }
        }
        .onDisappear {
            requested = false
            player?.pause()
            player = nil
            poster = nil
            duration = nil
            if let source { try? FileManager.default.removeItem(at:source) }
            source = nil
        }
    }

    private func save(to team:String) async {
        guard !exporting, let login = store.signed, let owner = store.profile?.name else { return }
        guard team.isEmpty || store.copyTeams.contains(team) else {
            exportError = "当前团队不可写，请重新选择保存位置。"; return
        }
        exporting = true
        saved = nil
        exportError = nil
        defer { exporting = false }
        do {
            let target = try file.copyTarget(owner:owner,team:team,prefix:UUID().uuidString)
            let bytes = try await SharedVideo(file:file,login:login,source:source).original()
            guard login.account.id == store.session?.id else { return }
            _ = try await target.uploadCopy(bytes,login:login,progress:Progress(totalUnitCount:Int64(bytes.count)))
            saved = "已保存到" + (team.isEmpty ? "个人文件" : teamTitle(team))
        } catch { exportError = error.localizedDescription }
    }

    private func download() async {
        guard !exporting else { return }
        exporting = true
        exportError = nil
        defer { exporting = false }
        saved = nil
        do { _ = try await store.downloadFile(file) }
        catch { exportError = error.localizedDescription }
    }

    private func prepare() async {
        guard source == nil, let login = store.signed else { return }
        failed = false
        do {
            let data = try await file.read(login,limit:WorkFile.previewLimit)
            try Task.checkCancellation()
            guard store.session?.id == login.account.id else { return }
            let suffix = file.type.wholeMatch(of:#/[a-z0-9]{1,8}/#) == nil ? "mp4" : file.type
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("agentteams-video-" + UUID().uuidString)
                .appendingPathExtension(suffix)
            try data.write(to:url,options:.atomic)
            source = url
            let asset = AVURLAsset(url:url)
            if requested { startPlayback(url) }
            else {
                let generator = AVAssetImageGenerator(asset:asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width:640,height:360)
                let frame = try? await generator.image(at:.zero).image
                if !Task.isCancelled { poster = frame }
            }
            if let time = try? await asset.load(.duration), time.seconds.isFinite, time.seconds > 0, !Task.isCancelled {
                duration = .seconds(time.seconds)
            }
        } catch is CancellationError {
            return
        } catch {
            if !Task.isCancelled { failed = requested; requested = false }
        }
    }

    private func startPlayback(_ url:URL) {
        let video = AVPlayer(url:url)
        player = video
        video.play()
    }
}
