import SwiftUI
import ImageIO
import ATCore

struct ImageThumbnail: View {
    enum Source {
        case draft(Attachment)
        case matrix(AppStore,String)
        var id: String {
            switch self {
            case let .matrix(_,uri): return uri
            case let .draft(file): return file.id.uuidString
            }
        }
    }
    let source: Source
    @State private var image: Image?
    @State private var failed = false
    @State private var loadedID: String?

    var body: some View {
        ZStack {
            if let image { image.resizable().scaledToFit() }
            else if failed { Image(systemName:"photo").foregroundStyle(Color.muted) }
            else { ProgressView().controlSize(.small) }
        }.clipShape(RoundedRectangle(cornerRadius:8))
        .task(id:source.id) {
            guard loadedID != source.id || image == nil else { return }
            failed = false; image = nil
            loadedID = source.id
            do {
                let data: Data
                switch source {
                case let .draft(file): data = file.data
                case let .matrix(store,uri):
                    data = try await Self.matrixData(store,uri:uri)
                }
                let preview = await Self.decode(data)
                guard !Task.isCancelled else { return }
                if let preview { image = Image(decorative:preview,scale:1) }
                else { failed = true }
            } catch { if !Task.isCancelled { failed = true } }
        }
    }

    @MainActor static func matrixData(_ store: AppStore, uri: String) async throws -> Data {
        guard let session = store.session else { throw APIError.invalidAddress }
        if let cached = store.thumbnails.object(forKey:uri as NSString) { return cached as Data }
        let data = try await store.api.thumbnail(session,mxc:uri)
        guard session.id == store.session?.id, !Task.isCancelled else { throw CancellationError() }
        store.thumbnails.setObject(data as NSData,forKey:uri as NSString,cost:data.count)
        return data
    }

    nonisolated static func decode(_ data: Data, maxPixels: Int = 400) async -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData,nil) else { return nil }
        let options = [kCGImageSourceThumbnailMaxPixelSize:maxPixels,
                       kCGImageSourceCreateThumbnailFromImageAlways:true,
                       kCGImageSourceCreateThumbnailWithTransform:true,
                       kCGImageSourceShouldCacheImmediately:true] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source,0,options)
    }
}
