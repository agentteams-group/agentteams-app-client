import SwiftUI
import ATCore

private func isGalleryImage(_ file: TeamFile) -> Bool {
    let ext = (file.name as NSString).pathExtension.lowercased()
    return ArtifactKind(file.name) == .image && ext != "svg" && !PreviewLimit.exceeded(ext,size:file.size)
}

func roomFiles(_ rows: [ConversationRow], teams: [Team]) -> (items:[BrowserFile], photos:[BrowserFile]) {
    var items = [BrowserFile]()
    var groups = [[BrowserFile]]()
    for row in rows {
        let message = row.message
        var photos = [BrowserFile]()
        let album = message.imageAlbum
        if !album.isEmpty {
            photos = album.map { .workspace($0.file) }
            items.append(contentsOf:photos)
        } else if let attachment = message.attachment {
            items.append(.workspace(attachment))
            if message.imageURI != nil { photos.append(.workspace(attachment)) }
        }
        for file in TeamFile.references(in:message,teams:teams) {
            items.append(.team(file))
            if isGalleryImage(file) { photos.append(.team(file)) }
        }
        if !photos.isEmpty { groups.append(photos) }
    }
    // Most recent message first, with its original selection order intact.
    var seen = Set<String>()
    let photos = groups.reversed().joined().filter { file in
        switch file {
        case .workspace(let image):
            guard case .matrix(let uri) = image.source else { return false }
            return seen.insert(uri).inserted
        case .team(let image): return seen.insert(image.id).inserted
        }
    }
    return (items,photos)
}

// A standard single image can also have explicit workspace references.
func chatGalleryImages(_ references: [TeamFile], photo: WorkspaceFile?) -> [BrowserFile] {
    guard !references.isEmpty else { return [] }
    var files = photo.map { [BrowserFile.workspace($0)] } ?? []
    for file in references where isGalleryImage(file) && !files.contains(.team(file)) {
        files.append(.team(file))
    }
    return files.count > 1 ? files : []
}

#if os(iOS)
struct ChatReferenceList: View {
    let store: AppStore
    let files: [TeamFile]
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var expanded = false

    private func video(_ file: TeamFile) -> Bool {
        BrowserFile.team(file).isVideo
    }

    var body: some View {
        let images = files.filter(isGalleryImage).map(BrowserFile.team)
        let documents = files.filter { !isGalleryImage($0) && !video($0) }
        if !images.isEmpty { ChatImageGallery(store:store,files:images) }
        ForEach(files.filter(video)) { file in
            if store.session?.dashboardID != nil {
                ChatVideoAttachment(store:store,file:.team(file)).id(file).padding(.vertical,6)
            } else {
                FileRow(store:store,item:.team(file))
            }
        }
        if !documents.isEmpty {
            VStack(alignment:.leading,spacing:5) {
                ForEach(documents.prefix(expanded ? documents.count : 3)) { file in
                    NavigationLink {
                        FilePreview(store:store,file:.team(file))
                    } label: {
                        FileRow(store:store,item:.team(file)).metadata(largeText:typeSize.isAccessibilitySize,chat:true)
                    }.buttonStyle(.plain).navigationLinkIndicatorVisibility(.hidden)
                }
                if documents.count > 3 {
                    Button(expanded ? "收起文件" : "展开其余 \(documents.count - 3) 个文件") {
                        expanded.toggle()
                    }.font(.meta).foregroundStyle(Color.paired(0x18603E,0xAAEACA)).frame(minHeight:32)
                }
            }
        }
    }
}
#endif

struct ChatImageGallery: View {
    let store: AppStore
    let files: [BrowserFile]
    var captions: [String] = []
    @State private var selected: BrowserFile?
    @State private var previews = [BrowserFile:Image]()
    @State private var unavailable = Set<BrowserFile>()
    @State private var failed = Set<BrowserFile>()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let current = selected.flatMap({ files.contains($0) ? $0 : nil }) ?? files.first {
            VStack(spacing:6) {
                NavigationLink {
                    FilePreview(store:store,file:current) { file, download in
                        if let download {
                            if unavailable.contains(file) || failed.contains(file) {
                                await load(file,original:download)
                            }
                        } else {
                            previews[file] = nil
                            unavailable.insert(file)
                        }
                    }
                } label: {
                    Color.canvas.aspectRatio(16/9,contentMode:.fit)
                        .overlay { thumbnail(current) }
                        #if os(iOS)
                        .frame(maxWidth:512)
                        #endif
                        .clipShape(RoundedRectangle(cornerRadius:12))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).navigationLinkIndicatorVisibility(.hidden)
                    .accessibilityLabel((unavailable.contains(current) ? "图片不可用，重新查看 " : "查看原图 ") + current.displayName)
                    .accessibilityIdentifier("gallery.open")
                    #if os(iOS)
                    .overlay(alignment:.bottomTrailing) {
                        if previews[current] != nil {
                            GalleryShareButton(store:store,file:current) {
                                previews[current] = nil
                                unavailable.insert(current)
                            }.id(current).padding(4)
                        }
                    }
                    #endif
                #if os(iOS)
                .overlay(alignment:.topLeading) {
                    if files.count > 1, let index = files.firstIndex(of:current) {
                        Text("\(index + 1) / \(files.count)").font(.caption.monospacedDigit())
                            .foregroundStyle(.white).padding(.horizontal,9).padding(.vertical,4)
                            .background(.black.opacity(0.58),in:Capsule()).padding(8).allowsHitTesting(false)
                    }
                }
                .simultaneousGesture(DragGesture(minimumDistance:24).onEnded { swipe in
                    guard abs(swipe.translation.width) > abs(swipe.translation.height) * 1.5,
                          let index = files.firstIndex(of:current) else { return }
                    let next = index + (swipe.translation.width < 0 ? 1 : -1)
                    if files.indices.contains(next) { selected = files[next] }
                })
                #endif
                if let i = files.firstIndex(of:current), captions.indices.contains(i), !captions[i].isEmpty {
                    Text(verbatim:captions[i]).font(.subheadline).foregroundStyle(.secondary)
                }
                if files.count > 1 {
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal) {
                            LazyHStack(spacing:4) {
                                ForEach(files.indices,id:\.self) { index in
                                    let file = files[index]
                                    Button {
                                        withAnimation(reduceMotion ? nil : .easeOut(duration:0.18)) {
                                            selected = file
                                            proxy.scrollTo(index,anchor:.center)
                                        }
                                    } label: {
                                        thumbnail(file,fill:true)
                                            .frame(width:46,height:46).clipShape(RoundedRectangle(cornerRadius:8))
                                            .padding(3)
                                            .overlay {
                                                if current == file {
                                                    RoundedRectangle(cornerRadius:11).strokeBorder(Color.ink,lineWidth:1.5)
                                                }
                                            }
                                            .contentShape(Rectangle())
                                    }.buttonStyle(.plain).id(index)
                                        .accessibilityLabel("第 \(index+1) 张，共 \(files.count) 张，" + file.displayName)
                                        .accessibilityIdentifier("gallery.thumbnail.\(index)")
                                        .accessibilityAddTraits(current == file ? .isSelected : [])
                                        .task(id:file) {
                                            if !unavailable.contains(file) { await load(file) }
                                        }
                                        .onDisappear {
                                            if files.count > 20, file != current { previews[file] = nil }
                                        }
                                }
                            }
                        }.scrollIndicators(.hidden).frame(height:52)
                        #if os(iOS)
                        .onChange(of:selected) { _, next in
                            if let next, let index = files.firstIndex(of:next) { proxy.scrollTo(index,anchor:.center) }
                        }
                        #endif
                        .onChange(of:files) { _, items in
                            let visible = Set(items)
                            previews = previews.filter { visible.contains($0.key) }
                            unavailable.formIntersection(visible)
                            failed.formIntersection(visible)
                            if let selected, !visible.contains(selected) {
                                self.selected = nil
                                proxy.scrollTo(0,anchor:.leading)
                            }
                        }
                    }
                } else {
                    Color.clear.frame(height:0).task(id:current) { await load(current) }
                }
            }
        }
    }

    @ViewBuilder private func thumbnail(_ file: BrowserFile, fill: Bool = false) -> some View {
        if let image = previews[file] {
            image.resizable().aspectRatio(contentMode:fill ? .fill : .fit)
        } else if unavailable.contains(file) {
            VStack {
                Image(systemName:"lock").foregroundStyle(Color.muted)
                if !fill { Text("图片不可用，点按重新查看").font(.meta) }
            }
        } else if failed.contains(file) {
            VStack {
                Image(systemName:"photo").foregroundStyle(Color.muted)
                if !fill { Text(file.displayName).font(.meta).lineLimit(2) }
            }
        } else {
            ProgressView().controlSize(.small)
        }
    }

    // The visible thumbnail and the large view use the same decoded image.
    private func load(_ file: BrowserFile, original: FileDownload? = nil) async {
        guard previews[file] == nil, let session = store.session else { return }
        do {
            let data: Data
            if let original {
                data = try await Self.read(original)
            } else {
                switch file {
                case .team(let entry):
                    guard session.dashboardID != nil, entry.isVisible(in:store.teams) else { throw APIError.invalidAddress }
                    let download = try await store.api.localFile(session,file:entry)
                    data = try await Self.read(download)
                case .workspace(let entry):
                    guard case .matrix(let uri) = entry.source else { throw APIError.invalidAddress }
                    data = try await ImageThumbnail.matrixData(store,uri:uri)
                }
            }
            guard let preview = await ImageThumbnail.decode(data,maxPixels:900) else { throw APIError.invalidResponse }
            guard !Task.isCancelled, original != nil || !unavailable.contains(file), session.id == store.session?.id else { return }
            if case .team(let entry) = file {
                guard session.dashboardID == store.session?.dashboardID, entry.isVisible(in:store.teams) else { return }
            }
            unavailable.remove(file)
            failed.remove(file)
            previews[file] = Image(decorative:preview,scale:1)
        } catch {
            if !Task.isCancelled { failed.insert(file) }
        }
    }

    nonisolated private static func read(_ file: FileDownload) async throws -> Data {
        guard !PreviewLimit.exceeded("image",size:file.size) else { throw APIError.invalidResponse }
        return try Data(contentsOf:file.url)
    }
}

#if os(iOS)
private struct GalleryShareButton: View {
    let store: AppStore
    let file: BrowserFile
    let onUnavailable: () -> Void
    @State private var preparing = false
    @State private var sheet: AttachmentShareSheet?
    @State private var failed = false

    var body: some View {
        Button { preparing = true } label: {
            Group {
                if preparing { ProgressView().controlSize(.small) }
                else { Image(systemName:"square.and.arrow.up").font(.system(size:15,weight:.medium)) }
            }
            .frame(width:34,height:34).background(.regularMaterial,in:Circle())
            .frame(width:44,height:44).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(preparing)
            .accessibilityLabel((preparing ? "正在下载 " : "分享原图 ") + file.displayName)
            .accessibilityIdentifier("gallery.share")
            .task(id:preparing) {
                guard preparing else { return }
                defer { preparing = false }
                guard let session = store.session else { return }
                do {
                    guard let original = try await file.original(in:store,session:session) else { return }
                    sheet = AttachmentShareSheet(original:original)
                } catch {
                    guard !Task.isCancelled, session.id == store.session?.id else { return }
                    if case APIError.http(let status,_) = error, [401,403,404].contains(status) {
                        onUnavailable()
                    } else { failed = true }
                }
            }
            .sheet(item:$sheet) { $0.presentationDetents([.medium,.large]) }
            .alert("原图下载失败，请重试",isPresented:$failed) { Button("好",role:.cancel) {} }
    }
}

// Retain the temporary original until the system sheet closes.
struct AttachmentShareSheet: UIViewControllerRepresentable, Identifiable {
    let original: FileDownload
    var id: URL { original.url }

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems:[original.url],applicationActivities:nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
#endif
