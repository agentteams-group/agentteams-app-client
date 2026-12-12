import SwiftUI
import ATCore
import UniformTypeIdentifiers
#if os(iOS)
import QuickLook
import WebKit
#endif

struct FileRow: View {
    let store: AppStore
    let file: WorkspaceFile
    @State private var preview = false
    var body: some View {
        Button { preview = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "doc.text").frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.name).lineLimit(2).multilineTextAlignment(.leading)
                    HStack {
                        Text((file.name as NSString).pathExtension.uppercased())
                        if let size = file.size { Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)) }
                    }.foregroundStyle(Color.muted).font(.meta)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.meta)
            }.frame(minHeight: 44).padding(.horizontal, 8).background(Color.canvas, in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain).sheet(isPresented: $preview) { FilePreview(store: store, file: file) }
    }
}

struct PersonalFiles: View {
    let store: AppStore
    var pick: ((WorkspaceFile) -> Void)?
    @State private var pickerFolder: [String] = []
    private var folder: [String] {
        get { pick == nil ? store.fileFolder : pickerFolder }
        nonmutating set { if pick == nil { store.fileFolder = newValue } else { pickerFolder = newValue } }
    }
    @State private var tree = false
    @State private var allFiles: [WorkspaceFile] = []
    @State private var expanded = Set<String>()
    @State private var entries: [Directory.Entry] = []
    @State private var search = ""
    @State private var grid = false
    @State private var loading = false
    @State private var failure: String?
    private var owner: String { store.profile?.name ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                TextField("搜索文件名或路径", text: $search).textFieldStyle(.plain)
                Button { tree.toggle(); grid = false } label: {
                    Image(systemName: tree ? "list.bullet" : "list.bullet.indent").frame(width: 44, height: 44)
                }.accessibilityLabel(tree ? "目录列表" : "目录树")
                Button { grid.toggle(); tree = false } label: {
                    Image(systemName: grid ? "list.bullet" : "square.grid.2x2").frame(width: 44,height: 44)
                }.accessibilityLabel(grid ? "列表" : "网格")
            }
            ScrollView(.horizontal) {
                HStack {
                    Button("个人文件") { folder = [] }.frame(minHeight: 44)
                    ForEach(folder.indices, id: \.self) { index in
                        Image(systemName: "chevron.right")
                        Button(folder[index]) { folder = Array(folder.prefix(index + 1)) }.frame(minHeight: 44)
                    }
                }
            }
            if loading { ProgressView("读取中…") }
            if let failure {
                ErrorBanner(text: failure)
                Button("重试") { Task { await load() } }.buttonStyle(ActionStyle(primary: false))
            }
            if tree || !search.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        if search.isEmpty {
                            folders(folder)
                        } else {
                            let matches = allFiles.filter { $0.path.dropFirst(3).joined(separator: "/").localizedCaseInsensitiveContains(search) }
                            if !loading && matches.isEmpty { Text("个人文件中没有匹配项").foregroundStyle(Color.muted) }
                            ForEach(matches) { file in
                                Text(file.path.dropFirst(3).dropLast().joined(separator: "/")).font(.meta).foregroundStyle(Color.muted)
                                row(file)
                            }
                        }
                    }
                }.refreshable { await load() }
            } else {
                ScrollView {
                    let items = entries
                    if items.isEmpty && !loading && failure == nil { Text("此目录为空").padding() }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: grid ? 2 : 1), spacing: 8) {
                        ForEach(items) { entry in
                            if entry.type == "directory" {
                                Button { folder.append(entry.name) } label: {
                                    Label(entry.name, systemImage: "folder").frame(maxWidth: .infinity, minHeight: 44,alignment: .leading)
                                }
                            } else {
                                let file = WorkspaceFile(name: entry.name, source: .personal(owner: owner, folder: folder), size: entry.size)
                                row(file)
                            }
                        }
                    }
                }.refreshable { await load() }
            }
        }.padding(.horizontal, 14).task(id: folder + [tree || !search.isEmpty ? "recursive" : "directory"]) { await load() }
    }

    @ViewBuilder private func row(_ file: WorkspaceFile) -> some View {
        if let pick {
            Button { pick(file) } label: {
                Label(file.name, systemImage: "paperclip").frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
        } else { FileRow(store: store, file: file) }
    }

    private func folders(_ prefix: [String]) -> AnyView {
        let files = allFiles.filter { $0.path.dropFirst(3).starts(with: prefix) }
        let depth = 3 + prefix.count
        let children = Set(files.filter { $0.path.count > depth + 1 }.map { $0.path[depth] })
        return AnyView(VStack(alignment: .leading, spacing: 5) {
            ForEach(children.sorted(), id: \.self) { name in
                let child = prefix + [name]
                let key = child.joined(separator: "/")
                Button {
                    if expanded.contains(key) { expanded.remove(key) } else { expanded.insert(key) }
                } label: {
                    Label(name, systemImage: expanded.contains(key) ? "folder.fill" : "folder").frame(minHeight: 44)
                }
                if expanded.contains(key) { folders(child).padding(.leading, 12) }
            }
            ForEach(files.filter { $0.path.count == depth + 1 }) { row($0) }
        })
    }

    private func load() async {
        guard let s = store.session, !owner.isEmpty else { return }
        loading = true; failure = nil
        let requested = folder
        defer { if requested == folder { loading = false } }
        do {
            if tree || !search.isEmpty {
                var result: [WorkspaceFile] = []
                var query = ["recursive":"1"]
                var cursors = Set<String>()
                while true {
                    let page = try await store.api.request(FilePage.self, server: s.controller, path: ["api","v1","humans",owner,"files"],
                                                           token: s.accessToken, query: query)
                    guard s.id == store.session?.id, !Task.isCancelled else { return }
                    result += page.entries.compactMap { $0.file(owner: owner) }
                    guard let next = page.nextKey, !next.isEmpty, cursors.insert(next).inserted else { break }
                    query["cursor"] = next
                }
                allFiles = result
                return
            }
            entries = []
            let directory = try await store.api.request(Directory.self, server: s.controller,
                path: ["api","v1","humans",owner,"files"] + folder, token: s.accessToken, query: folder.isEmpty ? [:] : ["list":"1"])
            guard requested == folder, !Task.isCancelled else { return }
            entries = (directory.entries ?? []).filter { WorkspaceFile.safeName($0.name) }
        } catch { if requested == folder && !Task.isCancelled { failure = error.localizedDescription } }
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
        .task(id: store.tasks.map { $0.id + $0.status } + [String(retry)]) {
            guard let s = store.session else { return }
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
        }
    }
}

private struct FilePreview: View {
    let store: AppStore
    let file: WorkspaceFile
    @State private var url: URL?
    @State private var source: String?
    @State private var readable: String?
    @State private var failure: String?
    @State private var state: String?
    @State private var retry = 0
    @State private var saving = false
    @State private var mode = 0
    @Environment(\.dismiss) private var dismiss
    private var ext: String { (file.name as NSString).pathExtension.lowercased() }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 6) {
                if let size = file.size { Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)).font(.meta) }
                if let failure {
                    ErrorBanner(text: failure)
                    Button("重试") { retry += 1 }.buttonStyle(ActionStyle(primary: false))
                } else if let url {
                    if let source {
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
                        if QLPreviewController.canPreview(url as NSURL) { QuickPreview(url: url) }
                        else { Text("此格式无法预览，请下载后打开。") }
                        #else
                        Text("请下载后打开")
                        #endif
                    }
                    if let state { Text(state).font(.meta) }
                    HStack {
                        ShareLink(item: url) { Label("下载或分享", systemImage: "square.and.arrow.up") }.frame(minHeight: 44)
                        Spacer()
                        if case .personal = file.source {} else {
                            Button(saving ? "保存中…" : "保存到个人文件") { Task { await save(url) } }
                                .buttonStyle(ActionStyle()).disabled(saving)
                        }
                    }
                } else { ProgressView("正在加载…") }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, 14).detailBar(file.name).toolbar { Button("完成") { dismiss() } }
        }.task(id: retry) { await load() }
        .onDisappear { if let url { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) } }
    }

    private func text(_ value: String) -> some View {
        ScrollView {
            if mode == 0 && ["md","markdown"].contains(ext) {
                LazyVStack(alignment: .leading, spacing: 6) {
                    let lines = value.components(separatedBy: "\n")
                    ForEach(lines.indices, id: \.self) { index in
                        let row = lines[index]
                        let hashes = row.prefix { $0 == "#" }.count
                        if hashes > 0 && hashes < 7 && row.dropFirst(hashes).first == " " {
                            Text(String(row.dropFirst(hashes+1))).font(.bar.weight(.semibold)).padding(.top, 6)
                        } else {
                            let inline = try? AttributedString(markdown: row, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
                            Text(inline ?? AttributedString(row))
                        }
                    }
                }.textSelection(.enabled)
            } else {
                Text(value).font(.copy.monospaced()).frame(maxWidth: .infinity,alignment: .leading).textSelection(.enabled)
            }
        }
    }

    private func load() async {
        guard let s = store.session else { return }
        failure = nil
        do {
            guard WorkspaceFile.safeName(file.name) else { throw APIError.invalidAddress }
            let data = try await store.api.data(s, file: file)
            guard !Task.isCancelled, store.session?.id == s.id else { return }
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let local = directory.appendingPathComponent(file.name)
            try data.write(to: local, options: .atomic)
            if ["md","markdown","txt","html","htm","json","yaml","yml","py","swift","js","ts","log","csv","sh","go","xml"].contains(ext) {
                if data.count <= 2_000_000 { source = String(data: data, encoding: .utf8) }
                else { state = "文件较大，已关闭源码模式。" }
            }
            url = local
        } catch { failure = error.localizedDescription }
    }

    private func save(_ url: URL) async {
        guard let s = store.session, let owner = store.profile?.name else { return }
        saving = true
        defer { saving = false }
        do {
            let directory = try await store.api.request(Directory.self, server: s.controller,
                path: ["api","v1","humans",owner,"files"], token: s.accessToken)
            let duplicate = directory.entries?.contains { $0.name == file.name } == true
            let name = duplicate ? UUID().uuidString.prefix(8) + "-" + file.name : file.name
            _ = try await store.api.bytes(s, path: ["humans",owner,"files",String(name)], data: Data(contentsOf: url),
                                          mime: UTType(filenameExtension: ext)?.preferredMIMEType ?? "application/octet-stream", createOnly: true)
            state = "已保存至个人文件 / " + name
        } catch { state = error.localizedDescription }
    }
}

#if os(iOS)
private struct QuickPreview: UIViewControllerRepresentable {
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
