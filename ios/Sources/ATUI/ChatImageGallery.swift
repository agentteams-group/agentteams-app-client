import SwiftUI
import ATCore

// Matrix carries a single m.image. Only explicit file references belong to the same message.
func chatGalleryImages(_ references: [TeamFile], photo: WorkspaceFile?) -> [BrowserFile] {
    guard !references.isEmpty else { return [] }
    var files = photo.map { [BrowserFile.workspace($0)] } ?? []
    for file in references where ArtifactKind(file.name) == .image {
        let ext = (file.name as NSString).pathExtension.lowercased()
        guard ext != "svg", !PreviewLimit.exceeded(ext,size:file.size),
              !files.contains(.team(file)) else { continue }
        files.append(.team(file))
    }
    return files.count > 1 ? files : []
}

struct ChatImageGallery: View {
    let store: AppStore
    let files: [BrowserFile]
    @State private var selected: BrowserFile?
    @State private var previews = [BrowserFile:Image]()
    @State private var failed = Set<BrowserFile>()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let current = selected.flatMap({ files.contains($0) ? $0 : nil }) ?? files.first {
            VStack(spacing:6) {
                NavigationLink {
                    FilePreview(store:store,file:current)
                } label: {
                    Color.canvas.aspectRatio(16/9,contentMode:.fit)
                        .overlay { thumbnail(current) }
                        .clipShape(RoundedRectangle(cornerRadius:13))
                        .overlay(alignment:.bottomTrailing) {
                            Image(systemName:"arrow.up.left.and.arrow.down.right")
                                .font(.system(size:13,weight:.medium)).frame(width:32,height:32)
                                .background(.regularMaterial,in:Circle()).padding(8)
                        }
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("查看原图 " + current.displayName)
                    .accessibilityIdentifier("gallery.open")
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
                                    .task(id:file) { await load(file) }
                                    .onDisappear {
                                        if files.count > 20, file != current { previews[file] = nil }
                                    }
                            }
                        }
                    }.scrollIndicators(.hidden).frame(height:52)
                }
            }
        }
    }

    @ViewBuilder private func thumbnail(_ file: BrowserFile, fill: Bool = false) -> some View {
        if let image = previews[file] {
            image.resizable().aspectRatio(contentMode:fill ? .fill : .fit)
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
    private func load(_ file: BrowserFile) async {
        guard previews[file] == nil, let session = store.session else { return }
        do {
            let data: Data
            switch file {
            case .team(let entry):
                guard session.dashboardID != nil,
                      store.teams.contains(where:{ $0.name == entry.team && entry.root == "teams/\($0.title)/shared/" })
                else { throw APIError.invalidAddress }
                let download = try await store.api.localFile(session,file:entry)
                guard !PreviewLimit.exceeded("image",size:download.size) else { throw APIError.invalidResponse }
                data = try await Self.read(download)
            case .workspace(let entry):
                guard case .matrix(let uri) = entry.source else { throw APIError.invalidAddress }
                data = try await ImageThumbnail.matrixData(store,uri:uri)
            }
            guard let preview = await ImageThumbnail.decode(data,maxPixels:900) else { throw APIError.invalidResponse }
            guard !Task.isCancelled, session.id == store.session?.id,
                  session.dashboardID == store.session?.dashboardID else { return }
            previews[file] = Image(decorative:preview,scale:1)
        } catch {
            if !Task.isCancelled { failed.insert(file) }
        }
    }

    nonisolated private static func read(_ file: FileDownload) async throws -> Data {
        try Data(contentsOf:file.url)
    }
}
