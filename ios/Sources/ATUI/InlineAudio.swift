import SwiftUI
import AVFAudio
import ATCore

struct InlineAudio: View {
    let load: @MainActor () async throws -> FileDownload?
    @State private var requested = false
    @State private var failed = false
    @State private var source: FileDownload?
    @State private var player: AVAudioPlayer?
    @State private var playing = false
    @State private var position = 0.0
    @Environment(\.scenePhase) private var phase

    var body: some View {
        HStack {
            if let player {
                Button(playing ? "暂停" : "播放") {
                    if playing { player.pause() }
                    else {
                        if player.currentTime >= player.duration { player.currentTime = 0 }
                        failed = !player.play()
                    }
                    playing = player.isPlaying
                }
                Slider(value: Binding(get: { position }, set: { position = $0; player.currentTime = $0 }),
                       in: 0...player.duration).accessibilityLabel("播放进度")
                Text(String(format:"%d:%02d / %d:%02d",Int(position)/60,Int(position)%60,
                            Int(player.duration)/60,Int(player.duration)%60)).monospacedDigit().font(.caption)
            } else if requested { ProgressView() }
            else { Button(failed ? "重试播放" : "播放音频") { failed = false; requested = true } }
            if failed { Text("无法播放，可下载原文件。").font(.caption) }
        }
        .buttonStyle(.borderless)
        .task(id: requested) {
            guard requested else { return }
            do {
                guard let file = try await load() else { throw CocoaError(.fileReadUnknown) }
                try Task.checkCancellation()
                let audio = try AVAudioPlayer(contentsOf: file.url)
                guard audio.duration.isFinite, audio.duration > 0, phase == .active, audio.play() else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                source = file
                player = audio
                playing = true
            } catch { failed = !Task.isCancelled; requested = false }
        }
        .task(id: playing) {
            guard playing, let player else { return }
            while !Task.isCancelled && player.isPlaying {
                position = player.currentTime
                try? await Task.sleep(for: .milliseconds(200))
            }
            if !Task.isCancelled { playing = false; position = player.currentTime }
        }
        .onChange(of: phase) { _, value in
            if value != .active { player?.pause(); playing = false }
        }
        .onDisappear { player?.stop(); playing = false; player = nil; source = nil; requested = false }
    }
}

#if os(iOS)
extension BrowserFile {
    var playableAudio: Bool {
        if case .workspace(let item) = self, item.sensitive { return false }
        let ext = (name as NSString).pathExtension.lowercased()
        return ["mp3","wav","m4a","aac","flac","ogg"].contains(ext) && !PreviewLimit.exceeded(ext,size:size)
    }
}

struct ChatAudio: View {
    let store: AppStore
    let file: BrowserFile
    var body: some View {
        if file.playableAudio, let session = store.session {
            InlineAudio {
                guard let result = try await file.original(in:store,session:session),
                      !PreviewLimit.exceeded((file.name as NSString).pathExtension.lowercased(),size:result.size) else { return nil }
                return result
            }.id(file).id(session.id)
        }
    }
}
#endif
