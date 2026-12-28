import ATCore
import SwiftUI
#if os(iOS)
import UIKit
#endif

struct DeviceLoginCard: View {
    let provider: DeviceLoginProvider
    let cancel: @MainActor () -> Void
    let request: @MainActor (DeviceLoginAction) async throws -> DeviceLoginState
    @Environment(\.scenePhase) private var phase
    @State private var authorization: URL?
    @State private var code = ""
    @State private var deadline: Date?
    @State private var message = ""
    @State private var signedIn = false
    @State private var operation: Task<Void,Never>?
    @State private var confirmLogout = false

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Label(provider == .qoder ? "Qoder 授权" : "设备码授权",systemImage:"lock.shield").font(.headline)
            if let authorization {
                Link("前往 Qoder 授权", destination:authorization).buttonStyle(.borderedProminent)
                Text("在 Qoder 官方页面确认授权，返回后会自动检查状态。")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if !code.isEmpty {
                Text("只在 OpenAI 官方页面输入此码，请勿转发。")
                    .font(.footnote).foregroundStyle(.secondary)
                HStack {
                    Text(phase == .active ? code : "••••-••••")
                        .font(.title3.monospaced().bold()).privacySensitive()
                        .textSelection(.enabled).minimumScaleFactor(0.7).lineLimit(1)
                    #if os(iOS)
                    Button("复制设备码") {
                        guard let deadline, deadline > Date() else { clear(); return }
                        UIPasteboard.general.setItems([["public.utf8-plain-text":code]],
                            options:[.localOnly:true,.expirationDate:deadline])
                        message = "已复制，请在 OpenAI 授权页粘贴。"
                    }.buttonStyle(.bordered)
                    #endif
                }
                Link(destination:DeviceLoginState.page) {
                    Label("前往 OpenAI 授权",systemImage:"arrow.up.right.square")
                        .frame(maxWidth:.infinity,minHeight:32)
                }.buttonStyle(.borderedProminent)
                Text("登录 ChatGPT 并输入设备码，返回后会自动检查状态。")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if !signedIn {
                Button(provider == .qoder ? "获取授权链接" : "获取设备码") { run(.start) }.buttonStyle(.borderedProminent)
            }
            HStack {
                Button("检查状态") { run(.status) }
                if signedIn {
                    Button("退出登录",role:.destructive) { confirmLogout = true }
                } else {
                    Button("取消授权请求",action:cancel)
                }
                if operation != nil { ProgressView().controlSize(.small) }
            }.buttonStyle(.bordered)
            if !message.isEmpty { Text(message).font(.footnote).foregroundStyle(.secondary) }
        }
        .disabled(operation != nil)
        .confirmationDialog("退出会中断该成员正在使用 \(provider.rawValue) 的任务。",isPresented:$confirmLogout) {
            Button("退出登录",role:.destructive) { run(.logout) }
        }
        .onChange(of:phase) {
            if phase == .active && (!code.isEmpty || authorization != nil) {
                if let deadline, deadline <= Date() { clear() }
                run(.status)
            }
        }
        .task(id:deadline) {
            guard let deadline else { return }
            do { try await Task.sleep(for:.seconds(max(0,deadline.timeIntervalSinceNow))) }
            catch { return }
            clear()
            message = "授权已过期，请检查状态或重新获取。"
        }
        .onDisappear { operation?.cancel(); operation = nil; clear() }
    }

    private func clear() { authorization = nil; code = ""; deadline = nil }

    private func run(_ action: DeviceLoginAction) {
        guard operation == nil else { return }
        message = ""
        operation = Task { @MainActor in
            defer { if !Task.isCancelled { operation = nil } }
            do {
                let result = try await request(action)
                guard !Task.isCancelled else { return }
                switch result {
                case .authorization(let url):
                    signedIn = false
                    authorization = url
                    deadline = Date().addingTimeInterval(600)
                case .challenge(let value):
                    signedIn = false
                    code = value
                    deadline = Date().addingTimeInterval(600)
                case .connected:
                    clear(); signedIn = true; message = "\(provider.rawValue) 已登录"
                case .signedOut:
                    clear(); signedIn = false; message = "未登录或已退出"
                case .waiting:
                    message = provider == .qoder ? "等待 Qoder 授权。" : "等待 OpenAI 授权。"
                }
            } catch {
                guard !Task.isCancelled else { return }
                message = "暂时无法确认授权，请检查成员状态或稍后重试。"
            }
        }
    }
}
