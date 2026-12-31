import SwiftUI
import ATCore
import UniformTypeIdentifiers
import Observation
#if os(iOS)
import QuickLook
import AVFoundation
import QuickLookThumbnailing
import PDFKit
import WebKit
#endif

// Slide covers need a mounted WebView. Only one visible row owns the renderer.
@MainActor @Observable final class CoverSlot<Value> {
    private(set) var image: Value?
    private(set) var owner: UUID?
    func claim(_ id: UUID) -> Bool {
        guard owner == nil, image == nil else { return false }
        owner = id
        return true
    }
    func finish(_ id: UUID, _ result: Value? = nil) {
        guard owner == id else { return }
        image = result
        owner = nil
    }
}

@MainActor final class ArtifactCoverCache<Value> {
    private struct Key: Hashable {
        let account: UUID
        let file: WorkspaceFile
    }
    private var entries: [Key: CoverSlot<Value>] = [:]
    private var order: [Key] = []
    func slot(_ file: WorkspaceFile, account: UUID) -> CoverSlot<Value> {
        let key = Key(account:account,file:file)
        order.removeAll { $0 == key }
        order.append(key)
        if let entry = entries[key] { return entry }
        if order.count > 48 { entries.removeValue(forKey:order.removeFirst()) }
        let entry = CoverSlot<Value>()
        entries[key] = entry
        return entry
    }
    func clear() {
        entries.removeAll()
        order.removeAll()
    }
}

#if os(iOS)
private let chatIconSize: CGFloat = 44

struct FileThumbnail: View {
    let store: AppStore
    let file: BrowserFile
    var grid = false
    private var width: CGFloat? { grid ? nil : chatIconSize }
    private var height: CGFloat { grid ? 104 : chatIconSize }
    @State private var slot = CoverSlot<UIImage>()
    @State private var owner = UUID()
    @State private var deck: FileDownload?
    @State private var visible = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        Color.clear.frame(width:width,height:height).overlay {
            if let cover = slot.image {
                Image(uiImage:cover).renderingMode(.original).resizable().scaledToFill()
                    .frame(width:width,height:height)
                    .clipShape(RoundedRectangle(cornerRadius:8))
            } else {
                if let deck {
                    SlideCover(file:deck) { image in
                        slot.finish(owner,image)
                        self.deck = nil
                    }.frame(width:980,height:551.25).scaleEffect(height/551.25).frame(width:width,height:height).clipped()
                        .allowsHitTesting(false)
                } else {
                    let ext = (file.name as NSString).pathExtension.uppercased()
                    let tone = file.isVideo ? Color.black : (["PPT","PPTX","PDF"].contains(ext) ? Color.orange : Color.blue)
                    RoundedRectangle(cornerRadius:8).fill(tone.opacity(file.isVideo ? 0.6 : 0.1))
                        .overlay {
                            if !file.isVideo {
                                Text(ext.isEmpty || ext.count > 5 ? "文件" : ext).font(.caption2.weight(.semibold)).foregroundStyle(tone)
                            }
                        }
                }
            }
        }.frame(width:width,height:height).clipShape(RoundedRectangle(cornerRadius:8))
        .overlay {
            if file.isVideo {
                Image(systemName:"play.circle.fill").font(.system(size:grid ? 32 : 18)).foregroundStyle(.white).shadow(radius:2)
            }
        }
        .overlay { RoundedRectangle(cornerRadius:8).strokeBorder(Color.line.opacity(0.7)) }
        .accessibilityHidden(true)
        .onGeometryChange(for:Bool.self) { proxy in
            guard let bounds = proxy.bounds(of:.scrollView) else { return true }
            return bounds.intersects(CGRect(origin:.zero,size:proxy.size))
        } action: { visible = $0 }
        .onDisappear { deck = nil; slot.finish(owner) }
        .task(id:visible && (slot.owner == nil || slot.owner == owner)) {
            guard visible else { deck = nil; slot.finish(owner); return }
            guard file.hasThumbnail, let session = store.session, let size = file.size, size > 0,
                  size <= (file.name.lowercased().hasSuffix(".pptx") ? 32 : 16) * 1024 * 1024 else { return }
            if case .workspace(let item) = file, case .artifact = item.source {
                slot = store.artifactCovers.slot(item,account:session.id)
            }
            let entry = slot
            let request = UUID()
            guard entry.claim(request) else { return }
            owner = request
            defer { if deck == nil { entry.finish(request) } }
            guard let local = try? await file.original(in:store,session:session) else { return }
            defer { withExtendedLifetime(local) {} }
            if ["html","htm"].contains(local.url.pathExtension.lowercased()) {
                guard size <= 8*1024*1024, let bytes = try? Data(contentsOf:local.url,options:.mappedIfSafe) else { return }
                let image = await chatHTMLCover(bytes)
                if !Task.isCancelled && store.session?.id == session.id { entry.finish(request,image) }
                return
            }
            if file.isVideo {
                if let frame = await videoPoster(AVURLAsset(url:local.url)), !Task.isCancelled {
                    entry.finish(request,UIImage(cgImage:frame))
                }
                return
            }
            if local.url.pathExtension.lowercased() == "pdf" {
                entry.finish(request,PDFDocument(url:local.url)?.page(at:0)?.thumbnail(of:CGSize(width:240,height:156),for:.cropBox))
                return
            }
            if local.url.pathExtension.lowercased() == "pptx" {
                deck = local
                return
            }
            let quickLook = QLThumbnailGenerator.Request(fileAt:local.url,size:CGSize(width:120,height:78),
                                                       scale:scale,representationTypes:.thumbnail)
            let image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for:quickLook)
            if !Task.isCancelled && store.session?.id == session.id {
                if let image { entry.finish(request,image.uiImage) }
                else if local.url.pathExtension.lowercased() == "ppt" { deck = local }
            }
        }
    }
}
#endif

struct FileRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let store: AppStore
    let file: BrowserFile
    private var origin: String?
    private var showOrigin = true
    private var target: ArtifactTarget?
    private var imageURI: String?
    private var inList = false
    private var organized = false
    init(store: AppStore, file: WorkspaceFile, imageURI: String? = nil, inList: Bool = false,
         origin: String? = nil, target: ArtifactTarget? = nil, showOrigin: Bool = true) {
        self.organized = inList
        self.showOrigin = showOrigin
        self.target = target
        self.origin = origin
        self.inList = inList
        self.store = store; self.file = .workspace(file); self.imageURI = imageURI
    }
    init(store: AppStore, item: BrowserFile, inList: Bool = false, origin: String? = nil) {
        self.origin = origin
        self.store = store; file = item; self.inList = inList
    }
    var body: some View {
        NavigationLink { FilePreview(store:store,file:file,origin:origin,target:target) } label: {
            if let imageURI {
                Group {
                    #if os(iOS)
                    Color.canvas.aspectRatio(16/9,contentMode:.fit)
                        .frame(maxWidth:320)
                        .overlay { ImageThumbnail(source:.matrix(store,imageURI)) }
                    #else
                    ImageThumbnail(source:.matrix(store,imageURI))
                        .frame(maxWidth:242)
                        .frame(height:216)
                    #endif
                }
                    .clipShape(RoundedRectangle(cornerRadius:12))
                    .contentShape(Rectangle())
                    .accessibilityLabel("查看原图 " + file.name)
            } else { metadata(largeText:typeSize.isAccessibilitySize) }
        }.buttonStyle(.plain)
    }

    func metadata(largeText: Bool, chat: Bool = false, browser: Bool = false) -> some View {
        HStack(spacing: 8) {
            let ext = (file.name as NSString).pathExtension.uppercased()
            if browser || file.destination == .task || (chat && !ext.isEmpty && ext.count <= 4) {
                let tone: Color = switch ext {
                case "PDF": .danger
                case "PPT","PPTX": .paired(0xB64B16,0xFFB37E)
                case "DOC","DOCX": .blue
                case "CSV","XLS","XLSX": .success
                default: .muted
                }
                #if os(iOS)
                if file.playableAudio {
                    AudioArtwork().frame(width:chat ? chatIconSize : 52,height:chat ? chatIconSize : 52)
                } else if file.hasThumbnail {
                    FileThumbnail(store:store,file:file).id(file).id(store.session?.id)
                } else {
                    extensionBadge(ext,tone:tone)
                }
                #else
                extensionBadge(ext,tone:tone)
                #endif
            } else {
                Image(systemName:"doc.text").dynamicTypeSize(...DynamicTypeSize.xxxLarge).frame(width:26)
                    #if os(iOS)
                    .frame(width:chat ? chatIconSize : nil,height:chat ? chatIconSize : nil)
                    #endif
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(file.displayName).fontWeight(chat || browser ? .semibold : nil)
                    #if os(iOS)
                    .lineLimit(largeText ? nil : (chat ? 1 : 2))
                    #else
                    .lineLimit(largeText ? nil : 2)
                    #endif
                    .truncationMode(.middle)
                let layout = largeText ? AnyLayout(VStackLayout(alignment:.leading,spacing:2)) : AnyLayout(HStackLayout())
                layout {
                    if case let .team(entry) = file { Text(entry.team).lineLimit(largeText ? nil : 1) }
                    if case let .workspace(entry) = file, entry.isResult { Text("结果文件") }
                    HStack {
                        Text(ext)
                        if let size = file.size { Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)) }
                    }
                    if browser, SaveDirectory.storedName(file.name) != nil {
                        Text("· " + file.name.prefix(6)).monospaced().accessibilityLabel("存储编号 " + file.name.prefix(6))
                    }
                    if showOrigin, let origin { Text(origin).lineLimit(largeText ? nil : 1) }
                }.foregroundStyle(Color.muted).font(.meta)
            }.multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:largeText)
            Spacer()
            if !inList && !browser { Image(systemName:chat && file.destination != nil ? "ellipsis" : "chevron.right").font(.meta).dynamicTypeSize(...DynamicTypeSize.xxxLarge) }
        }.frame(minHeight:browser || organized ? 54 : 44)
            .padding(.horizontal,8).padding(.vertical,chat ? 6 : 0)
            .contentShape(Rectangle())
            .background(chat ? Color.surface : (browser || organized ? Color.clear : Color.canvas), in: RoundedRectangle(cornerRadius:chat ? 12 : 8))
            .overlay { if chat { RoundedRectangle(cornerRadius:12).stroke(Color.line) } }
    }
    private func extensionBadge(_ ext:String,tone:Color) -> some View {
        #if os(iOS)
        let symbol: String? = switch ext {
        case "XLS", "XLSX", "CSV": "tablecells"
        case "MD": "chevron.left.forwardslash.chevron.right"
        case "TXT": "doc.plaintext"
        default: nil
        }
        let color: Color = ext == "MD" ? .blue : tone
        return VStack(spacing:2) {
            if let symbol { Image(systemName:symbol).font(.system(size:17,weight:.medium)) }
            Text(ext).font(.system(size:10,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.7)
        }
            .foregroundStyle(color)
            .frame(width:chatIconSize,height:chatIconSize)
            .background(color.opacity(0.1),in:RoundedRectangle(cornerRadius:8))
            .accessibilityHidden(true)
        #else
        Text(ext).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(tone)
            .frame(width:35,height:35)
            .background(tone.opacity(0.1),in:RoundedRectangle(cornerRadius:7))
            .accessibilityHidden(true)
        #endif
    }
}

enum PreviewLimit {
    static let sourceLimit = 2_000_000
    static func canDecode(_ ext: String, size: Int64) -> Bool {
        size <= sourceLimit || (["html", "htm"].contains(ext.lowercased()) && !exceeded(ext, size:size))
    }

    static func megabytes(_ ext: String) -> Int64 {
        switch ext.lowercased() {
        case "pdf", "ppt", "pptx": 50
        case "mp3", "wav", "flac", "m4a", "ogg", "aac": 64
        default: 5
        }
    }

    static func exceeded(_ ext: String, size: Int64?) -> Bool {
        (size ?? 0) > megabytes(ext) * 1024 * 1024
    }
}

enum FilePreviewIssue: Equatable {
    case denied, expiredSession, retry(String)

    init(_ error: Error, team: Bool) {
        switch error {
        case APIError.http(401,_) where team: self = .expiredSession
        case APIError.http(403,_): self = .denied
        case APIError.http(404,_): self = .retry("文件不存在或当前账号不可见。")
        case APIError.http(200..<300,_): self = .retry("文件下载不完整，请重新下载。")
        default: self = .retry(connectionMessage(error))
        }
    }
}

private struct PreviewContent: View {
    let url: URL
    let source: String?
    @State private var readable: String?
    @State private var mode = 0
    private var ext: String { url.pathExtension.lowercased() }

    static func isText(_ ext: String) -> Bool {
        ["md","markdown","txt","html","htm","json","yaml","yml","py","swift","js","ts","log","csv","tsv","sh","go","xml","patch","diff"].contains(ext)
    }

    var body: some View {
        if let source {
            let html = ["html","htm"].contains(ext)
            Tabs(labels: html ? (source.utf8.count > PreviewLimit.sourceLimit ? ["网页","正文"] : ["网页","正文","源码"]) : ["预览","源码"], selected: $mode)
            #if os(iOS)
            if html && mode == 0 { SafeHTML(source: source, readable: $readable) }
            else if html && mode == 1 {
                ScrollView {
                    Text(readable ?? "暂无可提取的正文。")
                        .frame(maxWidth: .infinity, alignment: .leading).lineSpacing(4).textSelection(.enabled)
                }
            } else { text(source) }
            #else
            text(source)
            #endif
        } else {
            #if os(iOS)
            if ext == "pdf" { PDFPages(url:url) }
            else if ["ppt","pptx"].contains(ext) { SlidesPreview(url:url) }
            else if ["html","htm"].contains(ext) { Text("网页编码不支持，请使用 UTF-8 格式。") }
            else if QLPreviewController.canPreview(url as NSURL) { QuickPreview(url: url) }
            else { Text("此格式无法预览。") }
            #else
            Text("请下载后打开")
            #endif
        }
    }

    private func text(_ value: String) -> some View {
        ScrollView {
            if mode == 0 && ["md","markdown"].contains(ext) {
                MarkdownContent(source:value).frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
            } else if mode == 0 && ext == "json" {
                Text(verbatim:formattedJSON(value)).font(.copy.monospaced())
                    .frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
            } else {
                Text(value).font(.copy.monospaced()).frame(maxWidth: .infinity,alignment: .leading).textSelection(.enabled)
            }
        }
    }
}

#if os(iOS)
struct DraftPreview: View {
    @Environment(\.verticalSizeClass) private var heightClass
    let file: Attachment
    @State private var local: FileDownload?
    @State private var failed = false
    private var tooLarge: Bool { PreviewLimit.exceeded(file.ext,size:Int64(file.data.count)) }

    private var wideSlides: Bool {
        heightClass == .compact && ["ppt","pptx"].contains(file.ext) && local != nil
    }

    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            if !wideSlides { Text("待发送附件").font(.meta).foregroundStyle(Color.muted) }
            if tooLarge {
                Text("文件超过 \(PreviewLimit.megabytes(file.ext)) MiB 预览上限。")
            } else if failed {
                Text("无法打开此附件，草稿已保留。")
            } else if let local {
                PreviewContent(url:local.url,source:source)
            } else { ProgressView("正在打开附件…") }
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            .padding(.horizontal,wideSlides ? 0 : 14)
            .background { if wideSlides { Color.canvas.ignoresSafeArea() } }
            .detailBar(file.name)
            .toolbar {
                if wideSlides {
                    ToolbarItem(placement:.topBarTrailing) {
                        Text("待发送").font(.meta).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .foregroundStyle(Color.muted).accessibilityLabel("待发送附件")
                    }
                }
            }
            .task(id:file.id) {
                guard !tooLarge else { return }
                do { local = try await file.localPreview() }
                catch { if !Task.isCancelled { failed = true } }
            }
    }

    private var source: String? {
        guard PreviewLimit.canDecode(file.ext,size:Int64(file.data.count)), PreviewContent.isText(file.ext) || file.mime.hasPrefix("text/") else { return nil }
        return String(data:file.data,encoding:.utf8)
    }
}
#endif

extension TeamFile {
    func isVisible(in teams: [Team]) -> Bool {
        teams.contains { $0.name == team && root == "teams/\($0.title)/shared/" }
    }
}

extension Team {
    func writeTarget(in teams: [Team], human: String) -> Team? {
        teams.first { $0.name == name && $0.title == title && $0.includes(human:human) }
    }
}

private struct DeniedPreview: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            ErrorBanner(text:"当前账号无权查看此文件。")
            Button("返回上一页") { dismiss() }.buttonStyle(ActionStyle(primary:false))
        }
    }
}

struct FilePreview: View {
    let store: AppStore
    let file: BrowserFile
    var origin: String?
    var target: ArtifactTarget?
    var onGalleryDownload: ((BrowserFile,FileDownload?) async -> Void)?

    var body: some View {
        // Removing the page also releases its temporary download and cancels any pending request.
        if case .team(let entry) = file, !entry.isVisible(in:store.teams) {
            DeniedPreview().padding(.horizontal,14).detailBar("文件预览")
        } else {
            FilePreviewPage(store:store,file:file,origin:origin,target:target,onGalleryDownload:onGalleryDownload)
                .id(file).id(store.session?.id)
        }
    }

}

private struct FilePreviewPage: View {
    @Environment(\.dynamicTypeSize) private var size
    let store: AppStore
    let file: BrowserFile
    let origin: String?
    let target: ArtifactTarget?
    let onGalleryDownload: ((BrowserFile,FileDownload?) async -> Void)?
    @State private var download: FileDownload?
    @State private var requestedOriginal = false
    @State private var source: String?
    @State private var failure: FilePreviewIssue?
    @State private var state: String?
    @State private var retry = 0
    @State private var saving = false
    @State private var confirmTeam: Team?
    @State private var saved: BrowserFile?
    @State private var sessionExpired = false
    private var writable: [Team] { store.teams.filter { $0.includes(human: store.profile?.name ?? "") } }
    private var ext: String { (file.name as NSString).pathExtension.lowercased() }

    #if os(iOS)
    @Environment(\.verticalSizeClass) private var heightClass
    @State private var showingActions = false
    private var wideSlides: Bool {
        guard heightClass == .compact, ["ppt","pptx"].contains(ext), let download else { return false }
        return failure == nil && !PreviewLimit.exceeded(ext,size:download.size)
    }
    private var hideDetails: Bool { wideSlides && !showingActions }
    #else
    private var hideDetails: Bool { false }
    #endif

    var body: some View {
        Group {
            #if os(iOS)
            if file.playableAudio, !PreviewLimit.exceeded(ext,size:download?.size), failure == nil {
                let name = (file.displayName as NSString).lastPathComponent
                InlineAudio(title:(name as NSString).deletingPathExtension,
                            details:{ AnyView(filePanel) }) {
                    if download == nil { await load() }
                    guard let download, !PreviewLimit.exceeded(ext,size:download.size) else { return nil }
                    return download
                }
            } else { filePanel }
            #else
            filePanel
            #endif
        }
        #if os(iOS)
        .toolbar {
            if wideSlides {
                ToolbarItem(placement:.topBarTrailing) {
                    Button("文件操作",systemImage:showingActions ? "xmark" : "ellipsis") {
                        showingActions.toggle()
                    }
                }
            }
        }
        .onChange(of:wideSlides) { _, _ in showingActions = false }
        #endif
        .task(id: retry) {
            #if os(iOS)
            // The player owns loading so its controls appear before the network round trip.
            if file.playableAudio {
                if retry > 0 { failure = nil }
                return
            }
            #endif
            if !file.isVideo && download == nil { await load() }
        }
        .onChange(of:store.session?.id) { _, id in
            guard id != nil else { return }
            if sessionExpired {
                sessionExpired = false
                state = "已重新验证，请再次选择要保存的团队。"
            }
        }
    }

    private var filePanel: some View {
        Group {
            VStack(alignment: .leading, spacing: 6) {
                if !hideDetails {
                    HStack {
                        let label = origin.map { "节点 / " + $0 } ?? file.source
                        let bytes = file.size.map { ByteCountFormatter.string(fromByteCount:$0,countStyle:.file) }
                        if let target, let parent = target.task(in:store.tasks) {
                            let short = target.nodeID == nil ? "所属任务" : "所属节点"
                            let title = target.nodeID == nil ? "任务 / " + parent.title : label
                            NavigationLink {
                                if let task = target.task(in:store.tasks) {
                                    TaskDetailView(store:store,task:task,entry:target)
                                } else { Text("任务已不可访问") }
                            } label: {
                                HStack(spacing:4) {
                                    Text(size.isAccessibilitySize ? short : title).lineLimit(2).multilineTextAlignment(.leading)
                                    Image(systemName:"chevron.right").dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                }.frame(minHeight:44).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityIdentifier("artifact.origin")
                            .accessibilityLabel(title).accessibilityHint("打开" + short)
                            Spacer()
                            if let bytes { Text(bytes) }
                        } else {
                            ViewThatFits(in:.horizontal) {
                                HStack(spacing:0) {
                                    Text(label)
                                    Spacer(minLength:12)
                                    if let bytes { Text(bytes).accessibilityIdentifier("preview.bytes") }
                                }
                                VStack(alignment:.leading,spacing:2) {
                                    ScrollView(.horizontal) { Text(label).fixedSize() }
                                    if let bytes { Text(bytes).accessibilityIdentifier("preview.bytes") }
                                }
                            }
                        }
                    }.font(.meta).foregroundStyle(Color.muted)
                    if file.displayName != file.name || file.name.contains("/") {
                        VStack(alignment:.leading,spacing:3) {
                            Text("存储文件名").foregroundStyle(Color.muted)
                            Text(file.name).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                        }.font(.meta).padding(.vertical,6)
                    }
                }
                if sessionExpired { Text("登录已过期，请重新登录工作区。") }
                if file.isVideo {
                    #if os(iOS)
                    ChatVideoAttachment(store:store,file:file,sourceTask:target?.task(in:store.tasks),autoPlay:true)
                    #endif
                } else if let failure {
                    switch failure {
                    case .denied:
                        DeniedPreview()
                    case .expiredSession:
                        Text("登录已过期，请重新登录工作区。")
                    case .retry(let message):
                        ErrorBanner(text:message)
                        Button("重试") { retry += 1 }.buttonStyle(ActionStyle(primary:false))
                    }
                } else if let download {
                    let url = download.url
                    if PreviewLimit.exceeded(ext,size:download.size) {
                        Label("已下载原件，文件超过预览上限。",systemImage:"arrow.down.doc")
                    } else {
                        #if os(iOS)
                        if !file.playableAudio { PreviewContent(url:url,source:source) }
                        #else
                        PreviewContent(url:url,source:source)
                        #endif
                    }
                    Spacer(minLength:0)
                    if let saved {
                        NavigationLink { FilePreview(store:store,file:saved) } label: {
                            Label("已保存至 " + saved.source + "，点此打开", systemImage:"checkmark.circle")
                                .frame(minHeight:44)
                        }
                    } else if let state { Text(state).font(.meta) }
                    if !hideDetails {
                        HStack {
                            ShareLink(item:url) {
                                Label(size.isAccessibilitySize && file.destination != nil ? "分享" : "下载或分享",
                                      systemImage:"square.and.arrow.up")
                                    .accessibilityLabel("下载或分享")
                                    .frame(minHeight:44).contentShape(Rectangle())
                            }
                            Spacer()
                            if file.destination != nil {
                                Menu {
                                    Button("保存到我的文件") { Task { await save(url) } }
                                    if !writable.isEmpty {
                                        Section("保存到团队文件区") {
                                            ForEach(writable) { team in
                                                Button(team.title) { confirmTeam = team }
                                            }
                                        }
                                    }
                                } label: {
                                    Text(saving ? "保存中…" : size.isAccessibilitySize ? "保存" : "保存到文件区")
                                        .accessibilityLabel(saving ? "保存中…" : "保存到文件区")
                                        .foregroundStyle(Color.rgb(0x22252A))
                                        .padding(.horizontal,10).padding(.vertical,6)
                                        .background(Color.actionPrimary,in:RoundedRectangle(cornerRadius:8))
                                        .frame(minHeight:44)
                                }.disabled(saving)
                                .alert("保存后团队成员可见",isPresented:Binding(get:{ confirmTeam != nil },set:{ if !$0 { confirmTeam = nil } }),
                                                    presenting:confirmTeam) { team in
                                    Button("保存到 " + team.title) { Task { await save(url, team:team) } }
                                    Button("取消", role:.cancel) {}
                                }
                            }
                        }
                    }
                } else if PreviewLimit.exceeded(ext,size:file.size) && !requestedOriginal {
                    Label("文件超过 \(PreviewLimit.megabytes(ext)) MiB 预览上限",systemImage:"doc")
                    Button("下载原件") { requestedOriginal = true; retry += 1 }
                        .buttonStyle(ActionStyle(primary:false))
                } else { ProgressView(requestedOriginal ? "正在下载原件…" : "正在加载…") }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, hideDetails ? 0 : 14)
                .background { if hideDetails { Color.canvas.ignoresSafeArea() } }
                .detailBar((file.displayName as NSString).lastPathComponent)
        }
    }

    private func load() async {
        guard let s = store.session else { return }
        failure = nil
        guard requestedOriginal || !PreviewLimit.exceeded(ext,size:file.size) else { return }
        do {
            guard let result = try await file.original(in:store,session:s) else { return }
            if !PreviewLimit.exceeded(ext,size:result.size),
               PreviewContent.isText(ext) {
                if PreviewLimit.canDecode(ext,size:result.size) {
                    source = try? String(contentsOf:result.url,encoding:.utf8)
                } else { state = "文件较大，已关闭源码模式。" }
            }
            download = result
            await onGalleryDownload?(file,result)
        } catch {
            guard !Task.isCancelled, store.session?.id == s.id else { return }
            if case APIError.http(let status,_) = error, [401,403,404].contains(status) {
                await onGalleryDownload?(file,nil)
            }
            if case .team = file { failure = FilePreviewIssue(error,team:true) }
            else { failure = FilePreviewIssue(error,team:false) }
        }
    }

    private func save(_ url: URL, team: Team? = nil) async {
        guard !saving, let s = store.session, let owner = store.profile?.name, let directory = file.destination else { return }
        saving = true
        saved = nil
        state = "正在保存到 " + (team?.title ?? "个人文件") + " / " + directory.rawValue
        defer { saving = false }
        do {
            let data = try Data(contentsOf:url,options:.mappedIfSafe)
            let mime = UTType(filenameExtension:ext)?.preferredMIMEType ?? "application/octet-stream"
            if let team {
                guard let current = team.writeTarget(in:store.teams,human:owner) else {
                    state = "团队目录或写入权限已变化，未保存。"
                    return
                }
                let entry = try await store.api.saveToTeam(s,team:current,human:owner,directory:directory,name:url.lastPathComponent,data:data,mime:mime)
                guard store.session?.id == s.id, entry.isVisible(in:store.teams) else {
                    state = "已保存，但当前无法访问该团队目录。"
                    return
                }
                saved = .team(entry)
            } else {
                saved = .workspace(try await store.api.saveToPersonal(s,human:owner,directory:directory,name:url.lastPathComponent,data:data,mime:mime))
            }
        } catch {
            if team != nil, case APIError.http(401, _) = error {
                sessionExpired = true
                state = "账号验证失败，请重新登录后再保存。"
            } else { state = error.localizedDescription }
        }
    }
}

#if os(iOS)
struct QuickPreview: UIViewControllerRepresentable {
    let url: URL
    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(_ url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { url as NSURL }
    }
    func makeCoordinator() -> Coordinator { Coordinator(url) }
    func makeUIViewController(context: Context) -> QLPreviewController {
        let view = QLPreviewController()
        view.dataSource = context.coordinator
        return view
    }
    func updateUIViewController(_ view: QLPreviewController, context: Context) {}
}

private struct SafeHTML: UIViewRepresentable {
    let source: String
    @Binding var readable: String?

    final class Coordinator: NSObject, WKNavigationDelegate {
        let output: Binding<String?>
        init(_ output: Binding<String?>) { self.output = output }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(action.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            // Read only the rendered text in an isolated world, never enable document scripts.
            // Static snapshots can retain a full-screen loading mask after scripts are disabled.
            webView.evaluateJavaScript(staticPageText, in: nil, in: .defaultClient) { [weak self] result in
                if case .success(let value) = result, let text = value as? String, !text.isEmpty {
                    self?.output.wrappedValue = text
                }
            }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator($readable) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.loadHTMLString("""
        <!doctype html>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; form-action 'none'; base-uri 'none'">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        \(source)
        <style>:lang(zh):not(code, pre, svg *) { font-family: "PingFang SC", "Hiragino Sans GB", system-ui, sans-serif !important }</style>
        """, baseURL: nil)
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
#endif
