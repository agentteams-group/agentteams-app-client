#if os(iOS)
import AVFAudio
import AVKit
import ATCore
import SwiftUI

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

struct ChatVideoAttachment: View {
    let store: AppStore
    let file: WorkspaceFile
    let openFile: () -> Void
    @State private var download: FileDownload?
    @State private var poster: CGImage?
    @State private var player: AVPlayer?
    @State private var duration: Duration?
    @State private var requested = false
    @State private var failed = false
    @State private var retry = 0

    private var loadAttempt: Int? {
        // Preload only small videos with a declared size. Larger videos load on tap.
        let size = file.size ?? 0
        return requested || (size > 0 && size <= 16 * 1024 * 1024) ? retry : nil
    }

    var body: some View {
        VStack(alignment:.leading,spacing:4) {
            Group {
                if let player {
                    VideoPlayer(player:player)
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
                .frame(maxWidth:242)
                .clipShape(RoundedRectangle(cornerRadius:10))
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
                    if player == nil {
                        ChatMediaActions(action:openFile)
                            .accessibilityIdentifier("chat.video.actions")
                    }
                }
            if failed && requested {
                Text("无法加载视频，点按重试。").font(.meta).foregroundStyle(Color.muted)
            }
        }
        .task(id:loadAttempt) {
            guard loadAttempt != nil, download == nil, let session = store.session else { return }
            failed = false
            do {
                let result = try await store.api.localFile(session,file:file)
                guard !Task.isCancelled, store.session?.id == session.id else { return }
                download = result
                let asset = AVURLAsset(url:result.url)
                if requested { startPlaying(result) }
                else {
                    let generator = AVAssetImageGenerator(asset:asset)
                    generator.appliesPreferredTrackTransform = true
                    generator.maximumSize = CGSize(width:448,height:252)
                    let frame = try? await generator.image(at:.zero).image
                    if !Task.isCancelled { poster = frame }
                }
                if let time = try? await asset.load(.duration), time.seconds.isFinite, time.seconds > 0, !Task.isCancelled {
                    duration = .seconds(time.seconds)
                }
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
        .onDisappear {
            player?.pause()
            player = nil
            requested = false
        }
    }

    private func play() {
        requested = true
        if let download { startPlaying(download) }
        else if failed { failed = false; retry += 1 }
    }

    private func startPlaying(_ download: FileDownload) {
        // AVPlayer activates the session as playback starts.
        try? AVAudioSession.sharedInstance().setCategory(.playback,mode:.moviePlayback,options:.mixWithOthers)
        let video = AVPlayer(url:download.url)
        player = video
        video.play()
    }
}
#endif
