#if os(iOS)
import SwiftUI
import AVKit

private struct PlaybackSurface: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.showsPlaybackControls = false
        controller.player = player
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player { controller.player = player }
    }
}

struct ChatPlayback: View {
    let player: AVPlayer
    @Binding var fullscreen: Bool
    @State private var dragging: Double?

    private func stamp(_ value: Double) -> String {
        String(format:"%d:%02d",Int(value) / 60,Int(value) % 60)
    }

    private func seek(_ value: Double) {
        player.seek(to:CMTime(seconds:value,preferredTimescale:600),toleranceBefore:.zero,toleranceAfter:.zero)
    }

    var body: some View {
        PlaybackSurface(player:player)
            .overlay(alignment:.bottom) {
                TimelineView(.periodic(from:.now,by:0.2)) { _ in
                    let seconds = player.currentItem?.duration.seconds ?? 0
                    let duration = seconds.isFinite && seconds > 0 ? seconds : 0
                    let current = player.currentTime().seconds
                    let position = dragging ?? (current.isFinite ? min(duration,max(0,current)) : 0)
                    let playing = player.timeControlStatus != .paused
                    HStack(spacing:4) {
                        Button {
                            if playing { player.pause() }
                            else {
                                if duration > 0 && position >= duration { seek(0) }
                                player.play()
                            }
                        } label: {
                            Image(systemName:playing ? "pause.fill" : "play.fill").frame(width:40,height:44).contentShape(Rectangle())
                        }.accessibilityLabel(playing ? "暂停" : "继续播放")
                        Text(stamp(position) + " / " + stamp(duration)).font(.caption2.monospacedDigit()).lineLimit(1)
                        GeometryReader { proxy in
                            let width = max(1,proxy.size.width - 8)
                            let offset = width * (duration > 0 ? position / duration : 0)
                            ZStack(alignment:.leading) {
                                Capsule().fill(.white.opacity(0.35)).frame(height:2)
                                Capsule().fill(.white).frame(width:offset+4,height:2)
                                Circle().fill(.white).frame(width:8,height:8).offset(x:offset)
                            }.frame(maxHeight:.infinity).contentShape(Rectangle())
                                .gesture(DragGesture(minimumDistance:0)
                                    .onChanged { drag in
                                        dragging = duration * min(1,max(0,(drag.location.x-4)/width))
                                    }
                                    .onEnded { _ in
                                        if let dragging { seek(dragging) }
                                        dragging = nil
                                    })
                        }.frame(height:44)
                            .accessibilityElement().accessibilityLabel("播放进度")
                            .accessibilityValue(stamp(position))
                            .accessibilityAdjustableAction { direction in
                                seek(min(duration,max(0,position + (direction == .increment ? 5 : -5))))
                            }
                        Button { player.isMuted.toggle() } label: {
                            Image(systemName:player.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill").frame(width:38,height:44).contentShape(Rectangle())
                        }.accessibilityLabel(player.isMuted ? "取消静音" : "静音")
                        Button { fullscreen.toggle() } label: {
                            Image(systemName:fullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                                .frame(width:40,height:44).contentShape(Rectangle())
                        }.accessibilityLabel(fullscreen ? "退出全屏" : "全屏播放")
                    }.font(.footnote).buttonStyle(.plain).foregroundStyle(.white)
                        .background(LinearGradient(colors:[.clear,.black.opacity(0.8)],startPoint:.top,endPoint:.bottom))
                }
            }
    }
}
#endif
