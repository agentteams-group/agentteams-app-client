import SwiftUI
import UniformTypeIdentifiers
import ImageIO
import ATCore
#if os(iOS)
import PhotosUI
import QuickLookThumbnailing
#endif

struct Attachment {
    let id = UUID()
    let name, mime: String
    let data: Data
    var mxc: String?

    var ext: String { (name as NSString).pathExtension.lowercased() }

    var textExcerpt: String? {
        guard mime.hasPrefix("text/") || ["md","markdown","txt","csv","tsv","json","log"].contains(ext) else { return nil }
        var prefix = data.prefix(4096)
        // A UTF-8 character can straddle the preview boundary.
        while prefix.count < data.count, !prefix.isEmpty, data[prefix.endIndex] & 0xc0 == 0x80 {
            prefix = prefix.dropLast()
        }
        return String(data:prefix,encoding:.utf8)
    }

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
        func load(_ type: UTType) async throws -> Data {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                provider.loadDataRepresentation(forTypeIdentifier:type.identifier) { bytes, error in
                    if let bytes { continuation.resume(returning:bytes) }
                    else { continuation.resume(throwing:error ?? CocoaError(.fileReadUnknown)) }
                }
            }
        }
        // One item can offer several image encodings alongside a URL or caption.
        let images = types.filter { $0.conforms(to:.image) }
        for (index,type) in images.enumerated() {
            do {
                let data = try await load(type)
                return try photo(data,name:provider.suggestedName ?? "照片")
            } catch {
                if index == images.count - 1 || error is CancellationError { throw error }
            }
        }
        guard let type = types.first(where:{
            !imagesOnly && $0.conforms(to:.data) && !$0.conforms(to:.url)
        }) else {
            throw ImportError(imagesOnly ? "没有可粘贴的图片。" : "请从“选择文件”添加原件。")
        }
        let data = try await load(type)
        var name = ((provider.suggestedName ?? "附件") as NSString).lastPathComponent
        if (name as NSString).pathExtension.isEmpty, let ext = type.preferredFilenameExtension { name += "." + ext }
        return Attachment(name:name,mime:type.preferredMIMEType ?? "application/octet-stream",data:data)
    }

    private struct ImportError: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    var content: [String: JSONValue] {
        let kind: String
        if mime.hasPrefix("image/") { kind = "m.image" }
        else if mime.hasPrefix("video/") { kind = "m.video" }
        else { kind = "m.file" }
        return ["url": .string(mxc ?? ""), "filename": .string(name), "msgtype": .string(kind),
         "info": .object(["mimetype": .string(mime), "size": .number(Double(data.count))])]
    }
}

#if os(iOS)
extension Attachment {
    nonisolated func localPreview() async throws -> FileDownload {
        try Task.checkCancellation()
        return try FileDownload(previewing:data,name:name)
    }
}

struct DraftAttachmentLabel: View {
    let file: Attachment
    @State private var thumbnail: UIImage?
    @Environment(\.displayScale) private var scale

    var body: some View {
        HStack(spacing:8) {
            preview.frame(width:38,height:38).background(Color.canvas)
                .clipShape(RoundedRectangle(cornerRadius:5)).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:2) {
                Text(file.name).lineLimit(1).truncationMode(.middle)
                HStack {
                    Text(file.ext.uppercased())
                    Text(ByteCountFormatter.string(fromByteCount:Int64(file.data.count),countStyle:.file))
                }.font(.meta).foregroundStyle(Color.muted)
            }
            Spacer(minLength:0)
            Image(systemName:"chevron.right").font(.meta).foregroundStyle(Color.muted)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }.frame(minHeight:44).contentShape(Rectangle())
            .task(id:file.id) { await loadThumbnail() }
    }

    @ViewBuilder private var preview: some View {
        if file.mime.hasPrefix("image/") {
            ImageThumbnail(source:.draft(file))
        } else if let thumbnail {
            Image(uiImage:thumbnail).resizable().scaledToFit()
        } else if let excerpt = file.textExcerpt, !excerpt.isEmpty {
            Text(verbatim:excerpt).font(.meta.monospaced()).lineLimit(3)
        } else {
            Image(systemName:"doc.text").foregroundStyle(Color.muted)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
    }

    private func loadThumbnail() async {
        thumbnail = nil
        guard ["pdf","ppt","pptx"].contains(file.ext),
              !PreviewLimit.exceeded(file.ext,size:Int64(file.data.count)),
              let local = try? await file.localPreview() else { return }
        defer { withExtendedLifetime(local) {} }
        let request = QLThumbnailGenerator.Request(fileAt:local.url,size:CGSize(width:38,height:38),
                                                   scale:scale,representationTypes:.thumbnail)
        let image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for:request)
        if !Task.isCancelled { thumbnail = image?.uiImage }
    }
}
#endif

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

    func uploadAttachment(_ file: Attachment, for key: String, room: String, route: SendRoute, queue: Execution?) async throws -> Attachment {
        guard let session, let draft = drafts[key], draft.attachment?.id == file.id, !draft.busy,
              canPost(room,event:queue == nil ? route.eventType : "m.room.message") else {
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
    enum Picker { case workspace, file, photo }
    @Binding var picker: Picker?
    let target: String
    let draftKey: String
    @Binding var references: [TeamFile]
    var enqueue: (() -> Void)?
    @State private var failure: String?
    #if os(iOS)
    @State private var photo: PhotosPickerItem?
    #endif

    func presented(_ kind: Picker) -> Binding<Bool> {
        Binding(get:{ picker == kind },set:{ open in
            if open { picker = kind }
            else if picker == kind { picker = nil }
        })
    }

    var body: some View {
        Menu {
            if let enqueue {
                Button("排队发送", systemImage:"text.append", action:enqueue)
                Divider()
            }
            Button("我的文件") { picker = .workspace }
            Button("选择文件") { picker = .file }
            #if os(iOS)
            Button("选择照片") { picker = .photo }
            PasteButton(supportedContentTypes:[.image]) { items in
                Task { await store.receiveAttachment(items,for:draftKey,imagesOnly:true) }
            }
            .accessibilityLabel("粘贴图片")
            .disabled(store.drafts[draftKey]?.attachment != nil)
            #endif
        } label: {
            Image(systemName: "plus").dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .composerToolTarget()
        }
        .accessibilityLabel("添加附件")
        .sheet(isPresented: presented(.workspace)) {
            NavigationStack {
                FileBrowser(store: store) { picked in
                    guard let session = store.session else { return }
                    picker = nil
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
                }.detailBar("选入 " + target).toolbar { Button("取消") { picker = nil } }
            }
        }
        .fileImporter(isPresented: presented(.file), allowedContentTypes: [.data]) { result in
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
        .photosPicker(isPresented:presented(.photo),selection:$photo,matching:.images,preferredItemEncoding:.current)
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
