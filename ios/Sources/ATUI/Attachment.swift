import SwiftUI
import UniformTypeIdentifiers
import ImageIO
import ATCore
#if os(iOS)
import PhotosUI
#endif

struct Attachment {
    let id = UUID()
    let name, mime: String
    let data: Data
    var mxc: String?

    static func photo(_ data: Data, name: String = "照片") throws -> Attachment {
        guard let source = CGImageSourceCreateWithData(data as CFData,nil),
              CGImageSourceGetCount(source) > 0, let identifier = CGImageSourceGetType(source),
              let type = UTType(identifier as String), type.conforms(to:.image),
              let mime = type.preferredMIMEType, let ext = type.preferredFilenameExtension else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let base = ((name as NSString).lastPathComponent as NSString).deletingPathExtension
        return Attachment(name:(base.isEmpty ? "照片" : base) + "." + ext,mime:mime,data:data)
    }

    @MainActor static func imported(_ providers: [NSItemProvider], imagesOnly: Bool) async throws -> Attachment {
        guard providers.count == 1, let provider = providers.first else {
            throw ImportError(providers.isEmpty ? "没有可粘贴的图片。" : "请一次添加一个附件。")
        }
        let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
        guard let type = types.first(where:{ $0.conforms(to:.image) }) ?? types.first(where:{
            !imagesOnly && $0.conforms(to:.data) && !$0.conforms(to:.url)
        }) else {
            throw ImportError(imagesOnly ? "没有可粘贴的图片。" : "请从“选择文件”添加原件。")
        }
        let data: Data = try await withCheckedThrowingContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier:type.identifier) { bytes, error in
                if let bytes { continuation.resume(returning:bytes) }
                else { continuation.resume(throwing:error ?? CocoaError(.fileReadUnknown)) }
            }
        }
        if type.conforms(to:.image) { return try photo(data,name:provider.suggestedName ?? "照片") }
        var name = ((provider.suggestedName ?? "附件") as NSString).lastPathComponent
        if (name as NSString).pathExtension.isEmpty, let ext = type.preferredFilenameExtension { name += "." + ext }
        return Attachment(name:name,mime:type.preferredMIMEType ?? "application/octet-stream",data:data)
    }

    private struct ImportError: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    var content: [String: JSONValue] {
        ["url": .string(mxc ?? ""), "filename": .string(name),
         "msgtype": .string(mime.hasPrefix("image/") ? "m.image" : "m.file"),
         "info": .object(["mimetype": .string(mime), "size": .number(Double(data.count))])]
    }
}

extension AppStore {
    func receiveAttachment(_ providers: [NSItemProvider], for key: String, imagesOnly: Bool) async {
        guard let session, drafts[key]?.edit == nil, drafts[key]?.busy != true else { return }
        guard drafts[key]?.attachment == nil else { error = "请先移除已选附件。"; return }
        do {
            try await readAttachment(for:key) {
                try await Attachment.imported(providers,imagesOnly:imagesOnly)
            }
        } catch {
            if self.session?.id == session.id && !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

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
    @State private var pickingPhoto = false
    @State private var photo: PhotosPickerItem?
    #endif
    var body: some View {
        Menu {
            Button("我的文件") { selecting = true }
            Button("选择文件") { importing = true }
            #if os(iOS)
            Button("选择照片") { pickingPhoto = true }
            Button("粘贴图片") {
                let items = UIPasteboard.general.itemProviders.filter { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }
                Task { await store.receiveAttachment(items,for:draftKey,imagesOnly:true) }
            }.disabled(store.drafts[draftKey]?.attachment != nil)
            #endif
        } label: { Image(systemName: "plus").dynamicTypeSize(...DynamicTypeSize.xxxLarge).frame(width: 44, height: 44) }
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
        .photosPicker(isPresented:$pickingPhoto,selection:$photo,matching:.images,preferredItemEncoding:.current)
        .task(id: photo) {
            guard let photo else { return }
            defer { self.photo = nil }
            do {
                try await store.readAttachment(for:draftKey) {
                    guard let data = try await photo.loadTransferable(type: Data.self) else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    return try Attachment.photo(data)
                }
            } catch { failure = error.localizedDescription }
        }
        #endif
        .alert("无法读取文件", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("关闭", role: .cancel) {}
        } message: { Text(failure ?? "") }
    }
}
