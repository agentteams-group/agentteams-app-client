import SwiftUI
import AVFoundation
import ATCore

// Dashboard music/review.tsx embeds the exact artifact reference in chat.
struct MusicJump: Identifiable {
    let id = UUID()
    let start, end: Double
    let reference: String

    static func parse(_ text:String) -> Self? {
        guard text.contains("【改歌 "),
              let match = text.firstMatch(of:#/【改歌 ([0-9]{2,6}):([0-5][0-9]\.[0-9]{3})–([0-9]{2,6}):([0-5][0-9]\.[0-9]{3}) · ([^】\n\r]+)】/#),
              let m1 = Double(match.1), let s1 = Double(match.2),
              let m2 = Double(match.3), let s2 = Double(match.4) else { return nil }
        let start = m1 * 60 + s1, end = m2 * 60 + s2
        guard start < end else { return nil }
        return MusicJump(start:start,end:end,reference:String(match.5))
    }

    func resolve(_ files:[WorkFile]) -> WorkFile? {
        let matches = files.filter { TaskWorkspaceKind.music.accepts($0) && $0.reviewReference == reference }
        return matches.count == 1 ? matches.first : nil
    }

    func fits(duration:Double) -> Bool {
        duration.isFinite && start < duration && end <= duration + 0.0005
    }
}

extension WorkFile {
    func musicMark(from start:Double,to end:Double) -> String? {
        guard TaskWorkspaceKind.music.accepts(self), !reviewReference.isEmpty,
              start.isFinite, end.isFinite, start >= 0, end > start,
              FilmPoint.clock(start) != FilmPoint.clock(end) else { return nil }
        return "【改歌 \(FilmPoint.clock(start))–\(FilmPoint.clock(end)) · \(reviewReference)】"
    }
}

struct MusicReview: View {
    let store: Workspace
    let room: String
    let files: [WorkFile]
    let preferred: WorkFile?
    let jump: MusicJump?
    let loading, failed: Bool
    let refresh: () -> Void
    @State private var selection: String?
    @State private var handled: UUID?
    @State private var range: MusicJump?
    @State private var unavailable = false
    @State private var sheet: WorkFile?
    @State private var instrumental = true
    @State private var seconds = 60
    @State private var brief = ""
    private var active: WorkFile? { files.first { $0.id == selection } ?? preferred }

    private func append(_ text:String) {
        var draft = store.drafts[room] ?? Draft()
        guard !draft.text.contains(text) else { return }
        draft.text += (draft.text.isEmpty ? "" : "\n") + text + " "
        draft.transaction = UUID().uuidString
        store.drafts[room] = draft
    }

    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            HStack {
                Label("音乐制作",systemImage:"music.note").font(.headline)
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                Button("刷新",action:refresh).disabled(loading)
            }
            if failed { Text("部分任务文件加载失败，请刷新重试。").foregroundStyle(.secondary) }
            if unavailable { Text("无法唯一匹配批注中的音频版本，请核对交付文件。").foregroundStyle(.secondary) }
            if let active {
                Picker("试听版本",selection:Binding(get:{ active.id },set:{
                    selection = $0
                    range = nil
                    unavailable = false
                })) {
                    ForEach(files) { file in Text(file.reviewReference).tag(file.id) }
                }
                MusicPlayer(store:store,file:active,jump:active.id == selection ? range : nil,append:append).id(active.id)
                Button("文件操作") { sheet = active }
            } else if !loading && !failed {
                Text("在任务群聊中确认制作要求，交付后可在这里试听和批注。")
                Picker("类型",selection:$instrumental) {
                    Text("纯音乐").tag(true)
                    Text("歌曲").tag(false)
                }.pickerStyle(.segmented)
                HStack {
                    Text("目标时长（秒）")
                    TextField("10–600",value:$seconds,format:.number).frame(width:70)
                    Stepper("时长",value:$seconds,in:10...600).labelsHidden()
                }
                TextField("描述用途、风格和情绪",text:$brief,axis:.vertical).lineLimit(2...6)
                Button("加入聊天草稿") {
                    append("请制作约 \(seconds) 秒的原创\(instrumental ? "纯音乐" : "歌曲")。\(brief)")
                }.disabled(!(10...600).contains(seconds) || brief.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
            Spacer()
        }.padding(24).sheet(item:$sheet) { FilePreview(store:store,file:$0) }
        .onChange(of:jump?.id,initial:true) { handleJump() }
        .onChange(of:loading) { handleJump() }
    }

    private func handleJump() {
        guard !loading, !failed, let jump, handled != jump.id else { return }
        handled = jump.id
        guard let file = jump.resolve(files) else {
            unavailable = true
            return
        }
        unavailable = false
        selection = file.id
        range = jump
    }
}

private struct MusicPlayer: View {
    let store: Workspace
    let file: WorkFile
    let jump: MusicJump?
    let append: (String) -> Void
    @State private var player: AVAudioPlayer?
    @State private var elapsed = 0.0
    @State private var start = 0.0
    @State private var end = 0.0
    @State private var looping = false
    @State private var playing = false
    @State private var error: String?
    @State private var outsideTrack = false

    private func seekToMark() {
        guard let player, let jump else { return }
        outsideTrack = !jump.fits(duration:player.duration)
        guard !outsideTrack else { return }
        start = jump.start
        end = min(jump.end,player.duration)
        elapsed = start
        player.currentTime = start
        looping = true
    }

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            if let error { Text(error) }
            else if let player {
                if outsideTrack { Text("批注区间超出此版本时长。").foregroundStyle(.secondary) }
                Text(FilmPoint.clock(elapsed) + " / " + FilmPoint.clock(player.duration)).monospacedDigit()
                Slider(value:Binding(get:{ elapsed },set:{ elapsed = $0; player.currentTime = $0 }),in:0...player.duration)
                HStack {
                    Button(playing ? "暂停" : "播放") {
                        if playing { player.pause() }
                        else {
                            if looping && (elapsed < start || elapsed >= end) { player.currentTime = start }
                            if !player.play() { error = "无法播放此版本，请从文件操作下载。" }
                        }
                        playing = player.isPlaying
                    }
                    Button("设起点") { start = elapsed }.disabled(elapsed >= end)
                    Button("设终点") { end = elapsed }.disabled(elapsed <= start)
                    Toggle("循环试听",isOn:$looping)
                }
                Text(FilmPoint.clock(start) + " – " + FilmPoint.clock(end)).monospacedDigit()
                Button("将区间加入聊天草稿") {
                    if let token = file.musicMark(from:start,to:end) {
                        append(token + " 请只修改该段，尽量保留其余部分，另存新版本。")
                    }
                }
            } else { ProgressView("正在加载音频…") }
        }
        .task {
            guard !file.tooLargeToPreview else { error = "超过预览上限，请从文件操作下载。"; return }
            guard let login = store.signed else { error = "请重新登录。"; return }
            do {
                let bytes = try await file.read(login,limit:file.previewByteLimit)
                try Task.checkCancellation()
                guard store.session?.id == login.account.id else { return }
                let audio = try AVAudioPlayer(data:bytes)
                guard audio.duration.isFinite, audio.duration > 0 else { throw CocoaError(.fileReadCorruptFile) }
                end = audio.duration
                player = audio
            } catch {
                if !Task.isCancelled { self.error = "无法预览此音频，请下载或选择其他版本。" }
            }
        }
        .onChange(of:player != nil) { seekToMark() }
        .onChange(of:jump?.id) { seekToMark() }
        .onDisappear { player?.stop(); playing = false }
        .task(id:playing) {
            guard playing, let audio = player else { return }
            while playing {
                do { try await Task.sleep(for:.milliseconds(80)) } catch { return }
                if looping && (!audio.isPlaying || audio.currentTime >= end || audio.currentTime < start) {
                    audio.currentTime = start
                    audio.play()
                }
                playing = audio.isPlaying
                elapsed = playing ? audio.currentTime : audio.duration
            }
        }
    }
}
