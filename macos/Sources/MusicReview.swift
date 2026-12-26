import SwiftUI
import AVFoundation
import ATCore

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
    let loading, failed: Bool
    let refresh: () -> Void
    @State private var selection: String?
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
            if let active {
                Picker("试听版本",selection:Binding(get:{ active.id },set:{ selection = $0 })) {
                    ForEach(files) { file in Text(file.reviewReference).tag(file.id) }
                }
                MusicPlayer(store:store,file:active,append:append).id(active.id)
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
    }
}

private struct MusicPlayer: View {
    let store: Workspace
    let file: WorkFile
    let append: (String) -> Void
    @State private var player: AVAudioPlayer?
    @State private var elapsed = 0.0
    @State private var start = 0.0
    @State private var end = 0.0
    @State private var looping = false
    @State private var playing = false
    @State private var error: String?

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            if let error { Text(error) }
            else if let player {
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
                let bytes = try await file.read(login,limit:WorkFile.previewLimit)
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
