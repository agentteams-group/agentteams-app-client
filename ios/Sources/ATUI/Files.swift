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
    @State private var folder: [String] = []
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
                Button { grid.toggle() } label: {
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
            ScrollView {
                let items = entries.filter { search.isEmpty || (folder + [$0.name]).joined(separator: "/").localizedCaseInsensitiveContains(search) }
                if items.isEmpty && !loading && failure == nil { Text(search.isEmpty ? "此目录为空" : "当前目录没有匹配文件").padding() }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: grid ? 2 : 1), spacing: 8) {
                    ForEach(items) { entry in
                        if entry.type == "directory" {
                            Button { folder.append(entry.name) } label: {
                                Label(entry.name, systemImage: "folder").frame(maxWidth: .infinity, minHeight: 44,alignment: .leading)
                            }
                        } else {
                            let file = WorkspaceFile(name: entry.name, source: .personal(owner: owner, folder: folder), size: entry.size)
                            if let pick {
                                Button { pick(file) } label: {
                                    Label(file.name, systemImage: "paperclip").frame(maxWidth: .infinity,minHeight: 44,alignment: .leading)
                                }
                            } else { FileRow(store: store, file: file) }
                        }
                    }
                }
            }.refreshable { await load() }
        }.padding(.horizontal, 14).task(id: folder) { await load() }
    }

    private func load() async {
        guard let s = store.session, !owner.isEmpty else { return }
        loading = true; failure = nil; entries = []
        let requested = folder
        defer { if requested == folder { loading = false } }
        do {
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
    @State private var files: [String: [WorkspaceFile]] = [:]
    @State private var errors: [String: String] = [:]
    @State private var retry = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Menu(team.isEmpty ? "全部团队" : team) {
                    Button("全部团队") { team = "" }
                    ForEach(store.teams) { item in Button(item.title) { team = item.name } }
                }
                Menu(kind.isEmpty ? "全部格式" : kind) {
                    Button("全部格式") { kind = "" }
                    ForEach(Set(files.values.flatMap { $0.map { ($0.name as NSString).pathExtension.lowercased() } }).sorted(), id: \.self) { ext in
                        Button(ext) { kind = ext }
                    }
                }
                Spacer()
                Button(byName ? "按名称" : "任务顺序") { byName.toggle() }
                Button { retry += 1 } label: { Image(systemName: "arrow.clockwise").frame(width: 44,height: 44) }.accessibilityLabel("刷新产物")
            }.frame(minHeight: 44)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 9) {
                    ForEach(store.tasks.filter { team.isEmpty || $0.teamID == team }) { task in
                        let rows = files[task.id] ?? []
                        let matches = rows.filter { kind.isEmpty || ($0.name as NSString).pathExtension.lowercased() == kind }
                        if !matches.isEmpty || errors[task.id] != nil || files[task.id] == nil {
                            Button { store.path.append(.task(task.id)) } label: {
                                Text(task.projectTitle + "  ›  " + task.title).font(.bar).multilineTextAlignment(.leading).frame(minHeight: 44)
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
            errors = [:]
            for task in store.tasks {
                guard !Task.isCancelled else { return }
                do {
                    let list = try await store.api.detail(ArtifactList.self, s, task: task, part: "files")
                    var artifacts = list.files ?? []
                    if let snapshot = try? await store.api.detail(TaskSnapshot.self, s, task: task) {
                        artifacts += snapshot.task.artifacts ?? []
                    }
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
                        Tabs(labels: ["预览","源码"], selected: $mode)
                        #if os(iOS)
                        if mode == 0 && ["html","htm"].contains(ext) { SafeHTML(source: source) }
                        else { text(source) }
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
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .zero, configuration: config)
        view.loadHTMLString("""
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        \(source)
        """, baseURL: nil)
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
#endif
