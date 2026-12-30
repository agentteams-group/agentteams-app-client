import ATCore
import SwiftUI

enum SecureInputPresentation {
    case card(SecureInputMarker), repeated(SecureInputMarker)
}

struct ManagerChatContext {
    let session: AccountSession
    let room: String
    let manager: String
    let api: APIClient
    let active: @MainActor () -> Bool

    var key: String { "\(session.id)|\(room)|\(manager)" }

    func inputs(in messages: [ChatMessage], events: [String:MatrixEvent]) -> (markers: [String:SecureInputPresentation], hidden: Set<String>) {
        var cards = [String:String]()
        var requests = [String:String]()
        var markers = [String:SecureInputPresentation]()
        var hidden = Set<String>()
        for message in messages {
            if message.sender == session.userID {
                guard let event = events[message.id], event.content["body"] == message.content["body"],
                      let receipt = SecureReceipt(event,user:session.userID,manager:manager,requests:requests),
                      let card = cards[receipt.id], case .card(var marker) = markers[card] else { continue }
                marker.receipt = receipt
                markers[card] = .card(marker)
                hidden.insert(message.id)
                continue
            }
            guard let marker = SecureInputMarker(message,manager:manager,user:session.userID) else { continue }
            requests[message.id] = marker.id
            if cards[marker.id] == nil {
                cards[marker.id] = message.id
                markers[message.id] = .card(marker)
            } else {
                markers[message.id] = .repeated(marker)
            }
        }
        return (markers,hidden)
    }
}

struct ManagerSecureInputCard: View {
    let context: ManagerChatContext
    let marker: SecureInputMarker
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @State private var accountNotice: String?
    @State private var confirmLogout = false
    @State private var ticket: SecureInputTicket?
    @State private var credential = ""
    @State private var operation: Task<Void,Never>?
    @State private var error: String?
    @State private var generation = UUID()
    @State private var retry = UUID()
    @State private var showsDetails = false
    @State private var expired = false

    private func receiptSummary(_ receipt: SecureReceipt) -> some View {
        HStack(spacing:4) {
            Text(receipt.label)
            Text(receipt.date,format:.dateTime.hour().minute())
        }.font(.caption).foregroundStyle(.secondary)
    }

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(alignment:.center,spacing:10) {
                Image(systemName:"lock.shield")
                    .font(.system(size:14,weight:.semibold))
                    .frame(width:30,height:30).background(Color.actionPrimary.opacity(0.18),in:RoundedRectangle(cornerRadius:8))
                    .accessibilityHidden(true)
                VStack(alignment:.leading,spacing:2) {
                    Text(ticket?.title ?? "安全输入").font(.subheadline.weight(.semibold))
                    if let target = ticket?.target ?? marker.receipt?.target {
                        Text(target).font(.footnote).foregroundStyle(.secondary)
                            .accessibilityLabel("目标 \(target)")
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
                if ticket?.showsDestination == false || marker.requestDetails != nil {
                    Button {
                        showsDetails.toggle()
                    } label: {
                        Label("详情",systemImage:showsDetails ? "chevron.up" : "chevron.down")
                            .font(.caption).foregroundStyle(.secondary)
                    }.buttonStyle(.borderless).accessibilityLabel(showsDetails ? "收起连接详情" : "连接详情")
                }
            }
            if showsDetails {
                VStack(alignment:.leading,spacing:4) {
                    if let ticket {
                        if let model = ticket.model, !model.isEmpty, !ticket.target.hasSuffix(" · " + model) {
                            Text("模型 \(model)")
                        }
                        if !ticket.showsDestination { Text(ticket.endpoint) }
                    }
                    if let details = marker.requestDetails { Text(details) }
                }.font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            if let ticket {
                if ticket.showsDestination && ticket.provider != "agent-env" {
                    Text(ticket.endpoint).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal:false,vertical:true).accessibilityLabel("连接地址 \(ticket.endpoint)")
                }
                if ticket.isBrowserLogin && ticket.status == .pending && !expired {
                    Text("请在电脑上用 127.0.0.1 打开本地 Dashboard，在同一张私密卡片中完成 ChatGPT 授权。请勿把回调链接发到聊天。")
                        .font(.subheadline).fixedSize(horizontal:false,vertical:true)
                    Button("取消请求") { mutate(cancel:true) }.managerAction(primary:false).disabled(operation != nil)
                } else if let provider = ticket.deviceProvider, ticket.status == .pending, !expired {
                    DeviceLoginCard(provider:provider, cancel: { mutate(cancel:true) }) { action in
                        guard context.active() else { throw CancellationError() }
                        return try await context.api.deviceLogin(context.session,ticket:ticket,action:action)
                    }.id(context.key + marker.id).disabled(operation != nil)
                } else if ticket.canEnter {
                    Text(ticket.description).font(.subheadline)
                    if ticket.isAntigravity {
                        VStack(alignment:.leading,spacing:8) {
                            Button("前往 Google 授权") { googleAction(.start,ticket) }.managerAction(primary:false)
                            HStack {
                                Button("检查状态") { googleAction(.status,ticket) }.managerAction(primary:false)
                                Button("退出账号",role:.destructive) { confirmLogout = true }.managerAction(primary:false)
                            }
                            if let accountNotice { Text(accountNotice).font(.footnote) }
                        }
                        .disabled(operation != nil || expired)
                        .confirmationDialog("退出 Google 账号？",isPresented:$confirmLogout,titleVisibility:.visible) {
                            Button("确认退出",role:.destructive) { googleAction(.logout,ticket) }
                            Button("取消",role:.cancel) {}
                        } message: {
                            Text("成员 \(ticket.name) 将暂停处理任务。")
                        }
                    }
                    SecureField(ticket.placeholder,text:$credential)
                        .textFieldStyle(.plain).managerField().accessibilityLabel(ticket.label)
                        #if os(iOS)
                        .textContentType(.init(rawValue:"")).keyboardType(ticket.isPassword ? .default : .asciiCapable)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        #endif
                        .disabled(operation != nil)
                    Text("凭证加密提交，不会发到聊天，也不会作为模型输入。")
                        .font(.caption).foregroundStyle(.secondary)
                    if !credential.isEmpty && !ticket.valid(credential) {
                        Text(ticket.isPassword ? "请输入有效的单行内容。" : "请输入 1–4096 个无空格的可打印 ASCII 字符。")
                            .font(.footnote).foregroundStyle(Color.danger)
                    }
                    HStack(spacing:8) {
                        Spacer(minLength:0)
                        Button("取消请求") { mutate(cancel:true) }.managerAction(primary:false).disabled(operation != nil)
                        Button(ticket.submitLabel) { mutate(cancel:false) }.managerAction(primary:true)
                            .disabled(operation != nil || !ticket.valid(credential))
                    }
                } else if error == nil {
                    HStack(spacing:6) {
                        Image(systemName:ticket.status == .saved ? "checkmark.circle" : "clock")
                            .accessibilityHidden(true)
                        Text(ticket.statusLabel)
                        if let receipt = marker.receipt {
                            Spacer(minLength:4)
                            receiptSummary(receipt)
                        }
                    }.font(.footnote.weight(.medium))
                        .foregroundStyle(ticket.status == .saved ? Color.running : .secondary)
                    if ticket.verificationLink != nil {
                        Button("前往 Google 验证") {
                            guard context.active(), let url = ticket.verificationLink else { return }
                            openURL(url)
                        }.managerAction(primary:false)
                    }
                }
            }
            if let receipt = marker.receipt, ticket == nil, expired {
                HStack(spacing:6) {
                    Image(systemName:"checkmark.circle").accessibilityHidden(true)
                    receiptSummary(receipt)
                }.font(.footnote).foregroundStyle(.secondary)
            } else if let error {
                Text(error).font(.footnote).foregroundStyle(.secondary)
                if context.session.controller.acceptsSecureInput && operation == nil && !expired {
                    Button("查询状态") { retry = UUID() }
                }
            } else if ticket == nil || operation != nil {
                ProgressView().controlSize(.small)
            }
        }
        .padding(12).frame(maxWidth:380,alignment:.leading)
        .managerPanel()
        .task(id:phase == .active ? context.key + marker.id + retry.uuidString : nil) {
            guard phase == .active else { return }
            guard context.session.controller.acceptsSecureInput else {
                error = "安全输入需要 HTTPS Controller。"
                return
            }
            repeat {
                if operation == nil { await refresh(clearError:true) }
                if let status = ticket?.status, status != .pending && status != .processing { break }
                if ticket == nil && error != nil { break }
                do { try await Task.sleep(for:.seconds(5)) } catch { return }
            } while !Task.isCancelled && context.active()
        }
        .task(id:ticket?.expiresAt) {
            guard let expiration = ticket?.expiration else { return }
            do { try await Task.sleep(for:.seconds(max(0,expiration.timeIntervalSinceNow))) } catch { return }
            guard let status = ticket?.status, status == .pending || status == .processing else { return }
            credential = ""
            expired = true
            error = "请求已过期，请让 Manager 重新发起。"
        }
        .onDisappear { credential = ""; operation?.cancel() }
        .onChange(of:phase) { if phase != .active { credential = "" } }
        .onChange(of:context.key) {
            operation?.cancel()
            credential = ""
            ticket = nil
            error = nil
            expired = false
            showsDetails = false
            accountNotice = nil
            confirmLogout = false
            generation = UUID()
        }
    }

    private func refresh(clearError: Bool) async {
        let observation = generation
        do {
            let update = try await context.api.secureInput(context.session,id:marker.id)
            guard !Task.isCancelled, context.active(), observation == generation else { return }
            apply(update)
            if clearError && !expired { error = nil }
        } catch {
            guard !Task.isCancelled, context.active(), observation == generation else { return }
            ticket = nil
            credential = ""
            self.error = failure(error)
        }
    }
    private func apply(_ value: SecureInputTicket) {
        ticket = value
        if !value.canEnter { credential = "" }
    }
    private enum AccountAction { case start, status, logout }

    private func googleAction(_ action: AccountAction,_ current: SecureInputTicket) {
        guard operation == nil, context.active(), current.canEnter else { return }
        if action != .status { credential = "" }
        accountNotice = nil
        error = nil
        generation = UUID()
        let observation = generation
        operation = Task {
            defer { operation = nil }
            do {
                let result: String
                switch action {
                case .start:
                    let url = try await context.api.startAntigravity(context.session,ticket:current)
                    guard !Task.isCancelled, observation == generation, context.active(),
                          phase == .active, current.canEnter else { return }
                    openURL(url)
                    return
                case .status:
                    let active = try await context.api.antigravitySignedIn(context.session,ticket:current)
                    result = active ? "已登录" : "未登录或已暂停，请重新授权。"
                case .logout:
                    try await context.api.logoutAntigravity(context.session,ticket:current)
                    result = "已退出，成员已暂停。"
                }
                guard !Task.isCancelled, observation == generation, context.active() else { return }
                accountNotice = result
            } catch {
                guard !Task.isCancelled, observation == generation, context.active() else { return }
                self.error = action == .logout ? "未能确认退出，请重新检查状态。" : failure(error)
            }
        }
    }

    private func mutate(cancel: Bool) {
        guard operation == nil, context.active(), let ticket, !expired,
              ticket.canEnter || (cancel && ticket.usesExternalLogin && ticket.status == .pending) else { return }
        let envelope: SecureInputEnvelope?
        do { envelope = cancel ? nil : try ticket.seal(credential) }
        catch { self.error = "凭证校验失败，请重新输入。"; credential = ""; return }
        credential = ""
        generation = UUID()
        error = nil
        operation = Task {
            defer { operation = nil }
            do {
                let updated: SecureInputTicket
                if let envelope { updated = try await context.api.submitSecureInput(context.session,id:marker.id,envelope:envelope) }
                else { updated = try await context.api.cancelSecureInput(context.session,id:marker.id) }
                guard !Task.isCancelled, context.active() else { return }
                apply(updated)
                if let receipt = updated.receipt {
                    do {
                        _ = try await context.api.send(context.session,room:context.room,body:receipt,
                            transactionID:"secure-input-\(marker.id)-receipt",mention:context.manager,
                            extra:[SecureReceipt.key:.string(marker.id)])
                    } catch {
                        if !Task.isCancelled, context.active() { self.error = "状态已更新，私聊回执未确认。" }
                    }
                }
            } catch {
                guard !Task.isCancelled, context.active() else { return }
                if case APIError.http(let status,_) = error, [400,401,403,410].contains(status) {
                    self.error = failure(error)
                    if status != 400 { self.ticket = nil }
                } else {
                    await refresh(clearError:false)
                    if self.error == nil, self.ticket?.status == .pending {
                        self.error = "已查询状态，结果仍未确认。请核对后再操作。"
                    }
                }
            }
        }
    }
    private func failure(_ value: Error) -> String {
        if case APIError.http(410,_) = value { expired = true }
        return switch value {
        case APIError.http(400,_): "凭证校验失败，请检查输入。"
        case APIError.http(401,_), APIError.http(403,_): "当前账号无权处理此请求。"
        case APIError.http(410,_): "请求已过期，请让 Manager 重新发起。"
        case APIError.invalidAddress: "请通过 HTTPS 或本机地址连接后再使用安全输入。"
        case APIError.invalidResponse, is DecodingError: "无法验证安全输入卡片，请检查客户端版本和请求目标。"
        case APIError.http(404,_): "未找到安全输入请求，请让 Manager 重新发起。"
        default: "暂时无法确认请求状态。"
        }
    }
}


private extension View {
    func managerPanel() -> some View {
        let shape = RoundedRectangle(cornerRadius:12)
        return background(Color.surface,in:shape)
            .overlay { shape.strokeBorder(.primary.opacity(0.10)).allowsHitTesting(false) }
    }

    func managerField() -> some View {
        padding(.horizontal,10).padding(.vertical,8)
            .frame(minHeight:34)
            .background(Color.canvas,in:RoundedRectangle(cornerRadius:8))
    }

    @ViewBuilder func managerAction(primary: Bool) -> some View {
        #if os(iOS)
        buttonStyle(ActionStyle(primary:primary))
        #else
        if primary { buttonStyle(ManagerMacAction()) }
        else { buttonStyle(.bordered) }
        #endif
    }
}


#if os(macOS)
private struct ManagerMacAction: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(.medium))
            .foregroundStyle(enabled ? Color.actionPrimaryInk : Color.muted)
            .padding(.horizontal,12).frame(minHeight:28)
            .background(enabled ? (configuration.isPressed ? Color.actionPrimaryPressed : .actionPrimary) : .canvas,
                        in:RoundedRectangle(cornerRadius:6))
    }
}
#endif
