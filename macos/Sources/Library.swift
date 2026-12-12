import SwiftUI
import ATCore
import Quartz
import PDFKit
import WebKit

struct FileRow: View {
    let file: WorkFile
    let action: ()->Void
    var body: some View {
        Button(action:action) {
            HStack(spacing:11) {
                Image(systemName:file.directory ? "folder" : "doc.text").frame(width:31,height:32)
                    .background(Color.canvas,in:RoundedRectangle(cornerRadius:7))
                VStack(alignment:.leading,spacing:3) {
                    Text(file.name).lineLimit(1).truncationMode(.middle)
                    if !file.directory { Text(file.detail).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
            }.padding(.vertical,5).contentShape(Rectangle())
        }.buttonStyle(.plain).help(file.path)
    }
}

struct Library: View {
    @Bindable var store: Workspace
    let outputs: Bool
    var choose: ((WorkFile)->Void)? = nil
    @State private var files: [WorkFile] = []
    @State private var loading = false
    @State private var failure: String?
    @State private var search = ""
    @State private var format = ""
    @State private var layout = "列表"
    @State private var byName = true
    @State private var teamFilter = ""
    var team: String { outputs ? teamFilter : store.work.team }
    var prefix: String { outputs ? "" : store.work.directories[team] ?? "" }
    var visible: [WorkFile] {
        var rows = files.filter {
            (search.isEmpty || $0.path.localizedCaseInsensitiveContains(search)) && (format.isEmpty || $0.type == format)
        }
        if !outputs && team.isEmpty && search.isEmpty && layout != "树形" {
            var seen = Set<String>()
            rows = rows.compactMap { item in
                guard item.path.hasPrefix(prefix) else { return nil }
                let tail = item.path.dropFirst(prefix.count)
                guard let end = tail.firstIndex(of:"/") else { return item }
                let dir = prefix + tail[...end]
                return seen.insert(dir).inserted ? WorkFile(source:item.source,path:dir,size:0,directory:true) : nil
            }
        }
        return rows.sorted {
            if $0.directory != $1.directory { return $0.directory }
            if !byName && $0.date != $1.date { return $0.date > $1.date }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    var body: some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {
                Picker("范围",selection:outputs ? $teamFilter : $store.work.team) {
                    Text(outputs ? "全部团队" : "个人文件").tag("")
                    ForEach(store.teams.map { $0.text("name") },id:\.self) { id in
                        Text(store.teams.first { $0.text("name") == id }?["teamName"]?.string ?? id).tag(id)
                    }
                }.labelsHidden().frame(maxWidth:160)
                TextField("搜索文件名或路径",text:$search).textFieldStyle(.roundedBorder)
                Menu("显示") {
                    Picker("排序",selection:$byName) { Text("名称").tag(true); Text("最近更新").tag(false) }
                    if !outputs {
                        Picker("布局",selection:$layout) { ForEach(["列表","网格","树形"],id:\.self) { Text($0) } }
                    }
                    Picker("文件类型",selection:$format) {
                        Text("全部").tag("")
                        ForEach(Set(files.map(\.type)).sorted().filter { !$0.isEmpty },id:\.self) { Text($0.uppercased()).tag($0) }
                    }
                }.fixedSize()
            }
            if !outputs {
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack {
                        Button(team.isEmpty ? "我的文件" : team) { go("") }
                        let pieces = prefix.split(separator:"/")
                        ForEach(pieces.indices,id:\.self) { i in
                            Image(systemName:"chevron.right").font(.caption)
                            Button(String(pieces[i])) { go(pieces[...i].joined(separator:"/") + "/") }
                        }
                    }.buttonStyle(.plain)
                }
            }
            if let failure {
                HStack { Text(failure).font(.caption).lineLimit(3); Button("重试") { Task { await load() } } }
            }
            if loading { ProgressView().controlSize(.small) }
            Divider()
            let list = visible
            if !loading && list.isEmpty && failure == nil {
                ContentUnavailableView(search.isEmpty ? "暂无文件" : "未找到文件",systemImage:"folder")
            } else {
                ScrollView {
                    if outputs { results(list) }
                    else if layout == "网格" {
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:190))],spacing:8) {
                            ForEach(list) { row($0).padding(8).background(Color.canvas,in:RoundedRectangle(cornerRadius:8)) }
                        }
                    } else {
                        LazyVStack(alignment:.leading,spacing:3) {
                            ForEach(list) { file in
                                if layout == "树形" || !search.isEmpty {
                                    Text(file.path).font(.caption).foregroundStyle(.secondary)
                                }
                                row(file)
                                Divider()
                            }
                        }
                    }
                }
            }
        }.padding(20).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        .task(id:team + "/" + prefix) { format = ""; await load() }
    }

    func results(_ list: [WorkFile]) -> some View {
        let groups = Dictionary(grouping:list) { file in
            if case .task(let task,_) = file.source { return task.id }
            return ""
        }
        return LazyVStack(alignment:.leading,spacing:12) {
            ForEach(groups.keys.sorted(),id:\.self) { id in
                if let task = store.records.first(where:{ $0.id == id }) {
                    HStack {
                        Button(task.project.isEmpty ? (task.team.isEmpty ? "独立任务" : task.team) : task.project) {
                            store.work.project = task.group; store.work.page = .tasks
                        }
                        Image(systemName:"chevron.right").font(.caption)
                        Button(task.title) { store.openTask(task) }
                    }.buttonStyle(.plain).fontWeight(.medium)
                    ForEach(groups[id] ?? []) { row($0) }
                    Divider()
                }
            }
        }
    }

    func row(_ file: WorkFile) -> some View {
        FileRow(file:file) {
            if file.directory { go(file.path) }
            else if let choose { choose(file) }
            else { store.preview = file }
        }
    }
    func go(_ path: String) { store.work.directories[team] = path; search = "" }

    func load() async {
        guard let login = store.signed else { return }
        loading = true; files = []; failure = nil
        defer { if !Task.isCancelled { loading = false } }
        do {
            var loaded: [WorkFile] = []
            if outputs {
                var failed = 0
                for task in store.records where team.isEmpty || task.team == team {
                    try Task.checkCancellation()
                    do { loaded += try await store.api.outputs(login.account,task:task) }
                    catch { failed += 1 }
                }
                if !Task.isCancelled && failed > 0 { failure = "\(failed) 个任务的产物未能加载" }
            } else if team.isEmpty {
                guard let owner = store.profile?.name else { throw APIError.invalidResponse }
                loaded = try await store.api.personalFiles(login.account,owner:owner)
            } else {
                loaded = try await Dashboard.folder(login,team:team,prefix:prefix)
            }
            if !Task.isCancelled && login.account.id == store.session?.id { files = loaded }
        } catch { if !Task.isCancelled { failure = error.localizedDescription } }
    }
}

struct FilePreview: View {
    @Bindable var store: Workspace
    let file: WorkFile
    @Environment(\.dismiss) var dismiss
    @State private var data: Data?
    @State private var failure: String?
    @State private var source = false
    @State private var zoom = 1.0
    @State private var saving = false
    @State private var destination = ""
    @State private var saved: String?
    @State private var local: URL?
    @State private var loading = true
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                VStack(alignment:.leading) {
                    Text(file.name).fontWeight(.medium).lineLimit(1)
                    Text(file.detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("下载原文件") { Task { await download() } }.disabled(loading)
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Divider()
            if let data { content(data) }
            else if !loading { ContentUnavailableView("无法预览",systemImage:"doc.questionmark") }
            if loading || saving { ProgressView().controlSize(.small) }
            if let failure {
                Text(failure).foregroundStyle(.orange).lineLimit(3)
                Button("重试") { Task { await load() } }
            }
            Spacer(minLength:0)
            if let saved { Text(saved).foregroundStyle(.secondary) }
            if let data {
                HStack {
                    Picker("保存到",selection:$destination) {
                        Text("个人文件").tag("")
                        if store.profile?.isControllerAdmin == true {
                            ForEach(store.teams.map { $0.text("name") },id:\.self) { Text($0) }
                        }
                    }.frame(maxWidth:240).disabled(saving)
                    Spacer()
                    Button("保存副本") { Task { await save(data) } }.buttonStyle(Primary()).disabled(saving)
                }
            }
        }.padding(20).frame(minWidth:570,idealWidth:760,minHeight:460,idealHeight:620)
        .task { await load() }
        .onDisappear { if let local { try? FileManager.default.removeItem(at:local.deletingLastPathComponent()) } }
    }
    @ViewBuilder func content(_ data: Data) -> some View {
        if file.type == "pdf", let pdf = PDFDocument(data:data) {
            PDFReader(document:pdf)
        } else if ["jpg","jpeg","png","gif","webp","heic","tiff"].contains(file.type),let image = NSImage(data:data) {
            Slider(value:$zoom,in:0.1...3).frame(width:140)
            ScrollView([.vertical,.horizontal]) {
                Image(nsImage:image).resizable().frame(width:image.size.width * zoom,height:image.size.height * zoom)
            }
        } else if ["pptx","ppt","docx","xlsx"].contains(file.type), let local {
            QuickPreview(url:local)
        } else if data.count <= 2_000_000, let text = String(data:data,encoding:.utf8), !text.contains("\0") {
            Toggle("源码",isOn:$source).toggleStyle(.button)
            if !source && ["html","htm"].contains(file.type) {
                OfflineHTML(text:text)
            } else { ScrollView {
                Group {
                    if !source && ["md","markdown"].contains(file.type) {
                        MarkdownDocument(text:text)
                    } else if !source && file.type == "json",let json = try? JSONDecoder().decode(JSONValue.self,from:data) {
                        Text(json.formatted).font(.system(size:13,design:.monospaced))
                    } else { Text(verbatim:text).font(.system(size:13,design:.monospaced)) }
                }.textSelection(.enabled).lineSpacing(4).frame(maxWidth:.infinity,alignment:.leading)
            }}
        } else { ContentUnavailableView("暂不支持此格式或内容过大，请下载原文件",systemImage:"doc") }
    }

    func load() async {
        guard let login = store.signed else { return }
        failure = nil; loading = true
        defer { loading = false }
        #if SNAPSHOT
        data = Data("# 知识库验收报告\n\n检查范围包含 5 个项目。目录与链接已通过抽查，权限与发布策略等待确认。\n\n**下一步**\n\n1. 核对发布人权限\n2. 确认首批开放范围".utf8)
        return
        #else
        guard file.size <= 32 * 1024 * 1024 else { failure = "文件超过 32 MB 预览上限，可直接下载。"; return }
        do {
            let bytes = try await file.read(login)
            try Task.checkCancellation()
            guard bytes.count <= 32 * 1024 * 1024 else { failure = "文件超过预览上限，可直接下载。"; return }
            if ["pptx","ppt","docx","xlsx"].contains(file.type) {
                let folder = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
                let url = folder.appending(path:"preview." + file.type)
                local = url
                try bytes.write(to:url)
            }
            data = bytes
        } catch { failure = error.localizedDescription }
        #endif
    }
    func download() async {
        guard let login = store.signed else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = file.name
        guard await panel.begin() == .OK,let url = panel.url else { return }
        loading = true
        defer { loading = false }
        do {
            let bytes: Data
            if let data { bytes = data } else { bytes = try await file.read(login) }
            try bytes.write(to:url,options:.atomic)
            saved = "已下载到 " + url.lastPathComponent
        } catch { failure = error.localizedDescription }
    }
    func save(_ bytes: Data) async {
        guard let login = store.signed,let owner = store.profile?.name else { return }
        saving = true; failure = nil
        defer { saving = false }
        let name = String(UUID().uuidString.prefix(8)) + "-" + file.name
        do {
            if destination.isEmpty {
                let url = login.account.controller.url(["api","v1","humans",owner,"files",name])
                _ = try await Dashboard.fetch(url,token:login.account.accessToken,method:"PUT",body:bytes,type:"application/octet-stream")
            } else {
                let boundary = UUID().uuidString
                let safe = name.replacingOccurrences(of:"[\"\\r\\n]",with:"_",options:.regularExpression)
                var body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(safe)\"\r\nContent-Type: application/octet-stream\r\n\r\n".utf8)
                body.append(bytes)
                body.append(Data("\r\n--\(boundary)--\r\n".utf8))
                _ = try await Dashboard.teamFiles(login,team:destination,action:"upload",query:[:],data:body,type:"multipart/form-data; boundary=" + boundary)
            }
            saved = "已保存至 " + (destination.isEmpty ? "个人文件" : destination) + " / " + name
        } catch { failure = error.localizedDescription }
    }
}

private struct MarkdownDocument: View {
    let text: String
    var body: some View {
        let lines = text.components(separatedBy:"\n")
        LazyVStack(alignment:.leading,spacing:3) {
            ForEach(lines.indices,id:\.self) { index in
                let line = lines[index]
                let marks = line.prefix { $0 == "#" }.count
                let heading = (1...6).contains(marks) && line.dropFirst(marks).first == " "
                let content = heading ? String(line.dropFirst(marks + 1)) : line
                if line.isEmpty { Color.clear.frame(height:7) }
                else {
                    Text((try? AttributedString(markdown:content,options:.init(interpretedSyntax:.inlineOnlyPreservingWhitespace))) ?? AttributedString(content))
                        .font(.system(size:heading ? max(15,22 - CGFloat(marks) * 2) : 14,weight:heading ? .medium : .regular))
                }
            }
        }
    }
}

private struct OfflineHTML: NSViewRepresentable {
    let text: String
    final class Delegate: NSObject, WKNavigationDelegate {
        func webView(_ webView: WKWebView,decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy)->Void) {
            decisionHandler(action.request.url?.absoluteString == "about:blank" && action.navigationType == .other ? .allow : .cancel)
        }
    }
    func makeCoordinator() -> Delegate { Delegate() }
    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame:.zero,configuration:config)
        view.navigationDelegate = context.coordinator
        let policy = #"<meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'; form-action 'none'; base-uri 'none'">"#
        view.loadHTMLString(policy + text,baseURL:nil)
        return view
    }
    func updateNSView(_ view: WKWebView,context: Context) {}
}

private struct PDFReader: View {
    let document: PDFDocument
    @State private var view = PDFView()
    @State private var page = 1
    var body: some View {
        HStack {
            Text("第 \(page) / \(document.pageCount) 页").monospacedDigit()
            Button("上一页") { view.goToPreviousPage(nil) }.disabled(page <= 1)
            Button("下一页") { view.goToNextPage(nil) }.disabled(page >= document.pageCount)
            Spacer()
            Button("缩小") { view.zoomOut(nil) }
            Button("适配") { view.autoScales = true }
            Button("放大") { view.zoomIn(nil) }
        }
        PDFPane(view:view,document:document)
            .onReceive(NotificationCenter.default.publisher(for:.PDFViewPageChanged,object:view)) { _ in
                if let current = view.currentPage,let pdf = view.document { page = pdf.index(for:current) + 1 }
            }
    }
}

private struct PDFPane: NSViewRepresentable {
    let view: PDFView
    let document: PDFDocument
    func makeNSView(context: Context) -> PDFView {
        view.document = document
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        return view
    }
    func updateNSView(_ view: PDFView,context: Context) {}
}

private struct QuickPreview: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame:.zero,style:.normal)!
        view.previewItem = url as NSURL
        return view
    }
    func updateNSView(_ view: QLPreviewView,context: Context) {}
}
