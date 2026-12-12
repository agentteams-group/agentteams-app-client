import SwiftUI
import UniformTypeIdentifiers
import ATCore
#if os(iOS)
import PhotosUI
#endif

struct Attachment {
    let name, mime: String
    let data: Data
    var mxc: String?
    var content: [String: JSONValue] {
        ["url": .string(mxc ?? ""), "filename": .string(name),
         "msgtype": .string(mime.hasPrefix("image/") ? "m.image" : "m.file"),
         "info": .object(["mimetype": .string(mime), "size": .number(Double(data.count))])]
    }
}

struct AttachButton: View {
    @Binding var attachment: Attachment?
    @State private var importing = false
    @State private var failure: String?
    #if os(iOS)
    @State private var photo: PhotosPickerItem?
    #endif
    var body: some View {
        Menu {
            Button("选择文件") { importing = true }
            #if os(iOS)
            PhotosPicker(selection: $photo, matching: .images, preferredItemEncoding: .current) { Text("选择照片") }
            #endif
        } label: { Image(systemName: "plus").frame(width: 44, height: 44) }
        .accessibilityLabel("添加附件")
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            Task {
                do {
                    let url = try result.get()
                    let data = try await Task.detached {
                        let access = url.startAccessingSecurityScopedResource()
                        defer { if access { url.stopAccessingSecurityScopedResource() } }
                        return try Data(contentsOf: url, options: .mappedIfSafe)
                    }.value
                    attachment = Attachment(name: url.lastPathComponent,
                        mime: UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream", data: data)
                } catch { failure = error.localizedDescription }
            }
        }
        #if os(iOS)
        .task(id: photo) {
            guard let photo else { return }
            defer { self.photo = nil }
            do {
                guard let data = try await photo.loadTransferable(type: Data.self), !Task.isCancelled else { return }
                let type = photo.supportedContentTypes.first(where: { $0.conforms(to: .image) }) ?? .jpeg
                attachment = Attachment(name: "照片." + (type.preferredFilenameExtension ?? "jpg"),
                                        mime: type.preferredMIMEType ?? "image/jpeg", data: data)
            } catch { failure = error.localizedDescription }
        }
        #endif
        .alert("无法读取文件", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("关闭", role: .cancel) {}
        } message: { Text(failure ?? "") }
    }
}
