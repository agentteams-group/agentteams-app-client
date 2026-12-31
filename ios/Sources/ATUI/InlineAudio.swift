import SwiftUI
import AVFAudio
import ATCore

#if os(iOS)
/// Audio session ownership follows playback. Merely previewing a file never interrupts audio.
@MainActor enum PreviewAudioSession {
    static weak var recording: SpeechInput?
    private static weak var current: AVAudioPlayer?

    static func play(_ player: AVAudioPlayer) throws {
        guard recording == nil else { throw URLError(.resourceUnavailable) }
        if let old = current, old !== player { old.pause() }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode:.default)
        try session.setActive(true)
        current = player
        guard player.play() else {
            pause(player)
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    static func pause(_ player: AVAudioPlayer) {
        player.pause()
        guard current === player else { return }
        current = nil
        let session = AVAudioSession.sharedInstance()
        if session.category == .playback, session.mode == .default {
            try? session.setActive(false, options:.notifyOthersOnDeactivation)
        }
    }

    static func beginRecording(_ input: SpeechInput) {
        if let current { pause(current) }
        recording = input
    }
}

struct AudioArtwork: View {
    var large = false
    var playing = false

    var body: some View {
        ZStack {
            LinearGradient(colors:[.rgb(0x103947), .rgb(0x087961), .rgb(0x43C995)],
                           startPoint:.topLeading,endPoint:.bottomTrailing)
            GeometryReader { geometry in
                let side = min(geometry.size.width,geometry.size.height)
                ZStack {
                    ForEach(1..<6) { n in
                        Circle().stroke(.white.opacity(0.14),lineWidth:1)
                            .frame(width:side * CGFloat(n) * 0.29)
                    }
                    Image(systemName:playing ? "waveform" : "music.note")
                        .font(.system(size:side * 0.42,weight:.medium))
                        .foregroundStyle(.white)
                        .symbolEffect(.variableColor.iterative,isActive:playing)
                }.frame(width:geometry.size.width,height:geometry.size.height)
            }
        }.clipShape(RoundedRectangle(cornerRadius:large ? 22 : 12,style:.continuous))
        .accessibilityHidden(true)
    }
}

struct InlineAudio: View {
    var title: String? = nil
    let load: @MainActor () async throws -> FileDownload?
    @State private var request = 0
    @State private var loading = false
    @State private var failed = false
    @State private var source: FileDownload?
    @State private var player: AVAudioPlayer?
    @State private var playing = false
    @State private var position = 0.0
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if let title {
                ScrollView {
                    VStack(spacing:18) {
                        AudioArtwork(large:true,playing:playing)
                            .aspectRatio(1,contentMode:.fit).frame(maxWidth:188)
                            .shadow(color:Color.tabIndicator.opacity(0.18),radius:14,y:8)
                        Text(title).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                        if let player {
                            VStack(spacing:0) {
                                scrubber(player)
                                HStack { Text(clock(position)); Spacer(); Text(clock(player.duration)) }
                                    .font(.subheadline).monospacedDigit().foregroundStyle(Color.muted)
                            }
                            HStack(spacing:28) {
                                skip(-15,player)
                                toggle(player,large:true)
                                skip(15,player)
                            }
                        } else { placeholder }
                        if failed { failure }
                    }.padding(.horizontal,18).padding(.vertical,24)
                        .frame(maxWidth:480)
                        .background(LinearGradient(colors:[Color.tabIndicator.opacity(0.09),Color.surface],
                                                   startPoint:.top,endPoint:.bottom),in:RoundedRectangle(cornerRadius:24))
                        .frame(maxWidth:.infinity)
                }.scrollBounceBehavior(.basedOnSize)
            } else {
                VStack(alignment:.leading) {
                    if let player {
                        HStack {
                            toggle(player,large:false)
                            scrubber(player)
                            Text(clock(position) + " / " + clock(player.duration)).monospacedDigit().font(.caption)
                        }
                    } else { placeholder }
                    if failed { failure }
                }
            }
        }
        .buttonStyle(.borderless).tint(Color.tabIndicator)
        .task(id:request) {
            guard title != nil || request > 0 else { return }
            loading = true
            defer { if !Task.isCancelled { loading = false } }
            do {
                guard let file = try await load() else { throw CocoaError(.fileReadUnknown) }
                try Task.checkCancellation()
                let audio = try AVAudioPlayer(contentsOf:file.url)
                guard audio.duration.isFinite, audio.duration > 0 else { throw CocoaError(.fileReadCorruptFile) }
                source = file
                player = audio
                if title == nil && phase == .active { start(audio) }
            } catch { if !Task.isCancelled { failed = true } }
        }
        .task(id:playing) {
            guard playing, let player else { return }
            while !Task.isCancelled && player.isPlaying {
                position = player.currentTime
                try? await Task.sleep(for:.milliseconds(200))
            }
            if !Task.isCancelled { pause(player) }
        }
        .onChange(of:phase) { _, value in
            if value != .active, let player { pause(player) }
        }
        .onDisappear {
            if let player { pause(player); player.stop() }
            player = nil; source = nil; request = 0; loading = false; position = 0
        }
    }

    @ViewBuilder private var placeholder: some View {
        if loading { ProgressView() }
        else {
            Button { failed = false; request += 1 } label: {
                Label(failed ? "重试播放" : "播放音频",systemImage:"play.circle.fill").frame(minHeight:44)
            }
        }
    }

    private var failure: some View {
        Text(PreviewAudioSession.recording == nil ? "无法播放，请重试或下载原文件。" : "请结束录音后再播放。")
            .font(.caption).foregroundStyle(Color.danger)
    }

    private func scrubber(_ audio: AVAudioPlayer) -> some View {
        Slider(value:Binding(get:{ position },set:{ seek($0,audio) }),
               in:0...audio.duration).accessibilityLabel("播放进度").accessibilityValue(clock(position))
    }

    private func toggle(_ audio: AVAudioPlayer, large: Bool) -> some View {
        Button {
            if playing { pause(audio) } else { start(audio) }
        } label: {
            Image(systemName:playing ? "pause.fill" : "play.fill")
                .font(.system(size:large ? 25 : 15,weight:.semibold))
                .frame(width:large ? 68 : 40,height:large ? 68 : 40)
                .foregroundStyle(Color.actionPrimaryInk).background(Color.actionPrimary,in:Circle())
        }.accessibilityLabel(playing ? "暂停" : "播放音频")
    }

    private func skip(_ seconds: Double, _ audio: AVAudioPlayer) -> some View {
        Button { seek(position + seconds,audio) } label: {
            Image(systemName:seconds < 0 ? "gobackward.15" : "goforward.15")
                .font(.title2).foregroundStyle(Color.ink).frame(width:48,height:48)
        }.accessibilityLabel(seconds < 0 ? "后退 15 秒" : "前进 15 秒")
    }

    private func start(_ audio: AVAudioPlayer) {
        if position >= audio.duration { seek(0,audio) }
        do { try PreviewAudioSession.play(audio); playing = true; failed = false }
        catch { failed = true; playing = false }
    }

    private func pause(_ audio: AVAudioPlayer) {
        PreviewAudioSession.pause(audio)
        playing = false
        position = audio.currentTime
    }

    private func seek(_ value: Double, _ audio: AVAudioPlayer) {
        position = min(audio.duration,max(0,value))
        audio.currentTime = position
    }

    private func clock(_ value: Double) -> String {
        String(format:"%d:%02d",Int(value)/60,Int(value)%60)
    }
}

extension BrowserFile {
    var playableAudio: Bool {
        if case .workspace(let item) = self, item.sensitive { return false }
        let ext = (name as NSString).pathExtension.lowercased()
        return WorkspaceFile.audioExtensions.contains(ext) && !PreviewLimit.exceeded(ext,size:size)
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
