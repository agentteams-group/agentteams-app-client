import SwiftUI
import ATCore
import UniformTypeIdentifiers

private let agentScope = "/agents"
private let agentRoot = ".agent-exports"


struct VoiceFileRequest: Equatable {
    var team = ""
    let query: String
    var preview = false

    static func uniqueFile(_ query: String, in files: [BrowserFile]) -> BrowserFile? {
        guard !query.isEmpty else { return nil }
        let candidates = files.filter { $0.path.joined(separator:"/").localizedCaseInsensitiveContains(query) }
        let exact = candidates.filter { $0.name.localizedCaseInsensitiveCompare(query) == .orderedSame }
        if exact.count == 1 { return exact.first }
        return candidates.count == 1 ? candidates.first : nil
    }
}

enum BrowserFile: Hashable, Identifiable {
    case workspace(WorkspaceFile)
    case team(TeamFile)

    var id: Self { self }
    var isVideo: Bool {
        #if os(iOS)
        if case let .workspace(file) = self, file.isVideo { return true }
        return ["mp4","mov","m4v"].contains((name as NSString).pathExtension.lowercased())
        #else
        return false
        #endif
    }
    var hasThumbnail: Bool {
        isVideo || ["pdf","ppt","pptx","html","htm","jpg","jpeg","png","gif","webp","heic"].contains((name as NSString).pathExtension.lowercased())
    }
    var name: String {
        switch self { case let .workspace(file): file.name; case let .team(file): file.name }
    }
    var displayName: String {
        if case .team(let file) = self { return SaveDirectory.storedName(file.name) ?? file.displayName }
        if case .workspace(let file) = self, case .personal = file.source {
            return SaveDirectory.storedName(name) ?? name
        }
        return SaveDirectory.displayName(for:path) ?? name
    }
    var size: Int64? {
        switch self { case let .workspace(file): file.size; case let .team(file): file.size }
    }
    var path: [String] {
        switch self { case let .workspace(file): Array(file.path.dropFirst(3)); case let .team(file): file.components }
    }
    var source: String {
        switch self {
        case let .team(file): return ([file.team] + path.dropLast()).joined(separator:" / ")
        case let .workspace(file):
            switch file.source {
            case .matrix: return "会话附件"
            case let .artifact(task, _, _, _): return "任务 / " + task
            case let .personal(_, folder):
                if folder.first == agentRoot { return (["Agent 文件"] + folder.dropFirst()).joined(separator:" / ") }
                return (["个人文件"] + folder).joined(separator:" / ")
            }
        }
    }
    // Preview and sharing must both recheck access after the download.
    @MainActor func original(in store: AppStore, session: AccountSession) async throws -> FileDownload? {
        let result: FileDownload
        switch self {
        case .workspace(let entry):
            result = try await store.api.localFile(session,file:entry)
        case .team(let entry):
            guard entry.isVisible(in:store.teams) else { return nil }
            result = try await store.api.localFile(session,file:entry)
            guard entry.isVisible(in:store.teams), store.session?.dashboardID == session.dashboardID else { return nil }
        }
        guard !Task.isCancelled, store.session?.id == session.id else { return nil }
        return result
    }

    var destination: SaveDirectory? {
        guard case let .workspace(file) = self else { return nil }
        switch file.source { case .artifact: return .task; case .matrix: return .chat; case .personal: return nil }
    }
}

struct FileBrowser: View {
    let store: AppStore
    var voiceSearch: Binding<VoiceFileRequest?>? = nil
    var pick: ((BrowserFile) -> Void)?
    @State private var pickerTeam = ""
    @State private var pickerFolders: [String:[String]] = [:]

    private var selection: String {
        get { pick == nil ? store.fileTeam : pickerTeam }
        nonmutating set { if pick == nil { store.fileTeam = newValue } else { pickerTeam = newValue } }
    }
    private var team: Team? { store.teams.first { $0.name == selection } }

    var body: some View {
        VStack(alignment:.leading, spacing:0) {
            let scopes = FileScopes(teams:store.teams,selection:Binding(get:{ selection },set:{ selection = $0 }))
            if !selection.isEmpty && selection != agentScope && team == nil {
                scopes
                Text("当前团队不可访问，请切换文件区。")
            } else if team != nil && store.session?.dashboardID == nil {
                scopes
                DashboardConnection(store:store)
            } else {
                let scope = selection
                FileListing(store:store, agent:scope == agentScope, team:team, scopes:scopes, pick:pick, folder:Binding(get:{
                    (pick == nil ? store.fileFolders : pickerFolders)[scope] ?? []
                }, set:{
                    if pick == nil { store.fileFolders[scope] = $0 } else { pickerFolders[scope] = $0 }
                }),voiceSearch:voiceSearch).id([scope, team?.title ?? "", store.session?.dashboardID?.uuidString ?? ""])
            }
        }.frame(maxHeight:.infinity,alignment:.topLeading).padding(.horizontal,14).font(.copy)
    }
}

private struct FileScopes: View {
    let teams: [Team]
    @Binding var selection: String

    private func tab(_ title: String, selected: Bool) -> some View {
        Text(title).font(.copy.weight(selected ? .medium : .regular)).lineLimit(1)
            .foregroundStyle(selected ? Color.ink : Color.muted)
            .padding(.horizontal,7).frame(minWidth:44,minHeight:44)
            .overlay(alignment:.bottom) { if selected { Color.tabIndicator.frame(height:2) } }
            .contentShape(Rectangle())
    }

    var body: some View {
        HStack(spacing:0) {
            Button { selection = "" } label: { tab("个人文件",selected:selection.isEmpty) }
            if let first = teams.first {
                if teams.count == 1 {
                    Button { selection = first.name } label: { tab("团队文件",selected:!selection.isEmpty && selection != agentScope) }
                } else {
                    Menu {
                        Picker("团队文件",selection:$selection) {
                            ForEach(teams) { team in Text(team.title).tag(team.name) }
                        }
                    } label: { tab("团队文件",selected:!selection.isEmpty && selection != agentScope) }
                    .accessibilityValue(teams.first { $0.name == selection }?.title ?? "")
                }
            }
            Button { selection = agentScope } label: { tab("Agent 文件",selected:selection == agentScope) }
        }.buttonStyle(.plain)
    }
}

private struct FileListing: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    struct Entry: Identifiable {
        let name: String
        let file: BrowserFile?
        var id: String { name + (file == nil ? "/" : "") }
    }
    let store: AppStore
    let agent: Bool
    let team: Team?
    let scopes: FileScopes
    let pick: ((BrowserFile) -> Void)?
    @Binding var folder: [String]
    var voiceSearch: Binding<VoiceFileRequest?>?
    @State private var tree = false
    @State private var grid = false
    @State private var expanded = Set<[String]>()
    @State private var entries: [[String]:[Entry]] = [:]
    @State private var previewQuery: String?
    @State private var previewFile: BrowserFile?
    @State private var matches: [BrowserFile] = []
    @State private var search = ""
    @FocusState private var searchFocused: Bool
    @State private var loading = false
    @State private var failure: String?
    @State private var expired = false
    @State private var request = UUID()
    @State private var loaded: [String]?
    private var listing: [String] { folder + [search.isEmpty ? "list" : "search"] }

    struct Item: Identifiable {
        let path: [String]
        let directory: Bool
        var id: [String] { path }
    }
    @State private var source: Item?
    @State private var copying = false
    @State private var deleting: Item?
    @State private var creating = false
    @State private var importing = false
    @State private var name = ""
    @State private var busy = false
    @State private var hovering: [String]?
    @State private var dragID = UUID().uuidString
    @State private var searching = false
    private var root: [String] { agent ? [agentRoot] : [] }
    private var editing: Bool { pick == nil && !agent && (team == nil || store.profile?.permissionLevel == 1) }
    private var showSearch: Bool { searching || !search.isEmpty }

    var body: some View {
        content
            .tint(Color.tabIndicator)
            .disabled(busy)
            .overlay { if busy { ProgressView().padding().background(.regularMaterial,in:RoundedRectangle(cornerRadius:12)) } }
            .alert("新建文件夹",isPresented:$creating) {
                TextField("文件夹名称",text:$name)
                Button("取消",role:.cancel) {}
                Button("创建") {
                    let target = folder + [name.trimmingCharacters(in:.whitespacesAndNewlines),".keep"]
                    perform { session,area in
                        try await store.api.createFile(session,area:area,path:target,data:Data())
                    }
                }.disabled(!available(name.trimmingCharacters(in:.whitespacesAndNewlines)))
            } message: { Text("请输入不重复的名称，不能包含斜杠。") }
            .alert("确认删除？",isPresented:Binding(get:{deleting != nil},set:{if !$0 { deleting = nil }}),presenting:deleting) { item in
                Button("取消",role:.cancel) {}
                Button("删除",role:.destructive) { transfer(item,to:nil) }
            } message: { item in
                Text("将删除「" + (item.path.last ?? "") + "」" + (item.directory ? "及其全部内容" : "") + (team == nil ? "，可从回收站恢复文件。" : "，所有团队成员都将无法访问，无法撤销。"))
            }
            .fileImporter(isPresented:$importing,allowedContentTypes:[.data]) { result in
                guard case let .success(url) = result else {
                    if case let .failure(error) = result { failure = error.localizedDescription }
                    return
                }
                guard available(url.lastPathComponent) else { failure = "名称无效或已有同名文件。"; return }
                let target = folder + [url.lastPathComponent]
                perform { session,area in
                    let data = try await Task.detached {
                        let access = url.startAccessingSecurityScopedResource()
                        defer { if access { url.stopAccessingSecurityScopedResource() } }
                        let handle = try FileHandle(forReadingFrom:url)
                        defer { try? handle.close() }
                        return try handle.read(upToCount:64 * 1024 * 1024 + 1) ?? Data()
                    }.value
                    try await store.api.createFile(session,area:area,path:target,data:data)
                }
            }
    }

    private var content: some View {
        VStack(alignment:.leading, spacing:0) {
            HStack(spacing:0) {
                if showSearch {
                    WorkspaceSearchField(title:"搜索文件名或路径",shortTitle:"搜索文件",text:$search)
                        .focused($searchFocused)
                } else {
                    ScrollView(.horizontal,showsIndicators:false) { scopes.disabled(source != nil) }
                    if source == nil {
                        Button { searching = true; searchFocused = true } label: {
                            Image(systemName:"magnifyingglass").frame(width:40,height:44)
                        }.accessibilityLabel("搜索文件")
                    }
                    if editing && !managed(folder) {
                        Menu {
                            Button("新建文件夹",systemImage:"folder.badge.plus") { name = ""; creating = true }
                            if source == nil { Button("上传文件",systemImage:"arrow.up.doc") { importing = true } }
                        } label: {
                            Image(systemName:"plus").frame(width:40,height:44)
                        }.accessibilityLabel("新建或上传").disabled(loading)
                    }
                }
                if showSearch {
                    Button { search = ""; searching = false } label: { Image(systemName:"xmark.circle.fill").dynamicTypeSize(...DynamicTypeSize.xxxLarge).frame(width:44,height:44) }
                        .accessibilityLabel("清空搜索")
                } else {
                    Menu {
                        Button("列表",systemImage:"list.bullet") { tree = false; grid = false }
                        Button("目录树",systemImage:"list.bullet.indent") { tree = true; grid = false }.disabled(source != nil)
                        Button("网格",systemImage:"square.grid.2x2") { grid = true; tree = false }
                        Button("刷新",systemImage:"arrow.clockwise") { Task { await load() } }
                    } label: {
                        Image(systemName:grid ? "square.grid.2x2" : (tree ? "list.bullet.indent" : "list.bullet"))
                            .frame(width:44,height:44)
                    }.accessibilityLabel("文件视图")
                }
            }
            if let source {
                HStack {
                    Button("取消") { self.source = nil; folder = Array(source.path.dropLast()) }
                    Text(source.path.last ?? "").lineLimit(1).truncationMode(.middle).foregroundStyle(Color.muted)
                    Spacer()
                    Button(copying ? "复制到此处" : "移动到此处") {
                        transfer(source,to:folder,copy:copying)
                    }.disabled(loading || managed(folder) || FileArea.destination(source.path,in:folder,copying:copying) == nil)
                }.frame(minHeight:44)
            }
            if search.isEmpty && !folder.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        drop([]) { Button("根目录") { folder = [] }.frame(minHeight:44) }
                        ForEach(folder.indices,id:\.self) { index in
                            Image(systemName:"chevron.right").foregroundStyle(Color.muted)
                            let target = Array(folder.prefix(index + 1))
                            drop(target) { Button(folder[index]) { folder = target }.frame(minHeight:44) }
                        }
                    }
                }
            }
            if loading { ProgressView("读取中…") }
            if expired { DashboardConnection(store:store,expired:true) }
            else if let failure {
                ErrorBanner(text:failure)
                Button("重试") { Task { await load() } }.buttonStyle(ActionStyle(primary:false))
            }
            ScrollView {
                if search.isEmpty {
                    if !loading && failure == nil && (entries[folder]?.isEmpty == true || (source != nil && entries[folder]?.allSatisfy { $0.file != nil } == true)) {
                        Text(source != nil ? "没有下级文件夹" : (agent && folder.isEmpty ? "暂无已导入的 Agent 文件" : "此目录为空")).foregroundStyle(Color.muted).padding()
                    }
                    rows(folder)
                } else {
                    let files = matches.filter { $0.path.joined(separator:"/").localizedCaseInsensitiveContains(search) || $0.displayName.localizedCaseInsensitiveContains(search) }
                    if !loading && failure == nil && files.isEmpty { Text("此文件区中没有匹配项").foregroundStyle(Color.muted) }
                    LazyVStack(alignment:.leading, spacing:6) {
                        ForEach(files) { file in
                            VStack(alignment:.leading,spacing:2) {
                                row(file).simultaneousGesture(TapGesture().onEnded { searchFocused = false })
                                Text(file.source).font(.meta).foregroundStyle(Color.muted)
                            }
                        }
                    }
                }
            }.contentMargins(.top,folder.isEmpty || !search.isEmpty ? 10 : 2,for:.scrollContent)
            .scrollDismissesKeyboard(.immediately).refreshable { await load() }
        }.onChange(of:voiceSearch?.wrappedValue,initial:true) { _, query in
            guard let query, query.team == (agent ? agentScope : team?.name ?? "") else { return }
            search = query.query
            previewQuery = query.preview ? query.query : nil
            voiceSearch?.wrappedValue = nil
            presentMatchingFile()
        }.onChange(of:loaded) { _, _ in
            presentMatchingFile()
        }.onChange(of:search) { _, value in
            if previewQuery != value { previewQuery = nil }
        }.navigationDestination(item:$previewFile) { file in
            FilePreview(store:store,file:file)
                .onAppear { store.lastVoiceFile = VoiceFileRequest(team:agent ? agentScope : team?.name ?? "",query:file.path.joined(separator:"/"),preview:true) }
        }.task(id:listing) {
            guard loaded != listing else { return }
            expanded = []
            await load()
        }
    }

    @ViewBuilder private func row(_ file: BrowserFile) -> some View {
        if source == nil {
            actions(Item(path:file.path,directory:false)) { fileLink(file) }
        }
    }

    @ViewBuilder private func fileLink(_ file: BrowserFile) -> some View {
        if let pick {
            Button { pick(file) } label: {
                Label(file.displayName,systemImage:team == nil ? "paperclip" : "link")
                    .frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
            }
        } else {
            NavigationLink { FilePreview(store:store,file:file) } label: {
                #if os(iOS)
                if grid {
                    VStack(alignment:.leading,spacing:5) {
                        FileThumbnail(store:store,file:file,grid:true).id(file).id(store.session?.dashboardID)
                        Text(file.displayName).font(.copy).lineLimit(2).truncationMode(.middle)
                        if let size = file.size {
                            Text(ByteCountFormatter.string(fromByteCount:size,countStyle:.file)).font(.meta).foregroundStyle(Color.muted)
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                } else {
                    FileRow(store:store,item:file).metadata(largeText:typeSize.isAccessibilitySize,browser:true)
                }
                #else
                FileRow(store:store,item:file).metadata(largeText:false)
                #endif
            }.buttonStyle(.plain)
        }
    }

    private func rows(_ prefix: [String]) -> AnyView {
        AnyView(LazyVGrid(columns:Array(repeating:GridItem(.flexible()), count:grid ? 2 : 1),spacing:6) {
            ForEach((entries[prefix] ?? []).sorted { $0.file == nil && $1.file != nil }) { entry in
                if let file = entry.file { row(file) }
                else {
                    let child = prefix + [entry.name]
                    let open = tree && expanded.contains(child)
                    drop(child) {
                        actions(Item(path:child,directory:true)) {
                            Button {
                                if !tree { folder = child }
                                else if open { expanded.remove(child) }
                                else { expanded.insert(child) }
                            } label: {
                                HStack(spacing:8) {
                                    Image(systemName:open ? "folder.fill" : "folder")
                                        .foregroundStyle(Color.tabIndicator).frame(width:44)
                                    Text(entry.name).foregroundStyle(Color.ink).lineLimit(2)
                                    Spacer()
                                    Image(systemName:open ? "chevron.down" : "chevron.right")
                                        .font(.meta).foregroundStyle(Color.muted)
                                }.padding(.horizontal,8).frame(minHeight:54).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }.disabled(source?.directory == true && child == source?.path)
                    if open {
                        if let items = entries[child] {
                            if items.isEmpty { Text("此目录为空").foregroundStyle(Color.muted) }
                            else { rows(child).padding(.leading,12) }
                        } else {
                            ProgressView().task {
                                guard let session = store.session else { return }
                                do {
                                    let items = try await list(session, root + child)
                                    if !Task.isCancelled { entries[child] = items }
                                } catch { if !Task.isCancelled { expanded.remove(child); show(error) } }
                            }
                        }
                    }
                }
            }
        })
    }

    private func presentMatchingFile() {
        guard let query = previewQuery, !query.isEmpty, search == query, loaded == listing else { return }
        previewQuery = nil
        previewFile = VoiceFileRequest.uniqueFile(query,in:matches)
    }

    private func show(_ error: Error) {
        if case APIError.http(401, _) = error, team != nil {
            expired = true
            entries = [:]
            matches = []
            return
        }
        failure = error.localizedDescription
    }

    private func list(_ session: AccountSession, _ path: [String]) async throws -> [Entry] {
        if let team {
            let files = try await store.api.teamFiles(session, team:team, folder:path)
            return files.map { Entry(name:$0.name, file:$0.directory ? nil : .team($0)) }
        }
        guard let owner = store.profile?.name else { throw APIError.invalidResponse }
        let result = try await store.api.request(Directory.self,server:session.controller,
            path:["api","v1","humans",owner,"files"] + path, token:session.accessToken, query:path.isEmpty ? [:] : ["list":"1"])
        return (result.entries ?? []).filter { WorkspaceFile.safeName($0.name) && !(path.isEmpty && $0.name == agentRoot && $0.type == "directory") }.map {
            Entry(name:$0.name, file:$0.type == "directory" ? nil :
                .workspace(WorkspaceFile(name:$0.name,source:.personal(owner:owner,folder:path),size:$0.size)))
        }
    }

    private func load() async {
        guard let session = store.session, let owner = store.profile?.name else { return }
        let token = UUID()
        loaded = nil
        request = token
        failure = nil; expired = false; loading = true
        defer { if token == request { loading = false } }
        do {
            if search.isEmpty {
                let path = folder
                let result = try await list(session,root + path)
                guard token == request, !Task.isCancelled else { return }
                loaded = listing
                entries = [path:result]
                expanded = []
                return
            }
            matches = []
            if let team {
                try await Task.sleep(for:.milliseconds(350))
                var pending: [[String]] = [[]]
                while let path = pending.popLast() {
                    let files = try await store.api.teamFiles(session,team:team,folder:path)
                    guard token == request, !Task.isCancelled else { return }
                    pending += files.filter(\.directory).map(\.components)
                    matches += files.filter { !$0.directory }.map(BrowserFile.team)
                }
            } else {
                var query = ["recursive":"1"]
                var cursors = Set<String>()
                while true {
                    let page = try await store.api.request(FilePage.self,server:session.controller,
                        path:["api","v1","humans",owner,"files"],token:session.accessToken,query:query)
                    guard token == request, !Task.isCancelled else { return }
                    matches += page.entries.compactMap { $0.file(owner:owner).map(BrowserFile.workspace) }.filter { ($0.path.first == agentRoot && $0.path.count > 1) == agent && $0.name != ".keep" }
                    guard let next = page.nextKey, !next.isEmpty, cursors.insert(next).inserted else { break }
                    query["cursor"] = next
                }
            }
            if token == request && !Task.isCancelled { loaded = listing }
        } catch { if token == request && !Task.isCancelled { show(error) } }
    }
}

private extension FileListing {
    func available(_ name: String) -> Bool {
        FileArea.validName(name) && !(folder.isEmpty && team == nil && name == agentRoot) &&
        entries[folder]?.contains(where:{ $0.name == name }) == false
    }

    func managed(_ path: [String]) -> Bool {
        team != nil && ["projects","tasks"].contains(path.first ?? "")
    }

    @ViewBuilder func actions<Content: View>(_ item: Item, @ViewBuilder content: () -> Content) -> some View {
        if editing && source == nil && !managed(item.path) {
            HStack(spacing:0) {
                content().frame(maxWidth:.infinity,alignment:.leading)
                    .draggable(dragID + item.path.joined(separator:"/"))
                Menu {
                    Button("移动到…",systemImage:"folder") { begin(item,copy:false) }
                    Button("复制到…",systemImage:"doc.on.doc") { begin(item,copy:true) }
                    Divider()
                    Button("删除",systemImage:"trash",role:.destructive) { deleting = item }
                } label: {
                    Image(systemName:"ellipsis").foregroundStyle(Color.muted).frame(width:40,height:44).contentShape(Rectangle())
                }.accessibilityLabel("更多操作，" + (item.path.last ?? ""))
            }
        } else { content() }
    }

    func begin(_ item: Item, copy: Bool) {
        search = ""; searching = false; tree = false
        folder = Array(item.path.dropLast())
        copying = copy
        source = item
    }

    func drop<Content: View>(_ target: [String], @ViewBuilder content: () -> Content) -> some View {
        content().background(hovering == target ? Color.selected : .clear,in:RoundedRectangle(cornerRadius:8))
            .dropDestination(for:String.self) { values,_ in
                guard editing, !busy, source == nil, !managed(target), let value = values.first,
                      value.hasPrefix(dragID) else { return false }
                let path = String(value.dropFirst(dragID.count)).components(separatedBy:"/")
                guard let entry = entries[Array(path.dropLast())]?.first(where:{ $0.name == path.last }),
                      FileArea.destination(path,in:target,copying:false) != nil else { return false }
                transfer(Item(path:path,directory:entry.file == nil),to:target)
                return true
            } isTargeted: { hovering = $0 ? target : nil }
    }

    func perform(_ action: @escaping @MainActor (AccountSession, FileArea) async throws -> Void) {
        guard editing, !busy, let session = store.session, let owner = store.profile?.name else { return }
        busy = true
        failure = nil
        Task {
            defer { busy = false }
            do {
                try await action(session,FileArea(owner:owner,team:team))
                source = nil
                await load()
            } catch {
                await load()
                show(error)
            }
        }
    }

    func transfer(_ item: Item, to target: [String]?, copy: Bool = false) {
        perform { session,area in
            var destination: [String]?
            if let target {
                guard let dest = FileArea.destination(item.path,in:target,copying:copy),
                      !managed(dest), !(team == nil && dest.first == agentRoot),
                      !(try await list(session,target)).contains(where:{ $0.name == dest.last }) else {
                    throw APIError.http(409,"目标不可用或已有同名项目。")
                }
                destination = dest
            }
            var pending = item.directory ? [item.path] : []
            var paths = item.directory ? [] : [item.path]
            while let dir = pending.popLast() {
                if let team {
                    for file in try await store.api.teamFiles(session,team:team,folder:dir,includeMarkers:true) {
                        if file.directory { pending.append(file.components) }
                        else { paths.append(file.components) }
                    }
                    continue
                }
                for entry in try await list(session,dir) {
                    if entry.file == nil { pending.append(dir + [entry.name]) }
                    else { paths.append(dir + [entry.name]) }
                }
                paths.append(dir + [".keep"])
            }
            // Verify all destination objects before removing any source.
            var originals: [([String],String)] = []
            for path in paths {
                let bytes: Data
                do { bytes = try await store.api.fileRequest(session,area:area,path:path) }
                catch APIError.http(404,_) where path.last == ".keep" { continue }
                if let destination {
                    let dest = destination + path.dropFirst(item.path.count)
                    try await store.api.createFile(session,area:area,path:Array(dest),data:bytes)
                }
                if !copy { originals.append((path,APIClient.fileDigest(bytes))) }
            }
            for (path,digest) in originals {
                _ = try await store.api.fileRequest(session,area:area,path:path,method:"DELETE",digest:digest)
            }
        }
    }
}
