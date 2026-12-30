import SwiftUI
import ATCore
import Quartz
import PDFKit
import QuickLookThumbnailing
import WebKit
import AVKit

@MainActor final class DeliveryCovers {
    private let images = NSCache<NSString,NSImage>()
    private var pending: [String:Task<NSImage?,Never>] = [:]
    init() { images.countLimit = 48 }
    func cover(_ key:String, load:@escaping @MainActor () async -> NSImage?) async -> NSImage? {
        if let image = images.object(forKey:key as NSString) { return image }
        if let existing = pending[key] { return await existing.value }
        let task = Task { await load() }
        pending[key] = task
        let result = await task.value
        pending[key] = nil
        if let result { images.setObject(result,forKey:key as NSString) }
        return result
    }
}

private struct ChatFileIcon: View {
    let file:WorkFile
    let store:Workspace?
    @State private var thumbnail:NSImage?

    var body:some View {
        let (symbol,tone):(String,Color) = switch file.type {
        case "xlsx","xls","csv": ("tablecells",.green)
        case "md": ("chevron.left.forwardslash.chevron.right",.blue)
        case "pptx","ppt": ("rectangle.on.rectangle",.orange)
        case "pdf": ("doc.richtext",.danger)
        default: ("doc.plaintext",.secondary)
        }
        ZStack {
            tone.opacity(0.1)
            if file.sensitive { Image(systemName:"exclamationmark.shield") }
            else if let thumbnail { Image(nsImage:thumbnail).resizable().scaledToFill() }
            else {
                VStack(spacing:2) {
                    Image(systemName:symbol).font(.system(size:17))
                    if !file.type.isEmpty && file.type.count <= 4 {
                        Text(file.type.uppercased()).font(.system(size:10,weight:.semibold))
                    }
                }.foregroundStyle(tone)
            }
        }.frame(width:44,height:44).clipShape(RoundedRectangle(cornerRadius:8))
            .overlay { if file.movie && !file.sensitive { Image(systemName:"play.circle.fill").foregroundStyle(.white).shadow(radius:2) } }
            .task(id:file.id) {
                thumbnail = nil
                guard !file.sensitive, file.movie || file.category == "图片" || ["ppt","pptx","pdf","html","htm"].contains(file.type),
                      file.size > 0, file.size <= 16*1024*1024, let store, let login = store.signed else { return }
                let image: NSImage?
                if case .task = file.source {
                    let key = "\(login.account.id)/\(file.size)/\(file.id)"
                    image = await store.deliveryCovers.cover(key) { await render(login) }
                } else {
                    image = await render(login)
                }
                if !Task.isCancelled && store.signed?.account.id == login.account.id { thumbnail = image }
            }
    }

    private func render(_ login: LoginSession) async -> NSImage? {
        guard let bytes = try? await file.read(login,limit:16*1024*1024), !Task.isCancelled else { return nil }
        if ["html","htm"].contains(file.type) { return await chatHTMLCover(bytes) }
        guard let local = try? FileDownload(previewing:bytes,name:file.name) else { return nil }
        defer { withExtendedLifetime(local) {} }
        let request = QLThumbnailGenerator.Request(fileAt:local.url,size:CGSize(width:160,height:160),
            scale:1,representationTypes:.thumbnail)
        let image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for:request)
        return image?.nsImage
    }
}

struct FileRow: View {
    let file: WorkFile
    var columns = false
    var chat = false
    var chatStore: Workspace?
    let action: ()->Void

    private var origin:String {
        if case .task(let task,let data) = file.source {
            let version = data.text("version")
            return [task.title,version.isEmpty ? "" : "v" + version].filter { !$0.isEmpty }.joined(separator:" · ")
        }
        if file.displayName != file.name { return String(file.name.prefix(8)) }
        return file.path.split(separator:"/").dropLast().joined(separator:"/")
    }

    var body: some View {
        Button(action:action) {
            HStack(spacing:9) {
                if chat || (chatStore != nil && !file.directory) {
                    ChatFileIcon(file:file,store:chatStore).id(chatStore?.signed?.account.id)
                } else {
                    Image(systemName:file.sensitive ? "exclamationmark.shield" : file.icon)
                        .frame(width:chatStore != nil ? 44 : 28,height:chatStore != nil ? 44 : 28)
                        .background(columns ? Color.clear : .canvas,in:RoundedRectangle(cornerRadius:6))
                }
                VStack(alignment:.leading,spacing:2) {
                    Text(file.displayName).lineLimit(1).truncationMode(.middle)
                    if !columns && !file.directory {
                        Text(file.detail).font(.system(size:12)).foregroundStyle(Color.muted)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
                if columns {
                    Group {
                        Text(origin).truncationMode(.middle).frame(maxWidth:.infinity,alignment:.leading)
                        Text(String(file.date.prefix(10))).frame(width:88,alignment:.trailing)
                        Text(file.directory ? "" : file.detail).frame(width:118,alignment:.trailing)
                    }.font(.system(size:12)).foregroundStyle(Color.muted).lineLimit(1)
                }
                Image(systemName:chat ? "ellipsis" : "chevron.right").font(.caption).foregroundStyle(Color.muted)
            }.padding(.vertical,chatStore == nil && columns ? 0 : 5).padding(.horizontal,chat ? 8 : 0).frame(minHeight:chat ? 44 : 32)
                .frame(maxWidth:chat ? 320 : .infinity,alignment:.leading)
                .background(chat ? Color.canvas : .clear,in:RoundedRectangle(cornerRadius:8)).contentShape(Rectangle())
        }.buttonStyle(.plain).help(file.path)
            .accessibilityLabel([file.path,origin,file.date,file.directory ? "文件夹" : file.detail]
                .filter { !$0.isEmpty }.joined(separator:"，"))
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
    @State private var creating = false
    @State private var importing = false
    @State private var changing = false
    @State private var newName = ""
    @State private var deleting: WorkFile?
    @State private var transfer: WorkFile?
    @State private var copying = false
    private var agent:Bool { team.isEmpty && prefix.hasPrefix(".agent-exports/") }
    private var editable:Bool {
        !outputs && choose == nil && !agent && (team.isEmpty || !["tasks","projects"].contains(prefix.components(separatedBy:"/")[0]))
    }
    private var components:[String] { prefix.split(separator:"/").map(String.init) }
    @State private var wide = false
    @State private var files: [WorkFile] = []
    @State private var pages: [String:[WorkFile]] = [:]
    @State private var copies: [String:[WorkFile]] = [:]
    @State private var loading = true
    @State private var failure: String?
    var team: String { location.team }
    var prefix: String { location.prefix }
    var tree: Bool { location.layout == "树形" && !location.searching && !outputs }
    var selectedTask: WorkItemRecord? { store.records.first { $0.id == location.task } }
    var request: [String] {
        let refresh = location.refresh
        if outputs { return [refresh.uuidString,team] + store.records.map { $0.id + "/" + $0.status } }
        if team.isEmpty { return [refresh.uuidString,store.profile?.name ?? "",prefix] }
        return [refresh.uuidString,team,prefix,location.searching ? "search" : "browse"] + (tree ? location.expanded.sorted() : [])
    }

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                if outputs {
                    Picker("文件类型",selection:$location.category) {
                        Text("全部").tag("")
                        ForEach(["图片","文档","数据","代码","其他"],id:\.self) { Text($0) }
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                if !outputs {
                    Picker("文件范围",selection:Binding(get:{ agent ? 2 : team.isEmpty ? 0 : 1 },set:{ index in
                        switchScope(index == 1 ? (store.teams.first?.text("name") ?? "") : "")
                        if index != 1 { location.enter(index == 2 ? ".agent-exports/" : "") }
                        location.refresh = UUID()
                    })) {
                        Text("个人文件").tag(0)
                        if !store.teams.isEmpty { Text("团队文件").tag(1) }
                        Text("Agent 文件").tag(2)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                }
                if outputs || (!team.isEmpty && store.teams.count > 1) {
                    Picker("团队",selection:Binding(get:{ team },set:switchScope)) {
                        if outputs { Text("全部团队").tag("") }
                        ForEach(store.teams.map { $0.text("name") },id:\.self) { id in
                            Text(store.teams.first { $0.text("name") == id }?["teamName"]?.string ?? id).tag(id)
                        }
                    }.labelsHidden().frame(maxWidth:135,alignment:.leading)
                }
                TextField("搜索文件",text:$location.search).textFieldStyle(.roundedBorder).frame(minWidth:90)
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
                if loading || changing { ProgressView().controlSize(.small) }
                if editable {
                    Button { newName = ""; creating = true } label: { Image(systemName:"folder.badge.plus") }.help("新建文件夹")
                    if let file = transfer {
                        Button(copying ? "复制到此处" : "移动到此处") { apply(file,to:components,copy:copying) }
                            .disabled(FileArea.destination(parts(file),in:components,copying:copying) == nil)
                        Button("取消") { transfer = nil }
                    } else {
                        Button { importing = true } label: { Image(systemName:"square.and.arrow.up") }.help("上传文件")
                    }
                }
                if !outputs {
                    Picker("文件类型",selection:$location.category) {
                        Text("全部类型").tag("")
                        ForEach(["图片","文档","数据","代码","其他"],id:\.self) { Text($0) }
                    }.labelsHidden().fixedSize()
                }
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
                    else if outputs, let task = selectedTask {
                        TaskFileFolders(store:store,task:task,files:location.results(files),location:location) { file in
                            row(FileRowItem(file:file,depth:0))
                        }.id(task.id)
                    }
                    else { fileRows }
                }.padding(.trailing,32)
                .onChange(of:loading) { _,value in
                    if !value,let id = location.selected { proxy.scrollTo(id,anchor:.center) }
                }
            }
        }.padding(20).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        .disabled(changing)
        .onChange(of:team) { transfer = nil }
        .onChange(of:agent) { transfer = nil }
        .alert("新建文件夹",isPresented:$creating) {
            TextField("文件夹名称",text:$newName)
            Button("取消",role:.cancel) {}
            Button("创建") { create(newName,bytes:nil) }
        }
        .alert("删除所选项目？",isPresented:Binding(get:{deleting != nil},set:{if !$0 {deleting = nil}}),presenting:deleting) { file in
            Button("删除",role:.destructive) { apply(file,to:nil,copy:false) }
            Button("取消",role:.cancel) {}
        } message: { file in Text(file.directory ? "将删除“"+file.name+"”及其内容。" : file.name) }
        .fileImporter(isPresented:$importing,allowedContentTypes:[.data]) { result in
            if case .success(let url) = result {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                do {
                    guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max) <= 64*1024*1024 else { throw APIError.http(413,"文件过大") }
                    create(url.lastPathComponent,bytes:try Data(contentsOf:url))
                } catch { failure = error.localizedDescription }
            }
        }
        .onGeometryChange(for:Bool.self) { $0.size.width >= 680 } action: { wide = $0 }
        .onChange(of:location.refresh) { _,_ in pages = [:] }
        .onChange(of:store.teams.map { $0.text("name") },initial:true) { _,allowed in
            guard !team.isEmpty,!allowed.contains(team) else { return }
            location.directories.removeValue(forKey:team)
            location.switchTeam("")
            files = []; pages = [:]
        }
        .task(id:request) { copies = [:]; await load() }
        .task(id:lookupKey) { await findCopies() }
    }

    private func switchScope(_ scope:String) {
        location.switchTeam(scope)
        files = []; pages = [:]
    }

    private var lookupKey:[String] {
        guard outputs, !location.task.isEmpty, !loading, store.preview == nil else { return [] }
        return [location.task,store.session?.id.uuidString ?? "",store.profile?.name ?? ""] +
            store.teams.map { $0.text("name") } + files.map(\.id)
    }

    private func findCopies() async {
        copies = [:]
        guard !lookupKey.isEmpty, let login = store.signed, let owner = store.profile?.name else { return }
        let targets = files.filter { $0.task?.id == location.task && !$0.sensitive }
        let found = await store.api.matchCopies(login,owner:owner,teams:store.teams,targets:targets)
        guard !Task.isCancelled, store.session?.id == login.account.id else { return }
        copies = found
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
        let root = agent ? ".agent-exports/" : ""
        Button("根目录") { location.enter(root) }
        let pieces = prefix.dropFirst(root.count).split(separator:"/")
        ForEach(pieces.indices,id:\.self) { i in
            Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
            Button(String(pieces[i])) { location.enter(root + pieces[...i].joined(separator:"/") + "/") }
        }
    }

    @ViewBuilder var buckets: some View {
        let items = location.buckets(files)
        if items.isEmpty { empty }
        LazyVStack(alignment:.leading,spacing:0) {
            ForEach(items) { group in
                Button {
                    if location.project.isEmpty { location.project = group.id }
                    else { location.task = group.id }
                    location.selected = nil
                } label: {
                    HStack(spacing:11) {
                        Image(systemName:location.project.isEmpty ? "folder" : "briefcase")
                            .frame(width:20,height:20)
                        Text(group.title).lineLimit(1)
                        if !group.team.isEmpty { Text(group.team).font(.system(size:12)).foregroundStyle(Color.muted).lineLimit(1) }
                        Spacer()
                        Text("\(group.count) 个文件").foregroundStyle(.secondary)
                        Image(systemName:"chevron.right").font(.caption)
                    }.frame(minHeight:32).contentShape(Rectangle())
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
            LazyVStack(alignment:.leading,spacing:0) {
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
        let columns = wide && (outputs || location.layout != "网格") && entry.depth < 9
        return VStack(alignment:.leading,spacing:1) {
            if !columns && (location.searching || outputs) && file.path != file.name {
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
                FileRow(file:file,columns:columns,chatStore:store) {
                    if file.directory { location.enter(file.path) }
                    else if let choose { choose(file) }
                    else { location.selected = file.id; store.preview = file }
                }
                if editable && (team.isEmpty || !["tasks","projects"].contains(parts(file).first ?? "")) {
                    Menu {
                        Button("移动到…") { transfer = file; copying = false }
                        Button("复制到…") { transfer = file; copying = true }
                        Divider()
                        Button("删除",role:.destructive) { deleting = file }
                    } label: { Image(systemName:"ellipsis") }
                    .fixedSize().menuStyle(.borderlessButton).menuIndicator(.hidden)
                }
                if let matches = copies[file.id], !matches.isEmpty {
                    Menu {
                        ForEach(matches) { copy in Button(copy.origin) { store.showCopy(copy) } }
                    } label: {
                        Image(systemName:"checkmark.circle.fill").foregroundStyle(.green)
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel("已保存，查看文件位置")
                }
            }.padding(.leading,CGFloat(entry.depth)*18)
        }.padding(.horizontal,6)
            .background(location.selected == file.id ? Color.chosen : .clear,in:RoundedRectangle(cornerRadius:8))
            .id(file.id)
    }

    private func parts(_ file:WorkFile) -> [String] { file.path.split(separator:"/").map(String.init) }

    private func change(_ operation:@escaping (AccountSession,FileArea) async throws -> Void) {
        guard editable,!changing,let session = store.session,let owner = store.profile?.name else { return }
        let scope = team
        changing = true
        Task {
            defer { changing = false }
            do {
                let target:Team?
                if scope.isEmpty { target = nil }
                else {
                    guard let row = store.teams.first(where:{$0.text("name") == scope}) else { throw APIError.invalidAddress }
                    target = try JSONDecoder().decode(Team.self,from:JSONEncoder().encode(row))
                }
                try await operation(session,FileArea(owner:owner,team:target))
                transfer = nil
                location.refresh = UUID()
            } catch { failure = error.localizedDescription }
        }
    }

    private func create(_ name:String,bytes:Data?) {
        let path = components + [name]
        guard FileArea.validName(name),path.first != ".agent-exports",
              !files.contains(where:{ parts($0).starts(with:path) }) else { failure = "名称无效或已有同名项目"; return }
        change { session,area in
            try await store.api.createFile(session,area:area,path:bytes == nil ? path + [".keep"] : path,data:bytes ?? Data())
        }
    }

    private func apply(_ file:WorkFile,to target:[String]?,copy:Bool) {
        change { session,area in
            try await store.api.transferEntry(session,area:area,source:parts(file),directory:file.directory,to:target,copy:copy)
        }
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
                loaded = try await store.api.personalFiles(login.account,owner:owner).filter { $0.path.hasPrefix(".agent-exports/") == agent }
                let dir = try await store.api.request(Directory.self,server:login.account.controller,
                    path:["api","v1","humans",owner,"files"] + components, token:login.account.accessToken,
                    query:components.isEmpty ? [:] : ["list":"1"])
                for entry in dir.entries ?? [] where entry.type == "directory" && entry.name != ".agent-exports" && FileArea.validName(entry.name) {
                    loaded.append(WorkFile(source:.personal(owner),path:prefix + entry.name + "/",size:0,directory:true))
                }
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
                        let title = store.teams.first { $0.text("name") == team }?.text("teamName") ?? ""
                        children = try await CoreTransport.folder(login,team:team,prefix:folder,title:title)
                        guard !Task.isCancelled,request == key,login.account.id == store.session?.id else { return }
                        pages[folder] = children
                    }
                    loaded += children
                    for child in children where child.directory && (location.searching || (tree && location.expanded.contains(child.path))) {
                        folders.append(child.path)
                    }
                }
            }
            if !Task.isCancelled && request == key && login.account.id == store.session?.id {
                files = loaded
                if let query = location.previewQuery {
                    location.previewQuery = nil
                    let matches = location.rows(loaded).map(\.file).filter { !$0.directory }
                    if query == location.search, matches.count == 1, failure == nil {
                        location.selected = matches[0].id
                        store.preview = matches[0]
                    }
                }
            }
        } catch {
            if !Task.isCancelled {
                failure = error.localizedDescription
                if case APIError.http(403,_) = error { files = []; pages = [:] }
            }
        }
        #endif
    }
}

private struct SharedPreviewFile: Transferable {
    let name: String
    let bytes: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .data) { item in item.bytes }
            .suggestedFileName { $0.name }
    }
}

struct FilePreview: View {
    var embedded = false
    @Bindable var store: Workspace
    let file: WorkFile
    @Environment(\.dismiss) var dismiss
    @State private var data: Data?
    @State private var failure: String?
    @State private var source = false
    @State private var upload:Progress?
    var saving:Bool { upload != nil }
    var destinations:[String] {
        guard store.signed != nil else { return [] }
        if file.copyDirectory.isEmpty { return store.profile?.isControllerAdmin == true ? store.teams.map { $0.text("name") } : [] }
        return store.copyTeams
    }
    @State private var destination = ""
    @State private var confirmingTeam = false
    @State private var saved: String?
    @State private var copy: WorkFile?
    @State private var copyID = UUID().uuidString
    @State private var retryPreview = false
    @State private var attempt = 0
    @State private var office: OfficePreview?
    @State private var choosingVideoSpace = false
    @State private var movieFile: FileDownload?
    @State private var player: AVPlayer?
    @State private var loading = true
    private var slides: Bool { ["pptx","ppt"].contains(file.type) }
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                VStack(alignment:.leading) {
                    Text(file.displayName).fontWeight(.medium).lineLimit(1)
                    if slides {
                        Text(file.detail).font(.caption).foregroundStyle(.secondary)
                        Text(file.origin).font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle).help(file.origin)
                    } else {
                        Text(file.detail + " · " + file.origin).font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle).help(file.origin)
                    }
                }
                Spacer()
                if slides && !file.sensitive {
                    Menu {
                        Button("下载原文件") { Task { await download() } }
                        if let office { ShareLink(item:office.original,preview:SharePreview(file.displayName)) }
                        if let data {
                            Menu("保存副本") {
                                Button("个人文件") { requestCopy(data,to:"") }
                                ForEach(destinations,id:\.self) { team in Button(team) { requestCopy(data,to:team) } }
                            }
                        }
                    } label: { Label("文件操作",systemImage:"ellipsis").labelStyle(.iconOnly) }
                        .fixedSize().disabled(loading || saving)
                } else {
                    if let data, !file.sensitive {
                        ShareLink(item: SharedPreviewFile(name:file.displayName, bytes:data),
                                  preview:SharePreview(file.displayName)) {
                            Label("分享原文件",systemImage:"square.and.arrow.up")
                        }.disabled(loading || saving)
                    }
                    Button(file.sensitive ? "确认下载" : "下载原文件") { Task { await download() } }.disabled(loading || saving)
                }
                if !embedded { Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction).disabled(saving) }
            }
            Divider()
            if file.sensitive {
                ContentUnavailableView("文件可能含有敏感信息",systemImage:"exclamationmark.shield",
                    description:Text("请核对所属任务和文件名，再确认下载。"))
            } else if let data { content(data) }
            else if !loading { ContentUnavailableView("无法预览",systemImage:"doc.questionmark") }
            if let upload {
                ProgressView(upload).progressViewStyle(.linear)
                Text("正在保存到 " + (destination.isEmpty ? "个人文件" : destination) + " / " + file.copyDirectory).font(.caption)
            } else if loading { ProgressView("正在读取文件…").controlSize(.small) }
            if let failure {
                Text(failure).foregroundStyle(Color.danger).lineLimit(3)
                if retryPreview { Button("重试预览") { attempt += 1 }.disabled(loading) }
            }
            Spacer(minLength:0)
            if let saved {
                HStack {
                    Text(saved).foregroundStyle(.secondary).lineLimit(2)
                    if let copy { Button("在我的文件中查看") { store.showCopy(copy) } }
                }
            }
            if let data,!slides {
                HStack {
                    Picker("保存到",selection:$destination) {
                        Text("个人文件").tag("")
                        ForEach(destinations,id:\.self) { Text($0) }
                    }.frame(maxWidth:240).disabled(saving)
                    if !file.copyDirectory.isEmpty { Text(file.copyDirectory).font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    Button("保存副本") { requestCopy(data,to:destination) }.buttonStyle(Primary()).disabled(saving || loading)
                }
            }
        }.padding(embedded ? 12 : 20).frame(minWidth:embedded ? 0 : 570,idealWidth:760,minHeight:embedded ? 0 : 460,idealHeight:620)
        .interactiveDismissDisabled(saving)
        .alert("保存到“\(destination)”？",isPresented:$confirmingTeam) {
            Button("取消",role:.cancel) {}
            Button("保存到团队") {
                if let data, !destination.isEmpty { Task { await save(data) } }
            }
        } message: {
            Text("保存后团队成员可查看“\(file.name)”。")
        }
        .onDisappear { player?.pause(); player = nil; movieFile = nil }
        .task(id:attempt) {
            if file.sensitive { loading = false }
            else { await load() }
        }
    }

    private func requestCopy(_ data:Data,to place:String) {
        destination = place
        guard place.isEmpty else { confirmingTeam = true; return }
        Task { await save(data) }
    }
    @ViewBuilder func content(_ data: Data) -> some View {
        if TaskWorkspaceKind.audioTypes.contains(file.type) {
            InlineAudio { try FileDownload(previewing:data,name:file.name) }.id(file.id)
        } else if let player {
            ChatMoviePlayer(player:player,download:{ Task { await download() } },save:{ choosingVideoSpace = true })
                .confirmationDialog("保存副本",isPresented:$choosingVideoSpace) {
                    Button("个人文件") { requestCopy(data,to:"") }
                    ForEach(destinations,id:\.self) { team in Button(team) { requestCopy(data,to:team) } }
                }
                .frame(maxWidth:.infinity,maxHeight:.infinity)
        } else if file.type == "pdf" {
            if let pdf = PDFDocument(data:data),!pdf.isLocked,pdf.pageCount > 0 { PDFReader(document:pdf) }
            else { ContentUnavailableView("PDF 已加密或无法读取，请下载原文件",systemImage:"doc.questionmark") }
        } else if file.imageMessage || file.category == "图片",let image = NSImage(data:data) {
            ImageReader(image:image)
        } else if let office {
            if ["pptx","ppt"].contains(file.type) { SlideReader(url:office.url) }
            else { QuickPreview(url:office.url) }
        } else if ["html","htm"].contains(file.type), data.count > 2_000_000, data.count <= 5 * 1024 * 1024,
                  let text = String(data:data,encoding:.utf8), !text.contains("\0") {
            OfflineHTML(text:text)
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
        guard !file.tooLargeToPreview else { failure = "文件超过 \(file.previewByteLimit / 1048576) MB 预览上限，可直接下载。"; return }
        do {
            let bytes = try await file.read(login,limit:file.previewByteLimit)
            try Task.checkCancellation()
            guard login.account.id == store.session?.id else { return }
            if file.movie {
                let local = try FileDownload(previewing:bytes,name:file.name)
                movieFile = local
                let video = AVPlayer(url:local.url)
                player = video
                if !embedded { video.play() }
            } else if ["pptx","ppt","docx","xlsx"].contains(file.type) {
                let preview = try await OfficePreview(bytes,type:file.type,name:file.displayName)
                try Task.checkCancellation()
                guard login.account.id == store.session?.id else { return }
                office = preview
            }
            data = bytes
        } catch APIError.http(403,_) { failure = "当前账号无权读取这个文件。" }
        catch APIError.http(404,_) { failure = "文件已移除或当前版本不可用。"; retryPreview = true }
        catch CocoaError.fileReadTooLarge { failure = "文件超过 \(file.previewByteLimit / 1048576) MB 预览上限，可直接下载。" }
        catch CocoaError.fileReadCorruptFile { failure = "系统无法解析此演示文稿，请下载原文件。" }
        catch { failure = error.localizedDescription; retryPreview = true }
        #endif
    }
    func download() async {
        loading = true
        defer { loading = false }
        do {
            guard let url = try await store.downloadFile(file,cached:data) else { return }
            if data != nil { failure = nil }
            copy = nil
            saved = "已下载到 " + url.lastPathComponent
        } catch { failure = error.localizedDescription }
    }
    func save(_ bytes: Data) async {
        guard let login = store.signed,let owner = store.profile?.name else { return }
        guard !saving,destination.isEmpty || destinations.contains(destination) else {
            failure = "当前团队不可写，请重新选择保存位置。"; return
        }
        let progress = Progress(totalUnitCount:Int64(bytes.count))
        upload = progress; failure = nil; saved = nil; copy = nil
        defer { upload = nil }
        do {
            let target = try file.copyTarget(owner:owner,team:destination,prefix:copyID)
            let result = try await target.uploadCopy(bytes,login:login,progress:progress)
            guard login.account.id == store.session?.id else { return }
            copy = result
            copyID = UUID().uuidString
            saved = "已保存至 " + (destination.isEmpty ? "个人文件" : destination) + " / " + result.parentDirectory + result.displayName
        } catch APIError.http(403,_) { failure = "当前账号没有此目录的写入权限。" }
        catch { failure = error.localizedDescription }
    }
}

extension Workspace {
    func downloadFile(_ file:WorkFile,cached:Data? = nil) async throws -> URL? {
        guard let login = signed else { return nil }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = file.displayName
        guard await panel.begin() == .OK,let url = panel.url,login.account.id == session?.id else { return nil }
        if let cached { try cached.write(to:url,options:.atomic) }
        else if case .media = file.source {
            let original = try await file.originalMedia(login)
            guard login.account.id == session?.id else { return nil }
            try withExtendedLifetime(original) {
                let manager = FileManager.default
                if manager.fileExists(atPath:url.path) { _ = try manager.replaceItemAt(url,withItemAt:original.url) }
                else { try manager.moveItem(at:original.url,to:url) }
            }
        }
        else {
            let temp = try await CoreTransport.download(file.request(login))
            let manager = FileManager.default
            defer { try? manager.removeItem(at:temp) }
            guard login.account.id == session?.id else { return nil }
            if manager.fileExists(atPath:url.path) { _ = try manager.replaceItemAt(url,withItemAt:temp) }
            else { try manager.moveItem(at:temp,to:url) }
        }
        return url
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

struct MarkdownHeading {
    let level: Int
    let text: String

    init?(_ line:String) {
        let marks = line.prefix { $0 == "#" }.count
        let tail = line.dropFirst(marks)
        guard (1...6).contains(marks),tail.first == " " else { return nil }
        level = marks
        text = String(tail.dropFirst())
    }
}

struct MarkdownDocument: View {
    let text: String
    var body: some View {
        let lines = text.components(separatedBy:"\n")
        LazyVStack(alignment:.leading,spacing:3) {
            ForEach(lines.indices,id:\.self) { index in
                let line = lines[index]
                let heading = MarkdownHeading(line)
                let content = heading?.text ?? (line.hasPrefix("- ") ? "• " + line.dropFirst(2) : line)
                if line.isEmpty { Color.clear.frame(height:7) }
                else {
                    Text((try? AttributedString(markdown:content,options:.init(interpretedSyntax:.inlineOnlyPreservingWhitespace))) ?? AttributedString(content))
                        .font(.system(size:heading.map { max(15,22 - CGFloat($0.level) * 2) } ?? 14,weight:heading == nil ? .regular : .medium))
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
    static func dismantleNSView(_ view:QLPreviewView,coordinator:()) { view.close() }
}
