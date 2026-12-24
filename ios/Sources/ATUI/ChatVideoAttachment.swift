#if os(iOS)
import AVFAudio
import AVKit
import ATCore
import SwiftUI
import UniformTypeIdentifiers

struct ChatMediaActions: View {
    let action: () -> Void

    var body: some View {
        Button(action:action) {
            Image(systemName:"ellipsis")
                .font(.system(size:15,weight:.semibold))
                .foregroundStyle(.white)
                .frame(width:28,height:28)
                .background(.black.opacity(0.65),in:Circle())
                .frame(width:44,height:44)
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel("文件操作")
    }
}

func videoPoster(_ asset: AVURLAsset) async -> CGImage? {
    let generator = AVAssetImageGenerator(asset:asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width:448,height:252)
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    if let first = try? await generator.image(at:.zero).image { return first }
    generator.requestedTimeToleranceAfter = .positiveInfinity
    return try? await generator.image(at:.zero).image
}

struct ChatVideoAttachment: View {
    let store: AppStore
    let file: BrowserFile
    var sourceTask: BoardTask?
    @State private var download: FileDownload?
    @State private var downloadSession: UUID?
    @State private var localPoster: CGImage?
    @State private var posterSlot: CoverSlot<UIImage>?
    private var poster: CGImage? { localPoster ?? posterSlot?.image?.cgImage }
    @State private var player: AVPlayer?
    @State private var duration: Duration?
    @State private var fullscreen = false
    @State private var requested: Bool

    init(store: AppStore, file: BrowserFile, sourceTask: BoardTask? = nil, autoPlay: Bool = false) {
        self.store = store
        self.file = file
        self.sourceTask = sourceTask
        _requested = State(initialValue:autoPlay)
    }
    @State private var failed = false
    @State private var retry = 0
    @State private var exporting = false
    @State private var export: VideoExport?
    @State private var confirmTeam: Team?
    @State private var fileStatus: String?
    @State private var actionsOpen = false
    @State private var actionPage = VideoActionPage.main
    @State private var pendingAction: VideoFileAction?

    private var writableTeams: [Team] {
        guard let owner = store.profile?.name else { return [] }
        return store.teams.filter { $0.includes(human:owner) }
    }

    private var loadAttempt: Int? {
        requested || file.canPreloadVideoPoster ? retry : nil
    }

    var body: some View {
        VStack(alignment:.leading,spacing:4) {
            Group {
                if let player {
                    ChatPlayback(player:player,fullscreen:$fullscreen)
                        .accessibilityIdentifier("chat.video.player")
                } else {
                    Button(action:play) {
                        ZStack {
                            Color.black
                            if let poster { Image(decorative:poster,scale:1).resizable().scaledToFit() }
                            if requested && !failed {
                                ProgressView().tint(.white)
                            } else {
                                Image(systemName:"play.circle.fill").font(.system(size:38))
                                    .foregroundStyle(.white).shadow(radius:4)
                            }
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityIdentifier("chat.video.play")
                        .accessibilityLabel("播放视频 " + file.name)
                        .accessibilityValue(poster == nil ? "" : "预览已加载")
                }
            }.aspectRatio(16/9,contentMode:.fit)
                .frame(maxWidth:320)
                .clipShape(RoundedRectangle(cornerRadius:12))
                .overlay(alignment:.bottomLeading) {
                    if player == nil, let duration {
                        Text(duration,format:.time(pattern:duration >= .seconds(3600) ? .hourMinuteSecond : .minuteSecond))
                            .font(.caption2.monospacedDigit()).foregroundStyle(.white)
                            .padding(.horizontal,5).padding(.vertical,2)
                            .background(.black.opacity(0.65),in:RoundedRectangle(cornerRadius:4))
                            .padding(6).allowsHitTesting(false)
                    }
                }
                .overlay(alignment:.topTrailing) {
                    if !fullscreen { fileActions }
                }
            if failed && requested {
                Text("无法加载视频，点按重试。").font(.meta).foregroundStyle(Color.muted)
            }
            if let fileStatus { Text(fileStatus).font(.meta).foregroundStyle(Color.muted) }
        }
        .fullScreenCover(isPresented:$fullscreen) {
            if let player {
                ChatPlayback(player:player,fullscreen:$fullscreen)
                    .background(Color.black.ignoresSafeArea())
                    .overlay(alignment:.topTrailing) { fileActions.padding(8) }
                    .overlay(alignment:.top) {
                        if let fileStatus { Text(fileStatus).font(.meta).foregroundStyle(.white).padding(8).background(.black.opacity(0.7),in:Capsule()).padding(.horizontal,60) }
                    }
                    .sheet(item:$export) { item in
                        switch item {
                        case .download(let file): VideoDownloadPicker(file:file)
                        case .share(let file): AttachmentShareSheet(original:file).presentationDetents([.medium,.large])
                        }
                    }
                    .alert("保存后团队成员可见",isPresented:Binding(get:{ confirmTeam != nil },
                        set:{ if !$0 { confirmTeam = nil } }),presenting:confirmTeam) { team in
                            Button("保存到 " + team.title) { Task { await save(to:team) } }
                            Button("取消",role:.cancel) {}
                        }

            }
        }
        .sheet(item:fullscreen ? .constant(nil) : $export) { item in
            switch item {
            case .download(let file): VideoDownloadPicker(file:file)
            case .share(let file): AttachmentShareSheet(original:file).presentationDetents([.medium,.large])
            }
        }
        .alert("保存后团队成员可见",isPresented:Binding(get:{ !fullscreen && confirmTeam != nil },
            set:{ if !$0 { confirmTeam = nil } }),presenting:confirmTeam) { team in
                Button("保存到 " + team.title) { Task { await save(to:team) } }
                Button("取消",role:.cancel) {}
            }
        .task(id:loadAttempt) {
            guard loadAttempt != nil, let session = store.session else { return }
            var slot: CoverSlot<UIImage>?
            if case .workspace(let item) = file, case .matrix = item.source {
                slot = store.artifactCovers.slot(item,account:session.id,dashboard:session.dashboardID)
                posterSlot = slot
                if slot?.image != nil {
                    if !requested { return }
                }
            }
            if download != nil && (poster != nil || player != nil) { return }
            failed = false
            do {
                let result: FileDownload
                if let download, downloadSession == session.id { result = download }
                else if let local = try await file.original(in:store,session:session) { result = local }
                else { failed = true; return }
                guard !Task.isCancelled, store.session?.id == session.id else { return }
                download = result
                downloadSession = session.id
                let asset = AVURLAsset(url:result.url)
                if requested { startPlaying(result) }
                if poster == nil {
                    let owner = UUID()
                    if slot?.claim(owner) != false {
                        let frame = await videoPoster(asset)
                        guard !Task.isCancelled, store.session?.id == session.id else {
                            slot?.finish(owner)
                            return
                        }
                        localPoster = frame
                        slot?.finish(owner,frame.map { UIImage(cgImage:$0) })
                    }
                }
                if let time = try? await asset.load(.duration), time.seconds.isFinite, time.seconds > 0, !Task.isCancelled {
                    duration = .seconds(time.seconds)
                }
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
        .onDisappear {
            guard !fullscreen else { return }
            player?.pause()
            player = nil
            requested = false
        }
    }

    private var fileActions: some View {
        Button {
            actionPage = .main
            actionsOpen = true
        } label: {
            Group {
                if exporting { ProgressView().controlSize(.small).tint(.white) }
                else { Image(systemName:"ellipsis").font(.system(size:15,weight:.semibold)) }
            }.foregroundStyle(.white)
                .frame(width:28,height:28).background(.black.opacity(0.65),in:Circle())
                .frame(width:44,height:44).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(exporting)
            .accessibilityLabel("文件操作").accessibilityIdentifier("chat.video.actions")
            .popover(isPresented:$actionsOpen,attachmentAnchor:.point(.bottom),arrowEdge:.top) {
                VStack(alignment:.leading,spacing:0) {
                    switch actionPage {
                    case .main:
                        if sourceTask != nil {
                            menuRow("来源任务",icon:"checklist",centered:true) { choose(.source) }
                        }
                        menuRow("下载",icon:"arrow.down.to.line",centered:true) { choose(.download) }
                        menuRow("保存",icon:"folder",centered:true) { actionPage = .save }
                            .disabled(store.profile == nil || file.destination == nil)
                        menuRow("分享",icon:"square.and.arrow.up",centered:true) { choose(.share) }
                    case .save:
                        menuRow("保存到",icon:"chevron.left") { actionPage = .main }
                        Divider().padding(.horizontal,8)
                        menuRow("个人文件",icon:"person") { choose(.personal) }
                        if !writableTeams.isEmpty { menuRow("团队文件区",icon:"person.2",next:true) { actionPage = .teams } }
                    case .teams:
                        menuRow("团队文件区",icon:"chevron.left") { actionPage = .save }
                        Divider().padding(.horizontal,8)
                        ScrollView {
                            VStack(spacing:0) {
                                ForEach(writableTeams) { team in
                                    menuRow(team.title,icon:"folder") { choose(.team(team)) }
                                }
                            }
                        }.frame(maxHeight:min(CGFloat(writableTeams.count) * 44,220))
                    }
                }.frame(width:actionPage == .main ? nil : 166)
                    .fixedSize(horizontal:actionPage == .main,vertical:false)
                    .padding(4).presentationCompactAdaptation(.popover)
                    .onDisappear(perform:performPendingAction)
            }
    }

    private func menuRow(_ title:String,icon:String,next:Bool = false,centered:Bool = false,action: @escaping () -> Void) -> some View {
        Button(action:action) {
            HStack(spacing:8) {
                Image(systemName:icon).frame(width:20)
                Text(title).lineLimit(1)
                if !centered { Spacer(minLength:0) }
                if next { Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary) }
            }.padding(.horizontal,centered ? 6 : 9).frame(maxWidth:.infinity,minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain).font(.subheadline)
    }

    private func choose(_ action: VideoFileAction) {
        pendingAction = action
        actionsOpen = false
    }

    private func performPendingAction() {
        guard let action = pendingAction else { return }
        pendingAction = nil
        switch action {
        case .source:
            fullscreen = false
            if let sourceTask { store.path.append(.task(sourceTask.id)) }
        case .download: Task { await withOriginal { file,_ in export = .download(file) } }
        case .share: Task { await withOriginal { file,_ in export = .share(file) } }
        case .personal: Task { await save() }
        case .team(let team): confirmTeam = team
        }
    }

    private func withOriginal(_ action: (FileDownload,AccountSession) async throws -> Void) async {
        guard !exporting, let session = store.session else { return }
        exporting = true
        fileStatus = nil
        defer { exporting = false }
        do {
            if let download, downloadSession == session.id { try await action(download,session) }
            else if let result = try await file.original(in:store,session:session) {
                try await action(result,session)
            }
        } catch {
            if !Task.isCancelled, store.session?.id == session.id { fileStatus = error.localizedDescription }
        }
    }

    private func save(to team: Team? = nil) async {
        guard let directory = file.destination else { return }
        await withOriginal { original,session in
            guard let owner = store.profile?.name else { return }
            let name = original.url.lastPathComponent
            let mime = UTType(filenameExtension:original.url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            let bytes = try Data(contentsOf:original.url,options:.mappedIfSafe)
            if let team {
                guard let current = team.writeTarget(in:store.teams,human:owner) else {
                    fileStatus = "团队目录或写入权限已变化，未保存。"
                    return
                }
                _ = try await store.api.saveToTeam(session,team:current,human:owner,directory:directory,name:name,data:bytes,mime:mime)
            } else {
                _ = try await store.api.saveToPersonal(session,human:owner,directory:directory,name:name,data:bytes,mime:mime)
            }
            if store.session?.id == session.id { fileStatus = "已保存到 " + (team?.title ?? "我的文件") }
        }
    }

    private func play() {
        requested = true
        if let download { startPlaying(download) }
        else if failed || poster != nil { failed = false; retry += 1 }
    }

    private func startPlaying(_ download: FileDownload) {
        // AVPlayer activates the session as playback starts.
        try? AVAudioSession.sharedInstance().setCategory(.playback,mode:.moviePlayback,options:.mixWithOthers)
        let video = AVPlayer(url:download.url)
        player = video
        video.play()
    }
}

private enum VideoActionPage { case main, save, teams }
private enum VideoFileAction { case source, download, share, personal, team(Team) }

private enum VideoExport: Identifiable {
    case download(FileDownload)
    case share(FileDownload)

    var id: URL {
        switch self { case .download(let file), .share(let file): return file.url }
    }
}

private struct VideoDownloadPicker: UIViewControllerRepresentable {
    let file: FileDownload
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(dismiss:dismiss) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting:[file.url],asCopy:true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let dismiss: DismissAction
        init(dismiss: DismissAction) { self.dismiss = dismiss }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { dismiss() }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { dismiss() }
    }
}
#endif
