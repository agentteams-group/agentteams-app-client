import SwiftUI
import ATCore

struct ReminderSettings: View {
    let store: AppStore
    let destination: RoomDestination
    @State private var loaded: Settings?
    @State private var enabled = false
    @State private var minutes = ""
    @State private var message: String?
    @State private var busy = false

    struct Settings: Decodable {
        struct Context: Decodable { let enabled: Bool; let everySeconds: Int }
        let owner, revision, roomId: String
        let context: Context
    }

    var body: some View {
        Section("助手提醒") {
            if loaded != nil {
                Toggle("定时提醒", isOn: $enabled)
                HStack {
                    Text("间隔（分钟）")
                    TextField("分钟", text: $minutes).disabled(!enabled)
                    Button("保存") { Task { await update(save: true) } }.buttonStyle(ActionStyle())
                }
            }
            if let message { Text(message).font(.meta) }
            Button("重新读取") { Task { await update(save: false) } }
        }.disabled(busy).task { await update(save: false) }
    }

    private func update(save: Bool) async {
        guard let session = store.session else { return }
        let manager = store.managers.first(where: { $0.roomID == destination.id })?.name
        guard destination.team != nil || manager != nil else { return }
        let query = destination.team.map { ["team":$0] } ?? ["manager":manager ?? "default"]
        let path = ["api","v1","assistant","context"]
        busy = true
        defer { busy = false }
        do {
            if save, let loaded {
                guard let value = Double(minutes), (0.5...525600).contains(value) else { message = "请输入 0.5 至 525600 分钟"; return }
                _ = try await store.api.request(JSONValue.self, server: session.controller, path: path,
                    token: session.accessToken, method: "PUT", query: query,
                    body: ["revision":.string(loaded.revision),"owner":.string(loaded.owner),
                           "enabled":.bool(enabled),"everySeconds":.number((value*60).rounded())])
            }
            let settings = try await store.api.request(Settings.self, server: session.controller, path: path,
                                                       token: session.accessToken, query: query)
            guard settings.roomId == destination.id else { loaded = nil; message = "会话已变化，请重新打开。"; return }
            loaded = settings
            enabled = settings.context.enabled
            minutes = String(Double(settings.context.everySeconds) / 60)
            message = save ? "已保存" : nil
        } catch APIError.http(409, _) { message = "配置已更新，请重新读取后修改。" }
        catch { message = error.localizedDescription }
    }
}
