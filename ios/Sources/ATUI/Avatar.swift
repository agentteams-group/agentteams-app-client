import SwiftUI
import ATCore

struct Avatar: View {
    let store: AppStore
    var roomID: String?
    var userID: String?
    var side: CGFloat = 34

    private var room: ChatRoom? { roomID.flatMap { store.matrix.rooms[$0] } }
    private var account: String? {
        userID ?? store.assistantRooms.first { $0.id == roomID }?.target
    }

    var body: some View {
        Group {
            if let account {
                Portrait(store: store, user: account, mxc: room?.memberAvatars[account])
            } else {
                let users = Array((room?.members.keys.sorted() ?? []).prefix(4))
                ZStack {
                    Color.selected
                    if users.isEmpty { Image(systemName: "person.2") }
                    else {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 1), GridItem(.flexible(), spacing: 1)], spacing: 1) {
                            ForEach(users, id: \.self) { id in
                                Portrait(store: store, user: id, mxc: room?.memberAvatars[id])
                                    .frame(width: side / 2 - 1, height: side / 2 - 1).clipped()
                            }
                        }
                    }
                    MatrixPortrait(store: store, mxc: room?.avatarURL)
                }
            }
        }.frame(width: side, height: side)
            .background(Color.selected).clipShape(RoundedRectangle(cornerRadius: side * 0.28))
            .accessibilityHidden(true)
    }
}

private struct Portrait: View {
    let store: AppStore
    let user: String
    let mxc: String?

    // Same Unicode scalar FNV-1a mapping as Dashboard src/lib/avatars.ts.
    private var preset: String {
        let agent = store.allAssistants.first { $0.matrixUserID == user }
        if agent?.name == "default" { return "agentteams" }
        let own = user == store.session?.userID ? store.profile?.name : nil
        let name = agent?.name ?? own ?? String(user.dropFirst().prefix { $0 != ":" })
        let hash = name.unicodeScalars.reduce(UInt32(2166136261)) { ($0 ^ $1.value) &* 16777619 }
        return agent == nil ? "open-peeps-\(hash % 6 + 1)" : "animal-\(hash % 16 + 1)"
    }

    @MainActor private static let defaults = NSCache<NSString, ImageBox>()
    private final class ImageBox {
        let image: Image
        init(_ image: Image) { self.image = image }
    }

    @MainActor private var portrait: Image {
        if let cached = Self.defaults.object(forKey: preset as NSString) { return cached.image }
        if let file = Bundle.module.url(forResource: preset, withExtension: "png") {
            #if os(iOS)
            let icon = UIImage(contentsOfFile: file.path).map { Image(uiImage: $0) }
            #else
            let icon = NSImage(contentsOf: file).map { Image(nsImage: $0) }
            #endif
            if let icon {
                Self.defaults.setObject(ImageBox(icon), forKey: preset as NSString)
                return icon
            }
        }
        return Image(systemName: "person.crop.circle")
    }

    var body: some View {
        portrait.resizable().scaledToFill()
            .overlay { MatrixPortrait(store: store, mxc: mxc) }
    }
}

private struct MatrixPortrait: View {
    let store: AppStore
    let mxc: String?
    @State private var image: Image?

    var body: some View {
        Color.clear.overlay { image?.resizable().scaledToFill() }
            .task(id: mxc) {
                image = nil
                guard let mxc, let session = store.session, mxc.hasPrefix("mxc://") else { return }
                let data: Data
                if let cached = store.avatarImages.object(forKey: mxc as NSString) { data = cached as Data }
                else {
                    guard let result = try? await store.api.download(session, mxc: mxc),
                          session.id == store.session?.id, !Task.isCancelled else { return }
                    data = result
                    store.avatarImages.setObject(data as NSData, forKey: mxc as NSString, cost: data.count)
                }
                #if os(iOS)
                if let value = UIImage(data: data) { image = Image(uiImage: value) }
                #else
                if let value = NSImage(data: data) { image = Image(nsImage: value) }
                #endif
            }
    }
}
