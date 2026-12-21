import SwiftUI
import ATCore

@MainActor final class PortraitCache {
    private var pending: [Portrait:Task<PortraitImage?,Never>] = [:]
    private var images: [Portrait:(Date,PortraitImage?)] = [:]
    private var account: UUID?

    func clear() {
        for task in pending.values { task.cancel() }
        pending.removeAll()
        images.removeAll()
        account = nil
    }

    func image(_ key: Portrait,login: LoginSession) async -> PortraitImage? {
        #if SAMPLE_AVATARS
        guard let dir = ProcessInfo.processInfo.environment["AT_SNAPSHOT_ASSETS"],
              let data = try? Data(contentsOf:URL(filePath:dir).appending(path:key.preset + ".png")) else { return nil }
        return Portrait.thumbnail(data)
        #else
        if account != login.account.id { clear(); account = login.account.id }
        if let cached = images[key], Date().timeIntervalSince(cached.0) < 60 { return cached.1 }
        if let task = pending[key] { return await task.value }
        let task = Task { await key.load(login) }
        pending[key] = task
        let result = await task.value
        guard account == login.account.id else { return nil }
        pending[key] = nil
        // Budget decoded frames, so animated avatars cannot fill memory with cached frames.
        images[key] = (Date(),result)
        var cost = images.values.reduce(0) { $0 + ($1.1?.frames.count ?? 0) }
        while images.count > 256 || cost > 512 {
            guard let oldest = images.min(by:{ $0.value.0 < $1.value.0 }) else { break }
            cost -= oldest.value.1?.frames.count ?? 0
            images[oldest.key] = nil
        }
        return result
        #endif
    }
}

extension Workspace {
    var accountPortrait: Portrait {
        Portrait(kind:profile == nil ? nil : "human",name:profile?.name ?? String(user.dropFirst().prefix { $0 != ":" }),useOwnProfile:true)
    }

    func portrait(_ id: String,in room: ChatRoom) -> Portrait {
        var key = Portrait.member(id,in:room,agents:managers + workers,user:user,account:profile?.name ?? "")
        if id == user,Portrait.media(key.mxc) == nil { return accountPortrait }
        if key.kind != "agent",let name = humans.first(where:{ $0.text("matrixUserID") == id })?["name"]?.string,
           !name.isEmpty {
            key = Portrait(kind:"human",name:name,mxc:key.mxc)
        }
        return key
    }

    func pictures(_ room: ChatRoom) -> [Portrait] {
        func agent(_ name:String,id:String? = nil) -> Portrait {
            let matrixID = id ?? workers.first(where:{ $0.text("name") == name })?["matrixUserID"]?.string
            let media = matrixID.flatMap { portrait($0,in:room).mxc }
            return Portrait(kind:"agent",name:name,mxc:media)
        }
        if let url = room.events.values.filter({ $0.type == "m.room.avatar" }).max(by:{ $0.timestamp < $1.timestamp })?.content["url"]?.string,
           Portrait.media(url) != nil { return [Portrait(kind:nil,name:room.id,mxc:url)] }
        if let team = teams.first(where:{ $0.text("leaderDMRoomID") == room.id }), !team.text("leaderName").isEmpty {
            return [agent(team.text("leaderName"))]
        }
        if let manager = managers.first(where:{ $0.text("roomID") == room.id || $0.text("leaderDMRoomID") == room.id }) {
            return [agent(manager.text("name"),id:manager.text("matrixUserID"))]
        }
        if let team = teams.first(where:{ $0.text("teamRoomID") == room.id }) {
            var seen = Set<String>()
            let names = ([team.text("leaderName")] + (team["workerNames"]?.strings ?? []))
                .filter { !$0.isEmpty && seen.insert($0).inserted }
            if !names.isEmpty { return names.prefix(3).map { agent($0) } }
        }
        return room.members.keys.filter { $0 != user }.sorted().prefix(3).map { portrait($0,in:room) }
    }
}

struct Avatar: View {
    let store: Workspace
    let name: String
    let pictures: [Portrait]
    var size: CGFloat = 34
    var playFrames = true

    var body: some View {
        ZStack {
            if pictures.isEmpty {
                Text(String(name.prefix(1)).uppercased()).font(.system(size:13,weight:.medium))
            }
            ForEach(Array(pictures.enumerated()),id:\.element) { index,key in
                let small = pictures.count > 1
                let top = index == 0 && pictures.count == 3
                let edge = small ? size * 0.61 : size
                Face(store:store,key:key,label:small ? key.name : name,playFrames:playFrames)
                    .frame(width:edge,height:edge).background(Color.chosen)
                    .clipShape(RoundedRectangle(cornerRadius:edge * 0.28))
                    .overlay(RoundedRectangle(cornerRadius:edge * 0.28).stroke(Color.surface,lineWidth:small ? 1 : 0))
                    .offset(x:small && !top ? (index == 1 ? 1 : -1) * size * 0.2 : 0,
                            y:small ? (index == 0 ? -1 : 1) * size * 0.2 : 0)
            }
        }.frame(width:size,height:size)
        .background(pictures.isEmpty ? Color.chosen : .clear,in:RoundedRectangle(cornerRadius:9))
        .accessibilityHidden(true)
    }
}

@MainActor enum BundledPortrait {
    private static var images: [String:NSImage] = [:]
    static func image(_ preset: String) -> NSImage? {
        if let cached = images[preset] { return cached }
        guard let url = Bundle.main.url(forResource:preset,withExtension:"png"),
              let image = NSImage(contentsOf:url) else { return nil }
        images[preset] = image
        return image
    }
}

private struct Face: View {
    let store: Workspace
    let key: Portrait
    let label: String
    let playFrames: Bool
    @State private var image: PortraitImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if let image {
                if playFrames && image.frames.count > 1 && !reduceMotion && phase == .active {
                    TimelineView(.animation(minimumInterval:1.0/24)) { context in
                        let index = image.index(at:context.date.timeIntervalSince(image.start))
                        Image(decorative:image.frames[index],scale:2).resizable().scaledToFill()
                    }
                } else { Image(decorative:image.frames[0],scale:2).resizable().scaledToFill() }
            } else if key.kind != nil, !key.name.isEmpty, let preset = BundledPortrait.image(key.preset) {
                Image(nsImage:preset).resizable().scaledToFill()
            } else { Text(String(label.prefix(1)).uppercased()).font(.system(size:12,weight:.medium)) }
        }
        .task(id:[store.session?.id,store.portraitRevision]) {
            image = nil
            guard let login = store.signed else { return }
            while !Task.isCancelled {
                let result = await store.portraits.image(key,login:login)
                guard !Task.isCancelled,login.account.id == store.session?.id else { return }
                image = result
                do { try await Task.sleep(for:.seconds(61)) } catch { return }
            }
        }
    }
}
