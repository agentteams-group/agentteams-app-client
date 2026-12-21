import SwiftUI
import ATCore

struct Avatar: View {
    let store: AppStore
    var roomID: String?
    var userID: String?
    var side: CGFloat = 34
    var assignedAgent: String?

    private var room: ChatRoom? { roomID.flatMap { store.matrix.rooms[$0] } }
    private var account: String? {
        userID ?? store.assistantRooms.first { $0.id == roomID }?.target
    }

    var body: some View {
        Group {
            if let account {
                Portrait(store: store, user: account, mxc: room?.memberAvatars[account], assignedAgent: assignedAgent)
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

extension AppStore {
    func avatarAccount(for userID: String) -> (name: String, agent: Bool)? {
        if userID == session?.userID, let profile { return (profile.name, false) }
        if let agent = allAssistants.first(where: { $0.matrixUserID == userID }) { return (agent.name, true) }
        for team in teams {
            if team.admin?.matrixUserId == userID, let name = team.admin?.name, !name.isEmpty {
                return (name, false)
            }
            for member in team.humanMembers ?? [] {
                guard let fields = member.object, fields["matrixUserId"]?.string == userID,
                      let name = fields["name"]?.string, !name.isEmpty else { continue }
                return (name, false)
            }
        }
        return nil
    }
}

struct Portrait: View {
    let store: AppStore
    let user: String
    let mxc: String?
    var assignedAgent: String? = nil

    // Same Unicode scalar FNV-1a mapping as Dashboard src/lib/avatars.ts.
    private func preset(name: String, agent: Bool) -> String {
        if agent && name == "default" { return "agentteams" }
        let hash = name.unicodeScalars.reduce(UInt32(2166136261)) { ($0 ^ $1.value) &* 16777619 }
        return !agent ? "open-peeps-\(hash % 6 + 1)" : "animal-\(hash % 16 + 1)"
    }

    @MainActor private static let defaults = NSCache<NSString, ImageBox>()
    private final class ImageBox {
        let image: Image
        init(_ image: Image) { self.image = image }
    }

    @MainActor static func portrait(_ preset: String) -> Image {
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
        let account = assignedAgent.map { (name:$0,agent:true) } ?? store.avatarAccount(for: user)
        let name = account?.name ?? String(user.dropFirst().prefix { $0 != ":" })
        let agent = account?.agent ?? false
        Self.portrait(preset(name: name, agent: agent)).resizable().scaledToFill()
            .overlay { MatrixPortrait(store: store, mxc: user == store.session?.userID ? store.profileAvatar ?? mxc : mxc, name: account?.name, agent: agent) }
    }
}

private struct MatrixPortrait: View {
    let store: AppStore
    let mxc: String?
    var name: String?
    var agent = false
    @State private var image: Image?

    private var source: String? {
        if let mxc, mxc.hasPrefix("mxc://") { return mxc }
        guard let id = store.session?.dashboardID, let name else { return nil }
        return id.uuidString + (agent ? "/agent/" : "/human/") + name
    }

    var body: some View {
        Color.clear.overlay { image?.resizable().scaledToFill() }
            .task(id: source.map { $0 + (name == store.profile?.name && !agent ? store.avatarRevision.uuidString : "") }) {
                image = nil
                guard let key = source, let session = store.session else { return }
                let data: Data
                if let cached = store.avatarImages.object(forKey: key as NSString) { data = cached as Data }
                else {
                    do {
                        if let mxc, mxc.hasPrefix("mxc://") {
                            data = try await store.api.download(session, mxc: mxc)
                        } else if let name {
                            data = try await store.api.dashboardAvatar(session, name: name, agent: agent)
                        } else { return }
                    } catch { return }
                    guard session.id == store.session?.id, !Task.isCancelled, source == key else { return }
                    store.avatarImages.setObject(data as NSData, forKey: key as NSString, cost: data.count)
                }
                #if os(iOS)
                if let value = UIImage(data: data) { image = Image(uiImage: value) }
                #else
                if let value = NSImage(data: data) { image = Image(nsImage: value) }
                #endif
            }
    }
}
