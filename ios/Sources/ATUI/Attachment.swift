import SwiftUI
import UniformTypeIdentifiers
import ATCore
#if os(iOS)
import PhotosUI
#endif

struct Attachment {
    let id = UUID()
    let name, mime: String
    let data: Data
    var mxc: String?
    var content: [String: JSONValue] {
        ["url": .string(mxc ?? ""), "filename": .string(name),
         "msgtype": .string(mime.hasPrefix("image/") ? "m.image" : "m.file"),
         "info": .object(["mimetype": .string(mime), "size": .number(Double(data.count))])]
    }
}

extension AppStore {
    func readAttachment(for key: String, load: () async throws -> Attachment) async throws {
        guard let session, drafts[key]?.busy != true else { return }
        let id = UUID()
        drafts[key,default:Draft()].reading = id
        defer { if drafts[key]?.reading == id { drafts[key]?.reading = nil } }
        let file = try await load()
        guard !Task.isCancelled, session.id == self.session?.id, drafts[key]?.reading == id else { return }
        drafts[key]?.attachment = file
        drafts[key]?.edited()
    }

    func uploadAttachment(_ file: Attachment, for key: String, route: SendRoute, queue: Execution?) async throws -> Attachment {
        guard let session, let draft = drafts[key], draft.attachment?.id == file.id, !draft.busy else {
            throw CancellationError()
        }
        if file.mxc != nil { return file }
        drafts[key]?.uploadPercent = 0
        defer { if drafts[key]?.attachment?.id == file.id { drafts[key]?.uploadPercent = nil } }
        do {
            let id = file.id
            let uri = try await api.upload(session,name:file.name,data:file.data,mime:file.mime) { [weak self] percent in
                Task { @MainActor in
                    guard let current = self?.drafts[key], current.attachment?.id == id,
                          let previous = current.uploadPercent, previous < percent else { return }
                    self?.drafts[key]?.uploadPercent = percent
                }
            }
            guard self.session?.id == session.id, drafts[key]?.attachment?.id == id else { throw CancellationError() }
            // A caption edit invalidates the send transaction, but keeps the same uploaded bytes.
            var uploaded = file
            uploaded.mxc = uri
            drafts[key]?.attachment = uploaded
            return uploaded
        } catch {
            if session.id == self.session?.id, drafts[key]?.transaction == draft.transaction {
                drafts[key]?.failed = true
                drafts[key]?.failedRoute = route
                drafts[key]?.failedQueue = queue
            }
            throw error
        }
    }
}

struct AttachButton: View {
    let store: AppStore
    @State private var selecting = false
    let target: String
    let draftKey: String
    @Binding var references: [TeamFile]
    @State private var importing = false
    @State private var failure: String?
    #if os(iOS)
    @State private var photo: PhotosPickerItem?
    #endif
    var body: some View {
        Menu {
            Button("我的文件") { selecting = true }
            Button("选择文件") { importing = true }
            #if os(iOS)
            PhotosPicker(selection: $photo, matching: .images, preferredItemEncoding: .current) { Text("选择照片") }
            #endif
        } label: { Image(systemName: "plus").frame(width: 44, height: 44) }
        .accessibilityLabel("添加附件")
        .sheet(isPresented: $selecting) {
            NavigationStack {
                FileBrowser(store: store) { picked in
                    guard let session = store.session else { return }
                    selecting = false
                    if case let .team(file) = picked {
                        guard !references.contains(where:{ $0.id == file.id }) else { return }
                        guard file.name.utf16.count <= 256, references.count < 20 else {
                            failure = "最多引用 20 个文件，文件名不能超过 256 个字符。"
                            return
                        }
                        references.append(file)
                        return
                    }
                    guard case let .workspace(file) = picked else { return }
                    Task {
                        do {
                            try await store.readAttachment(for:draftKey) {
                                let data = try await store.api.data(session, file: file)
                                return Attachment(name:file.name, mime:UTType(filenameExtension:(file.name as NSString).pathExtension)?.preferredMIMEType ?? "application/octet-stream", data:data)
                            }
                        } catch { failure = error.localizedDescription }
                    }
                }.detailBar("选入 " + target).toolbar { Button("取消") { selecting = false } }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            Task {
                do {
                    let url = try result.get()
                    try await store.readAttachment(for:draftKey) {
                        let data = try await Task.detached {
                            let access = url.startAccessingSecurityScopedResource()
                            defer { if access { url.stopAccessingSecurityScopedResource() } }
                            return try Data(contentsOf: url)
                        }.value
                        return Attachment(name: url.lastPathComponent,
                            mime: UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream", data: data)
                    }
                } catch { failure = error.localizedDescription }
            }
        }
        #if os(iOS)
        .task(id: photo) {
            guard let photo else { return }
            defer { self.photo = nil }
            do {
                try await store.readAttachment(for:draftKey) {
                    guard let data = try await photo.loadTransferable(type: Data.self) else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    let type = photo.supportedContentTypes.first(where: { $0.conforms(to: .image) }) ?? .jpeg
                    return Attachment(name: "照片." + (type.preferredFilenameExtension ?? "jpg"),
                                      mime: type.preferredMIMEType ?? "image/jpeg", data: data)
                }
            } catch { failure = error.localizedDescription }
        }
        #endif
        .alert("无法读取文件", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("关闭", role: .cancel) {}
        } message: { Text(failure ?? "") }
    }
}
