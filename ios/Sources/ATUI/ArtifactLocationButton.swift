import SwiftUI
import ATCore

struct ArtifactLocationButton: View {
    let store: AppStore
    let session: AccountSession
    let owner: String
    let file: WorkspaceFile
    let found: ArtifactLocations
    let update: (ArtifactLocations) -> Void
    @State private var showing = false
    @State private var revision = 0
    @State private var loading = false
    @State private var failure: String?

    var body: some View {
        if found.count > 0 || showing {
            Button { showing = true } label: {
                Image(systemName:"checkmark").font(.system(size:12,weight:.bold))
                    .offset(x:8,y:9)
                    .foregroundStyle(Color.tabIndicator).frame(width:44,height:44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("已保存，查看文件位置")
            .sheet(isPresented:$showing) {
                NavigationStack {
                    List {
                        Section(file.name) {
                            ForEach(found.personal) { item in
                                location("个人文件",file:.workspace(item))
                            }
                            ForEach(found.shared) { item in
                                if let team = store.teams.first(where:{ $0.name == item.team }), item.isVisible(in:store.teams) {
                                    location(team.title,file:.team(item))
                                }
                            }
                            if found.count == 0 && found.incomplete.isEmpty { Text("未找到相同文件") }
                            if !found.incomplete.isEmpty {
                                Text("未完整查询：" + found.incomplete.joined(separator:"、")).foregroundStyle(Color.muted)
                            }
                        }
                        if let failure { ErrorBanner(text:failure) }
                        if loading { ProgressView() }
                        else { Button("重新查找") { revision += 1 } }
                    }
                    .detailBar("文件位置")
                    .toolbar { Button("完成") { showing = false } }
                    .task(id:revision) {
                        guard revision > 0 else { return }
                        loading = true
                        defer { loading = false }
                        failure = nil
                        do {
                            let result = try await store.api.artifactLocations(session,file:file,owner:owner,teams:store.teams)
                            guard !Task.isCancelled, store.session?.id == session.id else { return }
                            update(result)
                        } catch { if !Task.isCancelled { failure = error.localizedDescription } }
                    }
                }
            }
        }
    }

    private func location(_ space: String, file: BrowserFile) -> some View {
        NavigationLink { FilePreview(store:store,file:file) } label: {
            VStack(alignment:.leading,spacing:4) {
                Text(space).font(.copy.weight(.medium))
                Text(file.path.joined(separator:" / ")).font(.meta).foregroundStyle(Color.muted)
            }
        }
    }
}
