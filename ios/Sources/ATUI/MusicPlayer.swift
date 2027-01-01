#if os(iOS)
import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

struct SongMetadata {
    var title: String?
    var lyrics = LyricTimeline("",duration:0)

    static func read(_ url: URL, duration: Double) async -> Self {
        let asset = AVURLAsset(url:url)
        let common = (try? await asset.load(.commonMetadata)) ?? []
        let item = common.first { $0.commonKey == .commonKeyTitle }
        let name = try? await item?.load(.stringValue)
        let title = name?.trimmingCharacters(in:.whitespacesAndNewlines)
        let text = try? await asset.load(.lyrics)
        return Self(title:title?.isEmpty == false ? title : nil,
                    lyrics:LyricTimeline(text ?? "",duration:duration))
    }
}

private let playerOcean = Bundle.module.url(forResource:"PlayerOcean",withExtension:"jpg").flatMap { UIImage(contentsOfFile:$0.path) }

struct MusicPlayer<Actions: View>: View {
    let title: String
    let lyrics: LyricTimeline
    let position: Double
    let duration: Double
    let playing: Bool
    let error: String?
    let seek: (Double) -> Void
    let toggle: () -> Void
    @ViewBuilder let actions: () -> Actions
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showDetails = false
    @State private var showLoading = false
    @State private var importing = false
    @State private var importError = false
    @State private var imported: LyricTimeline?

    private var track: LyricTimeline { imported ?? lyrics }

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.height < 480
            VStack(spacing:0) {
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName:"chevron.down").frame(width:44,height:44)
                    }.accessibilityLabel("返回")
                    Text(title).font(.headline).lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth:.infinity)
                    Button { showDetails = true } label: {
                        Image(systemName:"ellipsis").frame(width:44,height:44)
                    }.accessibilityLabel("文件详情与歌词")
                        .disabled(duration == 0 && error == nil)
                }
                .padding(.horizontal,10)
                lyricPanel(compact:compact)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
                if let error {
                    Text(error).font(.footnote).multilineTextAlignment(.center)
                }
                VStack(spacing:0) {
                    Slider(value:Binding(get:{ position },set:seek),in:0...max(duration,0.01))
                        .tint(.white).disabled(duration <= 0)
                        .accessibilityLabel("播放进度").accessibilityValue(clock(position))
                    HStack {
                        Text(clock(position))
                        Spacer()
                        Text(clock(duration))
                    }.font(.subheadline.monospacedDigit())
                }
                .padding(.horizontal,28).frame(maxWidth:540)
                Button(action:toggle) {
                    Image(systemName:playing ? "pause.fill" : "play.fill")
                        .font(.system(size:compact ? 20 : 26,weight:.semibold))
                        .frame(width:compact ? 48 : 72,height:compact ? 48 : 72)
                        .foregroundStyle(Color.rgb(0x061932)).background(.white,in:Circle())
                }.accessibilityLabel(playing ? "暂停" : "播放音频")
                    .disabled(duration == 0 && error == nil)
                    .padding(.top,compact ? 5 : 24)
                    .padding(.bottom,compact ? 4 : 22)
            }.frame(width:proxy.size.width,height:proxy.size.height)
        }
        .background {
            GeometryReader { geo in
                if let ocean = playerOcean {
                    Image(uiImage:ocean)
                        .resizable().scaledToFill()
                        .frame(width:geo.size.width,height:geo.size.height,alignment:.bottom)
                        .clipped()
                }
            }.background(Color.rgb(0x00112A)).ignoresSafeArea()
        }
        .foregroundStyle(.white).buttonStyle(.plain)
        .toolbar(.hidden,for:.navigationBar,.tabBar)
        .preferredColorScheme(.dark)
        .sheet(isPresented:$showDetails) {
            NavigationStack {
                ScrollView {
                    VStack(alignment:.leading,spacing:14) {
                        actions()
                        Divider()
                        Button("为本次播放选择 LRC 歌词") { importing = true }
                            .disabled(duration <= 0)
                        if imported != nil {
                            Button("恢复文件内的歌词") { imported = nil }
                        }
                        if importError { Text("请选用带时间标签的 UTF-8 LRC 文件，大小不超过 128 KB。").font(.footnote) }
                    }.padding(.vertical)
                }
                .toolbar { ToolbarItem(placement:.confirmationAction) { Button("完成") { showDetails = false } } }
                .fileImporter(isPresented:$importing,allowedContentTypes:[UTType(filenameExtension:"lrc") ?? .data]) { result in
                    guard let url = try? result.get() else { return }
                    Task {
                        let value = await Self.readLRC(url,duration:duration)
                        importError = value == nil
                        if let value { imported = value; showDetails = false }
                    }
                }
            }.padding(.horizontal,12)
            .presentationDetents([.medium,.large])
        }
    }

    private static func readLRC(_ url: URL, duration: Double) async -> LyricTimeline? {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let file = try? FileHandle(forReadingFrom:url) else { return nil }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount:131073), data.count <= 131072,
              let text = String(data:data,encoding:.utf8) else { return nil }
        let t = LyricTimeline(text.trimmingCharacters(in:CharacterSet(charactersIn:"\u{feff}")),duration:duration)
        return t.estimated || t.lines.isEmpty ? nil : t
    }

    @ViewBuilder private func lyricPanel(compact: Bool) -> some View {
        if duration == 0 && error == nil {
            Color.clear.overlay {
                if showLoading { ProgressView("正在准备音频…").tint(.white) }
            }
            .task {
                showLoading = false
                try? await Task.sleep(for:.milliseconds(400))
                if !Task.isCancelled { showLoading = true }
            }
        } else if track.lines.isEmpty {
            Text("暂无歌词").font(.body).foregroundStyle(.secondary)
        } else {
            let current = track.current(at:position)
            let center = current ?? 0
            let radius = compact ? 1 : 2
            VStack(spacing:0) {
                ForEach((center-radius)...(center+radius),id:\.self) { index in
                    let active = index == current
                    if track.lines.indices.contains(index) {
                        Button { seek(track.lines[index].time) } label: {
                            Text(track.lines[index].text)
                                .font(.system(size:active ? 19 : 16,weight:active ? .semibold : .regular))
                                .foregroundStyle(active ? Color.white : Color.rgb(0x96BAD9))
                                .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.78)
                                .frame(maxWidth:.infinity,minHeight:compact ? 36 : 54)
                                .contentShape(Rectangle())
                        }.accessibilityHint("跳转到这一句")
                    } else {
                        Color.clear.frame(height:compact ? 36 : 54)
                    }
                }
                if track.estimated && !compact {
                    Text("估算同步").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal,18)
            .padding(.bottom,compact ? 0 : 90)
            .animation(reduceMotion ? nil : .easeInOut(duration:0.22),value:center)
        }
    }

    private func clock(_ value: Double) -> String {
        String(format:"%d:%02d",Int(value)/60,Int(value)%60)
    }
}
#endif
