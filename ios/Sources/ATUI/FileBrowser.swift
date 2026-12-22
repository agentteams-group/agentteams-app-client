import SwiftUI
import ATCore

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
        if case .team(let file) = self { return file.displayName }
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
            case let .personal(_, folder): return (["个人文件"] + folder).joined(separator:" / ")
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
            if !selection.isEmpty && team == nil {
                scopes
                Text("当前团队不可访问，请切换文件区。")
            } else if team != nil && store.session?.dashboardID == nil {
                scopes
                DashboardConnection(store:store)
            } else {
                let scope = selection
                FileListing(store:store, team:team, scopes:scopes, pick:pick, folder:Binding(get:{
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
                    Button { selection = first.name } label: { tab("团队文件",selected:!selection.isEmpty) }
                } else {
                    Menu {
                        Picker("团队文件",selection:$selection) {
                            ForEach(teams) { team in Text(team.title).tag(team.name) }
                        }
                    } label: { tab("团队文件",selected:!selection.isEmpty) }
                    .accessibilityValue(teams.first { $0.name == selection }?.title ?? "")
                }
            }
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

    var body: some View {
        VStack(alignment:.leading, spacing:0) {
            HStack(spacing:0) {
                ScrollView(.horizontal,showsIndicators:false) { scopes }
                    .frame(maxWidth:158).padding(.trailing,6)
                WorkspaceSearchField(title:"搜索文件名或路径",shortTitle:"搜索文件",text:$search)
                    .focused($searchFocused)
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName:"xmark.circle.fill").dynamicTypeSize(...DynamicTypeSize.xxxLarge).frame(width:44,height:44) }
                        .accessibilityLabel("清空搜索")
                } else {
                    Menu {
                        Button("列表",systemImage:"list.bullet") { tree = false; grid = false }
                        Button("目录树",systemImage:"list.bullet.indent") { tree = true; grid = false }
                        Button("网格",systemImage:"square.grid.2x2") { grid = true; tree = false }
                        Button("刷新",systemImage:"arrow.clockwise") { Task { await load() } }
                    } label: {
                        Image(systemName:grid ? "square.grid.2x2" : (tree ? "list.bullet.indent" : "list.bullet"))
                            .frame(width:44,height:44)
                    }.accessibilityLabel("文件视图")
                }
            }
            if search.isEmpty && !folder.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        Button("根目录") { folder = [] }.frame(minHeight:44)
                        ForEach(folder.indices,id:\.self) { index in
                            Image(systemName:"chevron.right").foregroundStyle(Color.muted)
                            Button(folder[index]) { folder = Array(folder.prefix(index + 1)) }.frame(minHeight:44)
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
                    if !loading && failure == nil && entries[folder]?.isEmpty == true { Text("此目录为空").padding() }
                    rows(folder)
                } else {
                    let files = matches.filter { $0.path.joined(separator:"/").localizedCaseInsensitiveContains(search) }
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
            }.scrollDismissesKeyboard(.immediately).refreshable { await load() }
        }.onChange(of:voiceSearch?.wrappedValue,initial:true) { _, query in
            guard let query, query.team == (team?.name ?? "") else { return }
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
                .onAppear { store.lastVoiceFile = VoiceFileRequest(team:team?.name ?? "",query:file.path.joined(separator:"/"),preview:true) }
        }.task(id:listing) {
            guard loaded != listing else { return }
            expanded = []
            await load()
        }
    }

    @ViewBuilder private func row(_ file: BrowserFile) -> some View {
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
            ForEach(entries[prefix] ?? []) { entry in
                if let file = entry.file { row(file) }
                else {
                    let child = prefix + [entry.name]
                    let open = tree && expanded.contains(child)
                    Button {
                        if !tree { folder = child }
                        else if open { expanded.remove(child) }
                        else { expanded.insert(child) }
                    } label: {
                        Label(entry.name,systemImage:open ? "folder.fill" : "folder")
                            .frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
                    }
                    if open {
                        if let items = entries[child] {
                            if items.isEmpty { Text("此目录为空").foregroundStyle(Color.muted) }
                            else { rows(child).padding(.leading,12) }
                        } else {
                            ProgressView().task {
                                guard let session = store.session else { return }
                                do {
                                    let items = try await list(session, child)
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
        return (result.entries ?? []).filter { WorkspaceFile.safeName($0.name) }.map {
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
                let result = try await list(session,path)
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
                    matches += page.entries.compactMap { $0.file(owner:owner).map(BrowserFile.workspace) }
                    guard let next = page.nextKey, !next.isEmpty, cursors.insert(next).inserted else { break }
                    query["cursor"] = next
                }
            }
            if token == request && !Task.isCancelled { loaded = listing }
        } catch { if token == request && !Task.isCancelled { show(error) } }
    }
}
