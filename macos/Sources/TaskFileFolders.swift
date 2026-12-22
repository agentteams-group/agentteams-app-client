import SwiftUI
import ATCore
import UniformTypeIdentifiers

struct TaskFileFolders<Row:View>:View {
    let store:Workspace
    let task:WorkItemRecord
    let files:[WorkFile]
    let location:FileLocation
    @ViewBuilder let row:(WorkFile)->Row
    @State private var library = ArtifactLibrary()
    @State private var folder = ""
    @State private var ready = false
    @State private var saving = false
    @State private var removing:String?
    @State private var creating = false
    @State private var importing = false
    @State private var name = ""
    @State private var failure:String?
    @State private var token = UUID().uuidString
    private var scope:String { ArtifactLibrary.digest([task.team,task.project,task.key]) }
    private func key(_ file:WorkFile) -> String {
        guard case .task(_,let data) = file.source else { return "upload:" + file.name }
        return "task:" + ArtifactLibrary.digest([task.key,data.text("artifactId"),data.text("version"),file.path])
    }
    private var visible:[WorkFile] {
        let uploads = library.uploads.compactMap { value -> WorkFile? in
            guard let owner = store.profile?.name,WorkspaceFile.safeName(value) else { return nil }
            let file = WorkFile(source:.personal(owner),path:"任务文件/" + value,size:0)
            guard (location.category.isEmpty || file.category == location.category),
                  (location.search.isEmpty || file.displayName.localizedCaseInsensitiveContains(location.search)) else { return nil }
            return file
        }
        return (uploads + files).filter { library.removed?.contains(key($0)) != true && (library.locations[key($0)] ?? "") == folder }
    }
    private var folders:[String] {
        library.folders.filter { $0.split(separator:"/").dropLast().joined(separator:"/") == folder }.sorted()
    }
    var body:some View {
        LazyVStack(alignment:.leading,spacing:0) {
            HStack {
                if !folder.isEmpty {
                    Button { folder = folder.split(separator:"/").dropLast().joined(separator:"/") } label: {
                        Label(folder,systemImage:"chevron.left").lineLimit(1).truncationMode(.middle)
                    }.buttonStyle(.plain)
                }
                Spacer()
                Button { name = ""; creating = true } label: { Label("新建文件夹",systemImage:"folder.badge.plus") }
                Button { importing = true } label: { Label("上传文件",systemImage:"arrow.up.doc") }
            }.disabled(!ready || saving).padding(.vertical,6)
            if let failure { Text(failure).font(.caption).foregroundStyle(Color.danger) }
            ForEach(folders,id:\.self) { path in
                movable("folder:" + path) {
                    Button { folder = path } label: {
                        HStack {
                            Image(systemName:"folder.fill").foregroundStyle(Color.accentColor).frame(width:44)
                            Text(String(path.split(separator:"/").last ?? "")).lineLimit(1)
                            Spacer()
                        }.frame(height:54).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }.dropDestination(for:String.self) { values,_ in
                    guard let id = values.first,id.hasPrefix(token),ready,!saving,
                          let next = library.moving(String(id.dropFirst(token.count)),to:path) else { return false }
                    save(next); return true
                }
            }
            ForEach(visible) { file in movable(key(file)) { row(file) } }
            if visible.isEmpty && folders.isEmpty && ready { ContentUnavailableView("此目录为空",systemImage:"folder") }
        }
        .task(id:location.refresh) {
            #if SNAPSHOT
            ready = true
            #else
            guard let session = store.session else { return }
            ready = false
            do {
                let result = try await store.api.artifactLibrary(session,scope:scope)
                guard !Task.isCancelled else { return }
                library = result
                if !result.folders.contains(folder) { folder = "" }
                ready = true; failure = nil
            } catch { if !Task.isCancelled { failure = "个人目录加载失败，请刷新重试" } }
            #endif
        }
        .alert("新建文件夹",isPresented:$creating) {
            TextField("文件夹名称",text:$name)
            Button("取消",role:.cancel) {}
            Button("创建") {
                if let next = library.adding(name,in:folder) { save(next) }
                else { failure = "请使用有效且不重复的文件夹名称" }
            }
        }
        .alert("从我的产物移除？", isPresented:Binding(get:{ removing != nil },set:{ if !$0 { removing = nil } }), presenting:removing) { id in
            Button("移除",role:.destructive) { save(library.deleting(id)) }
            Button("取消",role:.cancel) {}
        } message: { _ in
            Text("仅移除你的整理记录，含文件夹内的记录。任务原件和文件区副本会保留。")
        }
        .fileImporter(isPresented:$importing,allowedContentTypes:[.data]) { result in
            if case .success(let url) = result { save(library,upload:url) }
        }
    }
    @ViewBuilder private func movable<Content:View>(_ id:String,@ViewBuilder content:()->Content)->some View {
        HStack(spacing:6) {
            content().draggable(token + id)
            Menu {
                ForEach([""] + library.folders.sorted(),id:\.self) { path in
                    if let next = library.moving(id,to:path) {
                        Button(path.isEmpty ? "根目录" : path) { save(next) }
                    }
                }
                if library.folders.isEmpty { Button("新建文件夹") { name = ""; creating = true } }
                Divider()
                Button("从产物移除", role:.destructive) { removing = id }
            } label: { Image(systemName:"ellipsis.circle") }
                .fixedSize().menuStyle(.borderlessButton).menuIndicator(.hidden).help("移动或移除").disabled(!ready || saving)
        }
        Divider()
    }
    private func save(_ next:ArtifactLibrary,upload:URL? = nil) {
        guard ready,!saving,let session = store.session,let owner = store.profile?.name else { return }
        let target = folder
        saving = true; failure = nil
        Task {
            defer { saving = false }
            var updated = next
            var uploaded = false
            do {
                if let upload {
                    let data = try await Task.detached {
                        let access = upload.startAccessingSecurityScopedResource()
                        defer { if access { upload.stopAccessingSecurityScopedResource() } }
                        let handle = try FileHandle(forReadingFrom:upload)
                        defer { try? handle.close() }
                        let limit = 64 * 1024 * 1024
                        let data = try handle.read(upToCount:limit + 1) ?? Data()
                        guard data.count <= limit else { throw APIError.http(413,"") }
                        return data
                    }.value
                    let file = try await store.api.saveToPersonal(session,human:owner,directory:.task,
                        name:upload.lastPathComponent,data:data,mime:UTType(filenameExtension:upload.pathExtension)?.preferredMIMEType ?? "application/octet-stream",verifyReceipt:true)
                    uploaded = true
                    updated.uploads.insert(file.name,at:0)
                    if !target.isEmpty { updated.locations["upload:" + file.name] = target }
                }
                guard try await store.api.artifactLibrary(session,scope:scope) == library,
                      store.session?.id == session.id else { throw APIError.invalidResponse }
                library = try await store.api.artifactLibrary(session,scope:scope,save:updated)
            } catch { failure = uploaded ? "已保存到个人文件 / 任务文件，目录更新失败，请刷新" : "操作失败，请刷新后重试。" + error.localizedDescription }
        }
    }
}
