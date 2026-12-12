import SwiftUI
import ATCore
import UniformTypeIdentifiers
#if os(iOS)
import QuickLook
import WebKit
#endif

struct FileRow: View {
    let store: AppStore
    let file: BrowserFile
    private var imageURI: String?
    private var inList = false
    init(store: AppStore, file: WorkspaceFile, imageURI: String? = nil, inList: Bool = false) {
        self.inList = inList
        self.store = store; self.file = .workspace(file); self.imageURI = imageURI
    }
    init(store: AppStore, item: BrowserFile) { self.store = store; file = item }
    var body: some View {
        NavigationLink { FilePreview(store:store,file:file) } label: {
            if let imageURI {
                VStack(alignment:.leading,spacing:4) {
                    ImageThumbnail(source:.matrix(store,imageURI)).frame(width:174,height:138)
                        .background(Color.canvas,in:RoundedRectangle(cornerRadius:10))
                    Text(file.name).font(.meta).lineLimit(1).truncationMode(.middle).frame(maxWidth:174)
                }.accessibilityElement(children:.combine).accessibilityLabel("查看原图 " + file.name)
            } else { metadata }
        }.buttonStyle(.plain)
    }

    private var metadata: some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.text").frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.displayName).lineLimit(2).truncationMode(.middle).multilineTextAlignment(.leading)
                HStack {
                    if case let .team(entry) = file { Text(entry.team).lineLimit(1) }
                    Text((file.name as NSString).pathExtension.uppercased())
                    if let size = file.size { Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)) }
                }.foregroundStyle(Color.muted).font(.meta)
            }
            Spacer()
            if !inList { Image(systemName: "chevron.right").font(.meta) }
        }.frame(minHeight: 44).padding(.horizontal, 8).background(Color.canvas, in: RoundedRectangle(cornerRadius: 8))
    }
}

struct Artifacts: View {
    let store: AppStore
    @State private var team = ""
    @State private var kind = ""
    @State private var byName = false
    @State private var selectedProject: String?
    @State private var dates: [String: String] = [:]
    @State private var files: [String: [WorkspaceFile]] = [:]
    @State private var errors: [String: String] = [:]
    @State private var retry = 0
    @State private var loaded: [String]?
    private var revision: [String] { store.tasks.flatMap { [$0.id, $0.status] } + [String(retry)] }

    private func scope(_ task: BoardTask) -> String { (task.teamID ?? "") + "/" + task.projectID }
    private var filtered: [BoardTask] {
        store.tasks.filter {
            (team.isEmpty || $0.teamID == team) && (selectedProject == nil || scope($0) == selectedProject)
        }.sorted {
            if byName { return $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            return (dates[$0.id] ?? "", $0.id) > (dates[$1.id] ?? "", $1.id)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Menu(team.isEmpty ? "全部团队" : team) {
                    Button("全部团队") { team = ""; selectedProject = nil }
                    ForEach(store.teams) { item in Button(item.title) { team = item.name; selectedProject = nil } }
                }
                Menu(kind.isEmpty ? "全部格式" : kind) {
                    Button("全部格式") { kind = "" }
                    ForEach(Set(files.values.flatMap { $0.map { ($0.name as NSString).pathExtension.lowercased() } }).sorted(), id: \.self) { ext in
                        Button(ext) { kind = ext }
                    }
                }
                Spacer()
                Button(byName ? "按名称" : "按任务时间") { byName.toggle() }
                Button { retry += 1 } label: { Image(systemName: "arrow.clockwise").frame(width: 44,height: 44) }.accessibilityLabel("刷新产物")
            }.frame(minHeight: 44)
            if let selectedProject {
                HStack {
                    Button("全部产物") { self.selectedProject = nil }.frame(minHeight: 44)
                    Image(systemName: "chevron.right")
                    Text(filtered.first?.projectTitle ?? selectedProject)
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 9) {
                    if filtered.isEmpty { Text("暂无匹配任务").foregroundStyle(Color.muted) }
                    ForEach(filtered) { task in
                        let rows = files[task.id] ?? []
                        let matches = rows.filter { kind.isEmpty || ($0.name as NSString).pathExtension.lowercased() == kind }
                        if !matches.isEmpty || errors[task.id] != nil || files[task.id] == nil {
                            VStack(alignment: .leading, spacing: 0) {
                                if selectedProject == nil {
                                    Button { selectedProject = scope(task) } label: {
                                        Label(task.projectTitle.isEmpty ? "独立任务" : task.projectTitle, systemImage: "folder")
                                            .font(.meta).foregroundStyle(Color.muted).frame(minHeight: 44)
                                    }
                                }
                                Button { store.path.append(.task(task.id)) } label: {
                                    Text(task.title).font(.bar).multilineTextAlignment(.leading).frame(minHeight: 44)
                                }
                                if let date = dates[task.id] { Text(date.prefix(10)).font(.meta).foregroundStyle(Color.muted) }
                            }
                            if let error = errors[task.id] { ErrorBanner(text: error) }
                            else if files[task.id] == nil { ProgressView() }
                            ForEach(byName ? matches.sorted { $0.name < $1.name } : matches) { file in FileRow(store: store, file: file) }
                        }
                    }
                }
            }
        }.padding(.horizontal, 14)
        .task(id: revision) {
            guard let s = store.session, loaded != revision else { return }
            loaded = nil
            errors = [:]; files = [:]; dates = [:]
            for task in store.tasks {
                guard !Task.isCancelled else { return }
                do {
                    let list = try await store.api.detail(ArtifactList.self, s, task: task, part: "files")
                    var artifacts = list.files ?? []
                    if let snapshot = try? await store.api.detail(TaskSnapshot.self, s, task: task) {
                        artifacts += snapshot.task.artifacts ?? []
                    }
                    guard !Task.isCancelled else { return }
                    if let meta = try? await store.api.detail([String:JSONValue].self, s, task: task, part: "meta") {
                        dates[task.id] = meta["completed_at"]?.string ?? meta["created_at"]?.string
                    }
                    guard !Task.isCancelled, store.session?.id == s.id else { return }
                    var seen = Set<WorkspaceFile>()
                    files[task.id] = artifacts.map { $0.file(task: task.taskID, team: task.teamID) }.filter { seen.insert($0).inserted }
                } catch { if !Task.isCancelled { errors[task.id] = error.localizedDescription } }
            }
            if !Task.isCancelled { loaded = revision }
        }
    }
}

enum PreviewLimit {
    static func megabytes(_ ext: String) -> Int64 {
        ["pdf","ppt","pptx"].contains(ext.lowercased()) ? 50 : 5
    }

    static func exceeded(_ ext: String, size: Int64?) -> Bool {
        (size ?? 0) > megabytes(ext) * 1024 * 1024
    }
}

private struct FilePreview: View {
    let store: AppStore
    let file: BrowserFile
    @State private var download: FileDownload?
    @State private var requestedOriginal = false
    @State private var source: String?
    @State private var readable: String?
    @State private var failure: String?
    @State private var state: String?
    @State private var retry = 0
    @State private var saving = false
    @State private var confirmTeam: Team?
    @State private var saved: BrowserFile?
    @State private var linkDashboard = false
    private var writable: [Team] { store.teams.filter { $0.includes(human: store.profile?.name ?? "") } }
    @State private var mode = 0
    private var ext: String { (file.name as NSString).pathExtension.lowercased() }

    var body: some View {
        Group {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(file.source).lineLimit(2)
                    Spacer()
                    if let size = file.size { Text(ByteCountFormatter.string(fromByteCount:size,countStyle:.file)) }
                }.font(.meta).foregroundStyle(Color.muted)
                if file.displayName != file.name || file.name.contains("/") {
                    DisclosureGroup("存储文件名") { Text(file.name).textSelection(.enabled) }.font(.meta)
                }
                if linkDashboard { DashboardConnection(store:store) }
                if let failure {
                    ErrorBanner(text: failure)
                    Button("重试") { retry += 1 }.buttonStyle(ActionStyle(primary: false))
                } else if let download {
                    let url = download.url
                    if PreviewLimit.exceeded(ext,size:download.size) {
                        Label("已下载原件，文件超过预览上限。",systemImage:"arrow.down.doc")
                    } else if let source {
                        let html = ["html","htm"].contains(ext)
                        Tabs(labels: html ? ["网页","正文","源码"] : ["预览","源码"], selected: $mode)
                        #if os(iOS)
                        if html && mode == 0 { SafeHTML(source: source, readable: $readable) }
                        else if html && mode == 1 {
                            ScrollView {
                                Text(readable ?? "暂无可提取的正文，请切换至源码。")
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
                        else if ["html","htm"].contains(ext) { Text("网页过大或编码不支持，请下载后打开。") }
                        else if QLPreviewController.canPreview(url as NSURL) { QuickPreview(url: url) }
                        else { Text("此格式无法预览，请下载后打开。") }
                        #else
                        Text("请下载后打开")
                        #endif
                    }
                    Spacer(minLength:0)
                    if let saved {
                        NavigationLink { FilePreview(store:store,file:saved) } label: {
                            Label("已保存至 " + saved.source + "，点此打开", systemImage:"checkmark.circle")
                                .frame(minHeight:44)
                        }
                    } else if let state { Text(state).font(.meta) }
                    HStack {
                        ShareLink(item:url) { Label("下载或分享",systemImage:"square.and.arrow.up") }.frame(minHeight:44)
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
                                Text(saving ? "保存中…" : "保存到文件区").foregroundStyle(Color.rgb(0x22252A))
                                    .padding(.horizontal,10).padding(.vertical,6)
                                    .background(Color.lime,in:RoundedRectangle(cornerRadius:8))
                                    .frame(minHeight:44)
                            }.disabled(saving)
                            .confirmationDialog("保存后团队成员可见",isPresented:Binding(get:{ confirmTeam != nil },set:{ if !$0 { confirmTeam = nil } }),
                                                titleVisibility:.visible,presenting:confirmTeam) { team in
                                Button("保存到 " + team.title) { Task { await save(url, team:team) } }
                                Button("取消", role:.cancel) {}
                            }
                        }
                    }
                } else if PreviewLimit.exceeded(ext,size:file.size) && !requestedOriginal {
                    Label("文件超过 \(PreviewLimit.megabytes(ext)) MiB 预览上限",systemImage:"doc")
                    Button("下载原件") { requestedOriginal = true; retry += 1 }
                        .buttonStyle(ActionStyle(primary:false))
                } else { ProgressView(requestedOriginal ? "正在下载原件…" : "正在加载…") }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, 14).detailBar((file.displayName as NSString).lastPathComponent)
        }.task(id: retry) { if download == nil { await load() } }
        .onChange(of:store.session?.dashboardID) { _, _ in linkDashboard = false; if download == nil { retry += 1 } }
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

    private func load() async {
        guard let s = store.session else { return }
        failure = nil
        guard requestedOriginal || !PreviewLimit.exceeded(ext,size:file.size) else { return }
        do {
            let result: FileDownload
            switch file {
            case let .workspace(entry): result = try await store.api.localFile(s,file:entry)
            case let .team(entry): result = try await store.api.localFile(s,file:entry)
            }
            guard !Task.isCancelled, store.session?.id == s.id else { return }
            if !PreviewLimit.exceeded(ext,size:result.size),
               ["md","markdown","txt","html","htm","json","yaml","yml","py","swift","js","ts","log","csv","sh","go","xml","patch","diff"].contains(ext) {
                if result.size <= 2_000_000 {
                    source = try? String(contentsOf:result.url,encoding:.utf8)
                } else { state = "文件较大，已关闭源码模式。" }
            }
            download = result
        } catch {
            guard !Task.isCancelled, store.session?.id == s.id else { return }
            if case .team = file, case APIError.http(401, _) = error { linkDashboard = true }
            if case APIError.http(404, _) = error { failure = "找不到该文件，请返回列表刷新。" }
            else { failure = connectionMessage(error) }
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
                saved = .team(try await store.api.saveToTeam(s,team:team,human:owner,directory:directory,name:url.lastPathComponent,data:data,mime:mime))
            } else {
                saved = .workspace(try await store.api.saveToPersonal(s,human:owner,directory:directory,name:url.lastPathComponent,data:data,mime:mime))
            }
        } catch {
            if team != nil, case APIError.http(401, _) = error { linkDashboard = true }
            state = error.localizedDescription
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
            webView.evaluateJavaScript("document.body.innerText", in: nil, in: .defaultClient) { [weak self] result in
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
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        \(source)
        <style>:lang(zh):not(code, pre, svg *) { font-family: "PingFang SC", "Hiragino Sans GB", system-ui, sans-serif !important }</style>
        """, baseURL: nil)
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
#endif
