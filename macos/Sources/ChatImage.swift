import SwiftUI
import ImageIO
import AVKit
import ATCore

extension WorkFile {
    func scaledImage(_ login:LoginSession,transport:URLSession) async throws -> CGImage? {
        guard case .media(let raw) = source,let parts = Portrait.media(raw) else { return nil }
        let account = login.account
        let url = account.matrix.url(["_matrix","client","v1","media","thumbnail"] + parts,
                                     query:["width":"600","height":"440","method":"scale"])
        let data:Data
        let limit = 4 * 1024 * 1024
        do {
            data = try await Dashboard.fetch(url,token:account.accessToken,transport:transport).0
        } catch APIError.http(404,_) where size > 0 && size <= limit {
            try Task.checkCancellation()
            data = try await read(login,limit:limit)
        }
        try Task.checkCancellation()
        guard data.count <= limit,let source = CGImageSourceCreateWithData(data as CFData,nil) else { return nil }
        let options:[CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,
                                     kCGImageSourceCreateThumbnailWithTransform:true,
                                     kCGImageSourceThumbnailMaxPixelSize:600,
                                     kCGImageSourceShouldCacheImmediately:true]
        return CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary)
    }
}

extension Workspace {
    func thumbnail(_ file:WorkFile) async -> CGImage? {
        guard file.imageMessage,let login = signed else { return nil }
        let key = (login.account.id.uuidString + file.id) as NSString
        if let cached = messageImages.object(forKey:key) { return cached }
        guard let image = try? await file.scaledImage(login,transport:mediaTransport),
              !Task.isCancelled,login.account.id == session?.id else { return nil }
        messageImages.setObject(image,forKey:key,cost:image.bytesPerRow * image.height)
        return image
    }
}

struct ChatImage:View {
    let store:Workspace
    let file:WorkFile
    let mine:Bool
    @State private var image:CGImage?
    @State private var loading = true

    var body:some View {
        Button { store.preview = file } label: {
            VStack(alignment:mine ? .trailing : .leading,spacing:4) {
                if let image {
                    let scale = min((mine ? 88.0 : 300.0) / CGFloat(image.width),
                                    (mine ? 88.0 : 220.0) / CGFloat(image.height),1)
                    Image(decorative:image,scale:1).resizable().scaledToFit()
                        .frame(maxWidth:CGFloat(image.width)*scale,maxHeight:CGFloat(image.height)*scale)
                        .clipShape(RoundedRectangle(cornerRadius:9))
                } else if loading {
                    ProgressView().controlSize(.small).frame(width:88,height:66)
                } else {
                    Label("查看原图",systemImage:"photo").padding(8)
                        .background(Color.canvas,in:RoundedRectangle(cornerRadius:8))
                }
                if !mine || image == nil {
                    Text(file.name).lineLimit(1).truncationMode(.middle).font(.caption).foregroundStyle(.secondary)
                }
            }
        }.buttonStyle(.plain).help(file.name + " · 查看原图")
        .accessibilityLabel("查看原图 " + file.name)
        .task(id:store.session?.id) {
            image = nil
            loading = true
            let result = await store.thumbnail(file)
            guard !Task.isCancelled else { return }
            image = result
            loading = false
        }
    }
}

struct ChatVideo:View {
    let store:Workspace
    let file:WorkFile
    @State private var player:AVPlayer?
    @State private var source:URL?
    @State private var requested = false
    @State private var failed = false

    var body:some View {
        VStack(alignment:.leading,spacing:5) {
            if let player {
                VideoPlayer(player:player).frame(width:320,height:180)
                    .accessibilityLabel("播放 " + file.name)
            } else if requested {
                ProgressView("正在加载视频").controlSize(.small)
            } else {
                Button { requested = true } label: {
                    Label(failed ? "重试播放" : "播放视频",systemImage:"play.circle")
                }
            }
            if failed { Text("视频加载失败").font(.caption).foregroundStyle(Color.danger) }
            Text(file.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .task(id:requested) { if requested { await load() } }
        .onDisappear {
            requested = false
            player?.pause()
            player = nil
            if let source { try? FileManager.default.removeItem(at:source) }
            source = nil
        }
    }

    private func load() async {
        guard let login = store.signed else { requested = false; return }
        failed = false
        do {
            let data = try await file.read(login,limit:WorkFile.previewLimit)
            try Task.checkCancellation()
            guard store.session?.id == login.account.id else { requested = false; return }
            let suffix = file.type.wholeMatch(of:#/[a-z0-9]{1,8}/#) == nil ? "mp4" : file.type
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("agentteams-video-" + UUID().uuidString)
                .appendingPathExtension(suffix)
            try data.write(to:url,options:.atomic)
            source = url
            let video = AVPlayer(url:url)
            player = video
            video.play()
        } catch is CancellationError {
            return
        } catch {
            failed = true
        }
        requested = false
    }
}
