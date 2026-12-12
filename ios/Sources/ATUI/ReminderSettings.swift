import SwiftUI
import ATCore

@MainActor
struct ReminderSettings: View {
    let store: AppStore
    let destination: RoomDestination
    @State private var form = ReminderForm()

    var body: some View {
        Section("助手提醒") {
            if form.ready {
                Toggle("定时提醒", isOn: $form.enabled)
                HStack {
                    Text("间隔（分钟）")
                    TextField("分钟", text: $form.minutes)
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                        .disabled(!form.enabled)
                    Button("保存") { Task { await update(true) } }.buttonStyle(ActionStyle())
                }
            }
            if let message = form.message { Text(message).font(.meta) }
            Button(form.busy ? "处理中…" : "重新读取") { Task { await update(false) } }
        }.font(.copy).disabled(form.busy).task { await update(false) }
    }

    private func update(_ save: Bool) async {
        await form.update(store:store,destination:destination,save:save)
    }
}

@MainActor @Observable
final class ReminderForm {
    private struct Settings: Decodable {
        struct Context: Decodable { let enabled: Bool; let everySeconds: Int }
        let owner, revision, roomId: String
        let recipient: String?
        let context: Context
    }

    private var loaded: Settings?
    var ready: Bool { loaded != nil }
    var enabled = false { didSet { message = nil } }
    var minutes = "" { didSet { message = nil } }
    private(set) var message: String?
    private(set) var busy = false

    func update(store: AppStore, destination: RoomDestination, save: Bool) async {
        guard !busy, let session = store.session else { return }
        let query: [String:String]
        if let team = destination.team { query = ["team":team] }
        else if let manager = store.managers.first(where: { $0.roomID == destination.id || $0.leaderDMRoomID == destination.id }) {
            query = ["manager":manager.name]
        } else {
            loaded = nil
            message = "会话已变化，请重新打开。"
            return
        }

        var body: [String:JSONValue]?
        if save {
            guard let loaded, loaded.roomId == destination.id else { return }
            let seconds: Double
            if let value = Double(minutes.replacingOccurrences(of:",",with:".")), (0.5...525600).contains(value) {
                seconds = (value * 60).rounded()
            } else if !enabled {
                seconds = Double(loaded.context.everySeconds)
            } else {
                message = "请输入 0.5 至 525600 分钟"
                return
            }
            body = ["revision":.string(loaded.revision),"owner":.string(loaded.owner),
                    "enabled":.bool(enabled),"everySeconds":.number(seconds)]
        }
        busy = true
        defer { busy = false }
        do {
            let settings = try await store.api.request(Settings.self, server:session.controller,
                path:["api","v1","assistant","context"], token:session.accessToken,
                method:save ? "PUT" : "GET", query:query, body:body)
            guard !Task.isCancelled, session.id == store.session?.id else { return }
            guard settings.roomId == destination.id, settings.recipient == nil || settings.recipient == session.userID else {
                loaded = nil
                message = "会话或收件人已变化，请重新打开。"
                return
            }
            loaded = settings
            enabled = settings.context.enabled
            let seconds = settings.context.everySeconds
            minutes = seconds % 60 == 0 ? String(seconds / 60) : String(Double(seconds) / 60)
            message = save ? "已保存" : nil
        } catch APIError.http(409, _) {
            loaded = nil
            message = "配置或助手已更新，请重新读取后修改。"
        } catch APIError.http(403, _) {
            loaded = nil
            message = "仅本会话管理员可以调整提醒。"
        } catch {
            message = connectionMessage(error)
        }
    }
}
