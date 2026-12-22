import SwiftUI
import UserNotifications
import WatchKit

final class PushDelegate: NSObject, WKApplicationDelegate, UNUserNotificationCenterDelegate, ObservableObject {
    @Published var token: String?
    @Published var event: String?
    @Published var status = ""

    @MainActor func restore(_ session: AccountSession) {
        #if WATCH_PUSH
            if UserDefaults.standard.bool(forKey: "notifications." + session.id.uuidString) {
                WKApplication.shared().registerForRemoteNotifications()
            }
        #endif
    }

    func applicationDidFinishLaunching() {
        UNUserNotificationCenter.current().delegate = self
    }

    func didRegisterForRemoteNotifications(withDeviceToken deviceToken: Data) {
        DispatchQueue.main.async { self.token = deviceToken.map { String(format: "%02x", $0) }.joined() }
    }

    func didFailToRegisterForRemoteNotificationsWithError(_ error: Error) {
        DispatchQueue.main.async { self.status = error.localizedDescription }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let id = response.notification.request.content.userInfo["event_id"] as? String ?? ""
        await MainActor.run { event = id }
    }

    @MainActor func attach(_ token: String, to session: AccountSession, api: APIClient) async {
        do {
            guard !session.matrix.usesUnencryptedHTTP, let bundle = Bundle.main.bundleIdentifier else {
                throw APIError.invalidAddress
            }
            let gateway = session.matrix.url(["_matrix", "push", "v1", "notify"])
            let body: [String: JSONValue] = [
                "kind": .string("http"), "app_id": .string(bundle), "pushkey": .string(token),
                "app_display_name": .string("AgentTeams"), "device_display_name": .string("Apple Watch"),
                "lang": .string("zh"), "append": .bool(false),
                "data": .object(["url": .string(gateway.absoluteString), "recipient": .string(session.userID)]),
            ]
            let _ = try await api.request(
                [String: JSONValue].self, server: session.matrix,
                path: ["_matrix", "client", "v3", "pushers", "set"], token: session.accessToken, method: "POST",
                body: body)
            UserDefaults.standard.set(true, forKey: "notifications." + session.id.uuidString)
            status = "已注册，送达取决于推送网关"
        } catch { status = error.localizedDescription }
    }
}

struct PushSettings: View {
    @EnvironmentObject var push: PushDelegate
    var body: some View {
        #if WATCH_PUSH
            Text("开启后，实例内的推送网关会读取消息来筛选提醒。仅在信任该网关时开启。").font(.watchMeta)
            Tile(icon: "bell", color: .brand, title: "开启通知") {
                Task {
                    do {
                        guard
                            try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                        else {
                            push.status = "请在系统设置允许通知"
                            return
                        }
                        WKApplication.shared().registerForRemoteNotifications()
                    } catch { push.status = error.localizedDescription }
                }
            }
            Text(push.status).font(.watchMeta)
        #else
            Text("当前构建仅支持应用内提醒").font(.watchMeta).foregroundStyle(Color.quiet)
        #endif
    }
}
