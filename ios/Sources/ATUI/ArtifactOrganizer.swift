import SwiftUI
import ATCore
import UniformTypeIdentifiers

struct ArtifactOrganizer<Navigation: View>: View {
    let store: AppStore
    let session: AccountSession
    let owner, scope: String
    let task: BoardTask?
    let origins: ArtifactOrigins?
    let files: [WorkspaceFile]
    let filter: ArtifactFilter
    let refresh: Int
    let byName: Bool
    let onUpload: () -> Void
    @ViewBuilder let navigation: () -> Navigation
    @State private var library = ArtifactLibrary()
    @State private var path = ""
    @State private var name = ""
    @State private var creating = false
    @State private var moveAfterCreate: String?
    @State private var deletion: String?
    @State private var importing = false
    @State private var ready = false
    @State private var busy = false
    @State private var failure: String?
    @State private var hover: String?
    @State private var dragToken = UUID().uuidString
    @State private var locations: [WorkspaceFile:ArtifactLocations] = [:]
    private struct Lookup: Equatable {
        let files: [WorkspaceFile]
        let teams: [Team]
        let dashboard: UUID?
        let refresh: Int
    }

    private var parent: String { path.split(separator:"/").dropLast().joined(separator:"/") }
    private var folders: [String] {
        library.folders.filter { $0.split(separator:"/").dropLast().joined(separator:"/") == path }.sorted()
    }
    private func key(_ file: WorkspaceFile) -> String {
        if case let .artifact(task,_,id,version) = file.source {
            return "task:" + ArtifactLibrary.digest([task,id ?? "",version ?? "",file.name])
        }
        return "upload:" + file.name
    }
    private var rows: [WorkspaceFile] {
        let uploads = library.uploads.compactMap { value -> WorkspaceFile? in
            guard WorkspaceFile.safeName(value), filter.matches(value) else { return nil }
            return WorkspaceFile(name:value,source:.personal(owner:owner,folder:[SaveDirectory.task.rawValue]))
        }
        let visible = (uploads + files).filter { library.removed?.contains(key($0)) != true && filter.matches($0.name) && (library.locations[key($0)] ?? "") == path }
        return byName ? visible.sorted { BrowserFile.workspace($0).displayName.localizedStandardCompare(BrowserFile.workspace($1).displayName) == .orderedAscending } : visible
    }

    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:0) {
                if path.isEmpty { navigation() }
                else {
                    destination(parent) {
                        Button { path = parent } label: {
                            Label(String(path.split(separator:"/").last ?? ""),systemImage:"arrow.turn.up.left")
                                .lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
                                .frame(minHeight:44).contentShape(Rectangle())
                        }.accessibilityHint("返回上一级")
                    }
                }
                Button { moveAfterCreate = nil; name = ""; creating = true } label: {
                    Image(systemName:"folder.badge.plus").frame(width:44,height:44)
                }.accessibilityLabel("新建文件夹").disabled(!ready || busy)
                Button { importing = true } label: {
                    Image(systemName:"arrow.up.doc").frame(width:44,height:44)
                }.accessibilityLabel("上传文件").disabled(!ready || busy)
            }.foregroundStyle(Color.ink)
            if busy { ProgressView().frame(maxWidth:.infinity) }
            if !ready && failure == nil { ProgressView("加载目录…").frame(maxWidth:.infinity) }
            if let failure {
                ErrorBanner(text:failure)
                Button("重新加载") { Task { await load() } }.frame(minHeight:44)
            }
            ForEach(folders,id:\.self) { folder in
                destination(folder) {
                    movable("folder:" + folder) {
                        Button { path = folder } label: {
                            HStack(spacing:10) {
                                Image(systemName:"folder.fill").foregroundStyle(Color.tabIndicator)
                                    .frame(width:32,height:32).background(Color.canvas,in:RoundedRectangle(cornerRadius:6))
                                Text(String(folder.split(separator:"/").last ?? "")).font(.copy.weight(.medium)).lineLimit(2)
                                Spacer()
                                Image(systemName:"chevron.right").font(.meta).foregroundStyle(Color.muted)
                            }.frame(minHeight:54).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
                Divider()
            }
            ForEach(rows) { file in
                movable(key(file)) {
                    ZStack(alignment:.leading) {
                        FileRow(store:store,file:file,inList:true,origin:origins?.title(file) ?? (key(file).hasPrefix("upload:") ? "个人上传" : nil),
                                target:task.flatMap { origins?.target(file,in:$0) })
                        if let found = locations[file] {
                            ArtifactLocationButton(store:store,session:session,owner:owner,file:file,found:found) {
                                locations[file] = $0
                            }
                        }
                    }
                }
                Divider()
            }
            if ready && folders.isEmpty && rows.isEmpty {
                ContentUnavailableView(filter == .all ? "此目录为空" : "暂无匹配的产物",systemImage:"folder",
                    description:Text(filter == .all ? "从本地上传文件，或先创建文件夹" : "试试切换文件类型"))
            }
        }
        .task(id:refresh) { await load() }
        .task(id:Lookup(files:files,teams:store.teams,dashboard:session.dashboardID,refresh:refresh)) {
            locations = [:]
            guard !files.isEmpty else { return }
            let matches = try? await store.api.artifactLocations(session,files:files,owner:owner,teams:store.teams)
            guard !Task.isCancelled, store.session?.id == session.id else { return }
            locations = matches ?? [:]
        }
        .alert(moveAfterCreate == nil ? "新建文件夹" : "新建文件夹并移入",isPresented:$creating) {
            TextField("文件夹名称",text:$name)
            Button("取消",role:.cancel) {}
            Button(moveAfterCreate == nil ? "创建" : "创建并移入") {
                guard let next = library.adding(name,in:path), let folder = next.folders.last else { return }
                if let item = moveAfterCreate {
                    if let moved = next.moving(item,to:folder) { save(moved) }
                } else { save(next) }
            }
                .disabled(library.adding(name,in:path) == nil)
        } message: { Text("请输入不重复的名称，不能包含斜杠") }
        .alert("从我的产物中删除？",isPresented:Binding(get:{deletion != nil},set:{if !$0 { deletion = nil }}),presenting:deletion) { item in
            Button("取消",role:.cancel) {}
            Button("删除",role:.destructive) { save(library.deleting(item)) }
        } message: { item in
            Text((item.hasPrefix("folder:") ? "将移除此文件夹和其中的全部产物。" : "") + "保留任务原件、聊天记录和文件区副本。")
        }
        .fileImporter(isPresented:$importing,allowedContentTypes:[.data]) { result in
            do { try upload(result.get()) } catch { failure = error.localizedDescription }
        }
    }

    private func movable<Content:View>(_ item: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing:0) {
            content().frame(maxWidth:.infinity,alignment:.leading).draggable(dragToken + item)
            Menu {
                Menu("移动到…",systemImage:"folder") {
                ForEach([""] + library.folders.sorted(),id:\.self) { target in
                    if let next = library.moving(item,to:target) {
                        Button(target.isEmpty ? "根目录" : target) { save(next) }
                    }
                }
                Button("新建文件夹并移入") { moveAfterCreate = item; name = ""; creating = true }
                }
                Button("删除",systemImage:"trash",role:.destructive) { deletion = item }
            } label: {
                Image(systemName:"ellipsis").frame(width:44,height:44)
            }.accessibilityLabel("产物操作").disabled(!ready || busy)
        }
    }

    private func destination<Content:View>(_ target: String, @ViewBuilder content: () -> Content) -> some View {
        content().background(hover == target ? Color.selected : .clear,in:RoundedRectangle(cornerRadius:8))
            .dropDestination(for:String.self) { values,_ in
                guard ready, !busy, let value = values.first, value.hasPrefix(dragToken),
                      let next = library.moving(String(value.dropFirst(dragToken.count)),to:target) else { return false }
                save(next)
                return true
            } isTargeted: { active in hover = active ? target : nil }
    }

    @MainActor private func load() async {
        guard !busy else { return }
        ready = false
        failure = nil
        do {
            let snapshot = try await store.api.artifactLibrary(session,scope:scope)
            guard !Task.isCancelled else { return }
            library = snapshot
            if !snapshot.folders.contains(path) { path = "" }
            ready = true
        } catch { if !Task.isCancelled { failure = error.localizedDescription } }
    }

    @MainActor private func save(_ next: ArtifactLibrary, uploaded: Bool = false) {
        guard ready, !busy else { return }
        busy = true
        failure = nil
        Task {
            defer { busy = false }
            do {
                guard try await store.api.artifactLibrary(session,scope:scope) == library else {
                    throw APIError.http(409,"目录已变化，请重新加载")
                }
                library = try await store.api.artifactLibrary(session,scope:scope,save:next)
                if uploaded { onUpload() }
            } catch {
                failure = (uploaded ? "文件已存到个人文件 / 任务文件，目录更新失败。" : "") + error.localizedDescription
            }
        }
    }

    @MainActor private func upload(_ url: URL) {
        guard ready, !busy else { return }
        busy = true
        let target = path
        Task {
            do {
                let data = try await Task.detached {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let handle = try FileHandle(forReadingFrom:url)
                    defer { try? handle.close() }
                    let limit = 64 * 1024 * 1024
                    let bytes = try handle.read(upToCount:limit + 1) ?? Data()
                    guard bytes.count <= limit else { throw APIError.http(413,"") }
                    return bytes
                }.value
                let file = try await store.api.saveToPersonal(session,human:owner,directory:.task,
                    name:url.lastPathComponent,data:data,mime:UTType(filenameExtension:url.pathExtension)?.preferredMIMEType ?? "application/octet-stream",
                    verifyReceipt:true)
                var next = library
                next.uploads.insert(file.name,at:0)
                if !target.isEmpty { next.locations[key(file)] = target }
                busy = false
                save(next,uploaded:true)
            } catch { busy = false; failure = error.localizedDescription }
        }
    }
}
