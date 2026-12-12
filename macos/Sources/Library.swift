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
                Image(systemName:file.icon).frame(width:31,height:32)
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
    @State private var picker = FileLocation()

    var body: some View {
        FileBrowser(store:store,location:choose != nil ? $picker : outputs ? $store.work.outputs : $store.work.files,
                    outputs:outputs,choose:choose)
    }
}

private struct FileBrowser: View {
    let store: Workspace
    @Binding var location: FileLocation
    let outputs: Bool
    let choose: ((WorkFile)->Void)?
    @State private var files: [WorkFile] = []
    @State private var pages: [String:[WorkFile]] = [:]
    @State private var loading = true
    @State private var failure: String?
    var team: String { location.team }
    var prefix: String { location.prefix }
    var tree: Bool { location.layout == "树形" && !location.searching && !outputs }
    var selectedTask: WorkItemRecord? { store.records.first { $0.id == location.task } }
    var request: [String] {
        let refresh = location.refresh
        if outputs { return [refresh.uuidString,team] + store.records.map { $0.id + "/" + $0.status } }
        if team.isEmpty { return [refresh.uuidString,store.profile?.name ?? ""] }
        return [refresh.uuidString,team,prefix,location.searching ? "search" : "browse"] + (tree ? location.expanded.sorted() : [])
    }

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Picker("范围",selection:Binding(get:{ team },set:{ scope in
                    location.switchTeam(scope)
                    files = []; pages = [:]
                })) {
                    Text(outputs ? "全部团队" : "个人文件").tag("")
                    ForEach(store.teams.map { $0.text("name") },id:\.self) { id in
                        Text(store.teams.first { $0.text("name") == id }?["teamName"]?.string ?? id).tag(id)
                    }
                }.labelsHidden().frame(maxWidth:160)
                TextField("搜索文件名或路径",text:$location.search).textFieldStyle(.roundedBorder)
                if !outputs {
                    Picker("视图",selection:$location.layout) {
                        Label("列表",systemImage:"list.bullet").tag("列表")
                        Label("目录树",systemImage:"list.bullet.indent").tag("树形")
                        Label("网格",systemImage:"square.grid.2x2").tag("网格")
                    }.labelsHidden().labelStyle(.iconOnly).pickerStyle(.segmented).frame(width:109)
                }
                Menu(location.byName ? "名称" : "最近更新") {
                    Picker("排序",selection:$location.byName) { Text("名称").tag(true); Text("最近更新").tag(false) }
                }.fixedSize()
            }
            HStack(spacing:10) {
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack(spacing:6) {
                        if outputs { outputPath } else { workspacePath }
                    }.buttonStyle(.plain)
                }
                if loading { ProgressView().controlSize(.small) }
                Picker("文件类型",selection:$location.category) {
                    Text("全部类型").tag("")
                    ForEach(["图片","文档","数据","代码","其他"],id:\.self) { Text($0) }
                }.labelsHidden().fixedSize()
            }
            if let failure {
                HStack {
                    Text(failure).font(.caption).lineLimit(3)
                    Button("重试") { pages = [:]; location.refresh = UUID() }
                }
            }
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    if outputs && location.task.isEmpty { buckets }
                    else { fileRows }
                }
                .onChange(of:loading) { _,value in
                    if !value,let id = location.selected { proxy.scrollTo(id,anchor:.center) }
                }
            }
        }.padding(20).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        .onChange(of:location.refresh) { _,_ in pages = [:] }
        .onChange(of:store.teams.map { $0.text("name") },initial:true) { _,allowed in
            guard !team.isEmpty,!allowed.contains(team) else { return }
            location.directories.removeValue(forKey:team)
            location.switchTeam("")
            files = []; pages = [:]
        }
        .task(id:request) { await load() }
    }

    @ViewBuilder var outputPath: some View {
        Button("全部产物") {
            location.project = ""; location.task = ""; location.selected = nil
        }
        if !location.project.isEmpty {
            let owner = store.records.first { $0.group == location.project }
            Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
            Button(owner?.projectName ?? location.project) { location.task = ""; location.selected = nil }
        }
        if let selectedTask {
            Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
            Button(selectedTask.title) { store.openTask(selectedTask) }
                .help("打开任务详情")
        }
    }

    @ViewBuilder var workspacePath: some View {
        Button(team.isEmpty ? "我的文件" : team) { location.enter("") }
        let pieces = prefix.split(separator:"/")
        ForEach(pieces.indices,id:\.self) { i in
            Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
            Button(String(pieces[i])) { location.enter(pieces[...i].joined(separator:"/") + "/") }
        }
    }

    @ViewBuilder var buckets: some View {
        let items = location.buckets(files)
        if items.isEmpty { empty }
        LazyVStack(alignment:.leading,spacing:3) {
            ForEach(items) { group in
                Button {
                    if location.project.isEmpty { location.project = group.id }
                    else { location.task = group.id }
                    location.selected = nil
                } label: {
                    HStack(spacing:11) {
                        Image(systemName:location.project.isEmpty ? "folder" : "briefcase")
                            .frame(width:31,height:32).background(Color.canvas,in:RoundedRectangle(cornerRadius:7))
                        VStack(alignment:.leading,spacing:3) {
                            Text(group.title).lineLimit(1)
                            if !group.team.isEmpty { Text(group.team).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        Text("\(group.count) 个文件").foregroundStyle(.secondary)
                        Image(systemName:"chevron.right").font(.caption)
                    }.padding(.vertical,6).contentShape(Rectangle())
                }.buttonStyle(.plain)
                Divider()
            }
        }
    }

    @ViewBuilder var fileRows: some View {
        let items = outputs ? location.results(files).map { FileRowItem(file:$0,depth:0) } : location.rows(files)
        if items.isEmpty { empty }
        if location.layout == "网格" && !outputs {
            LazyVGrid(columns:[GridItem(.adaptive(minimum:192))],spacing:8) {
                ForEach(items) { entry in row(entry).padding(8).background(Color.canvas,in:RoundedRectangle(cornerRadius:9)) }
            }
        } else {
            LazyVStack(alignment:.leading,spacing:3) {
                ForEach(items) { entry in
                    row(entry)
                    Divider()
                }
            }
        }
    }

    @ViewBuilder var empty: some View {
        if !loading && failure == nil {
            ContentUnavailableView(location.searching ? "未找到匹配文件" : "暂无文件",systemImage:"folder")
        }
    }

    func row(_ entry: FileRowItem) -> some View {
        let file = entry.file
        return VStack(alignment:.leading,spacing:1) {
            if location.searching && file.path != file.name {
                Text(file.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            HStack(spacing:4) {
                if tree {
                    if file.directory {
                        Button(location.expanded.contains(file.path) ? "折叠" : "展开",
                               systemImage:location.expanded.contains(file.path) ? "chevron.down" : "chevron.right") {
                            location.toggle(file.path)
                        }.labelStyle(.iconOnly).buttonStyle(.plain).frame(width:18)
                    } else { Color.clear.frame(width:18,height:1) }
                }
                FileRow(file:file) {
                    if file.directory { location.enter(file.path) }
                    else if let choose { choose(file) }
                    else { location.selected = file.id; store.preview = file }
                }
            }.padding(.leading,CGFloat(entry.depth)*18)
        }.padding(.horizontal,6)
            .background(location.selected == file.id ? Color.chosen : .clear,in:RoundedRectangle(cornerRadius:8))
            .id(file.id)
    }

    func load() async {
        guard let login = store.signed else { return }
        loading = true; failure = nil
        defer { if !Task.isCancelled { loading = false } }
        #if SNAPSHOT
        files = store.sampleFiles
        #else
        let key = request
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
                if location.searching { try await Task.sleep(for:.milliseconds(300)) }
                var folders = [prefix]
                var seen = Set<String>()
                while let folder = folders.popLast() {
                    try Task.checkCancellation()
                    guard request == key,seen.insert(folder).inserted else { continue }
                    let children: [WorkFile]
                    if let cached = pages[folder] { children = cached }
                    else {
                        children = try await Dashboard.folder(login,team:team,prefix:folder)
                        guard !Task.isCancelled,request == key,login.account.id == store.session?.id else { return }
                        pages[folder] = children
                    }
                    loaded += children
                    for child in children where child.directory && (location.searching || (tree && location.expanded.contains(child.path))) {
                        folders.append(child.path)
                    }
                }
            }
            if !Task.isCancelled && request == key && login.account.id == store.session?.id { files = loaded }
        } catch {
            if !Task.isCancelled {
                failure = error.localizedDescription
                if case APIError.http(403,_) = error { files = []; pages = [:] }
            }
        }
        #endif
    }
}

struct FilePreview: View {
    @Bindable var store: Workspace
    let file: WorkFile
    @Environment(\.dismiss) var dismiss
    @State private var data: Data?
    @State private var failure: String?
    @State private var source = false
    @State private var saving = false
    @State private var destination = ""
    @State private var saved: String?
    @State private var copy: WorkFile?
    @State private var copyID = String(UUID().uuidString.prefix(8))
    @State private var retryPreview = false
    @State private var local: URL?
    @State private var loading = true
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                VStack(alignment:.leading) {
                    Text(file.name).fontWeight(.medium).lineLimit(1)
                    Text(file.detail + " · " + file.origin).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).help(file.origin)
                }
                Spacer()
                Button("下载原文件") { Task { await download() } }.disabled(loading || saving)
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction).disabled(saving)
            }
            Divider()
            if let data { content(data) }
            else if !loading { ContentUnavailableView("无法预览",systemImage:"doc.questionmark") }
            if loading || saving {
                ProgressView(saving ? "正在保存到 " + (destination.isEmpty ? "个人文件" : destination) : "正在读取文件…").controlSize(.small)
            }
            if let failure {
                Text(failure).foregroundStyle(.orange).lineLimit(3)
                if retryPreview { Button("重试预览") { Task { await load() } }.disabled(loading) }
            }
            Spacer(minLength:0)
            if let saved {
                HStack {
                    Text(saved).foregroundStyle(.secondary).lineLimit(2)
                    if let copy { Button("在我的文件中查看") { store.showCopy(copy) } }
                }
            }
            if let data {
                HStack {
                    Picker("保存到",selection:$destination) {
                        Text("个人文件").tag("")
                        if store.profile?.isControllerAdmin == true {
                            ForEach(store.teams.map { $0.text("name") },id:\.self) { Text($0) }
                        }
                    }.frame(maxWidth:240).disabled(saving)
                    Spacer()
                    Button("保存副本") { Task { await save(data) } }.buttonStyle(Primary()).disabled(saving || loading)
                }
            }
        }.padding(20).frame(minWidth:570,idealWidth:760,minHeight:460,idealHeight:620)
        .interactiveDismissDisabled(saving)
        .task { await load() }
        .onDisappear { if let local { try? FileManager.default.removeItem(at:local.deletingLastPathComponent()) } }
    }
    @ViewBuilder func content(_ data: Data) -> some View {
        if file.type == "pdf", let pdf = PDFDocument(data:data) {
            PDFReader(document:pdf)
        } else if file.imageMessage || file.category == "图片",let image = NSImage(data:data) {
            ImageReader(image:image)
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
        failure = nil; loading = true; retryPreview = false
        defer { loading = false }
        #if SNAPSHOT
        data = Data("# 知识库验收报告\n\n检查范围包含 5 个项目。目录与链接已通过抽查，权限与发布策略等待确认。\n\n**下一步**\n\n1. 核对发布人权限\n2. 确认首批开放范围".utf8)
        return
        #else
        guard !file.tooLargeToPreview else { failure = "文件超过 32 MB 预览上限，可直接下载。"; return }
        do {
            let bytes = try await file.read(login,limit:WorkFile.previewLimit)
            try Task.checkCancellation()
            guard login.account.id == store.session?.id else { return }
            if ["pptx","ppt","docx","xlsx"].contains(file.type) {
                let folder = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
                let url = folder.appending(path:"preview." + file.type)
                local = url
                try bytes.write(to:url)
            }
            data = bytes
        } catch APIError.http(403,_) { failure = "当前账号无权读取这个文件。" }
        catch APIError.http(404,_) { failure = "文件已移除或当前版本不可用。"; retryPreview = true }
        catch CocoaError.fileReadTooLarge { failure = "文件超过 32 MB 预览上限，可直接下载。" }
        catch { failure = error.localizedDescription; retryPreview = true }
        #endif
    }
    func download() async {
        guard let login = store.signed else { return }
        loading = true
        defer { loading = false }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = file.name
        guard await panel.begin() == .OK,let url = panel.url else { return }
        do {
            guard login.account.id == store.session?.id else { return }
            if let data { try data.write(to:url,options:.atomic) }
            else {
                let temp = try await Dashboard.download(file.request(login))
                let manager = FileManager.default
                defer { try? manager.removeItem(at:temp) }
                guard login.account.id == store.session?.id else { return }
                if manager.fileExists(atPath:url.path) { _ = try manager.replaceItemAt(url,withItemAt:temp) }
                else { try manager.moveItem(at:temp,to:url) }
            }
            failure = nil; copy = nil
            saved = "已下载到 " + url.lastPathComponent
        } catch { failure = error.localizedDescription }
    }
    func save(_ bytes: Data) async {
        guard let login = store.signed,let owner = store.profile?.name else { return }
        guard !saving,destination.isEmpty || (store.profile?.isControllerAdmin == true &&
            store.teams.contains { $0.text("name") == destination }) else { return }
        saving = true; failure = nil; saved = nil; copy = nil
        defer { saving = false }
        do {
            let target = try file.copyTarget(owner:owner,team:destination,prefix:copyID)
            let name = target.name
            if destination.isEmpty {
                let url = login.account.controller.url(["api","v1","humans",owner,"files",name])
                _ = try await Dashboard.fetch(url,token:login.account.accessToken,method:"PUT",body:bytes,type:"application/octet-stream")
            } else {
                let boundary = UUID().uuidString
                let safe = name.replacingOccurrences(of:"[\"\\r\\n]",with:"_",options:.regularExpression)
                var body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(safe)\"\r\nContent-Type: application/octet-stream\r\n\r\n".utf8)
                body.append(bytes)
                body.append(Data("\r\n--\(boundary)--\r\n".utf8))
                let response = try await Dashboard.teamFiles(login,team:destination,action:"upload",query:[:],data:body,type:"multipart/form-data; boundary=" + boundary)
                let result = try JSONDecoder().decode(Object.self,from:response)
                guard result["success"] == .bool(true),result.text("key") == "teams/\(destination)/" + name else { throw APIError.invalidResponse }
            }
            guard login.account.id == store.session?.id else { return }
            copy = target
            copyID = String(UUID().uuidString.prefix(8))
            saved = "已保存至 " + (destination.isEmpty ? "个人文件" : destination) + " / " + name
        } catch { failure = error.localizedDescription }
    }
}

private struct ImageReader: View {
    let image:NSImage
    @State private var zoom:CGFloat?
    var body:some View {
        GeometryReader { area in
            let fit = min(1,area.size.width / max(1,image.size.width),max(1,area.size.height - 40) / max(1,image.size.height))
            let scale = zoom ?? fit
            VStack(spacing:8) {
                HStack {
                    Button("适合窗口") { zoom = nil }
                    Button("原始大小") { zoom = 1 }
                    Slider(value:Binding(get:{ scale },set:{ zoom = $0 }),in:min(fit,0.1)...3)
                        .frame(width:142).accessibilityLabel("图片缩放")
                    Text("\(Int(scale * 100))%").monospacedDigit()
                }.frame(height:32)
                ScrollView([.vertical,.horizontal]) {
                    Image(nsImage:image).resizable().frame(width:image.size.width * scale,height:image.size.height * scale)
                        .frame(minWidth:area.size.width,minHeight:max(0,area.size.height - 40))
                }
            }
        }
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
