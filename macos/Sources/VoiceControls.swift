import SwiftUI
import ATCore

struct VoiceControls:View {
    let store:Workspace
    let voice:VoiceInput
    let service:DashboardSpeech
    let prepare:() -> Void
    let room: String?
    @AppStorage private var cloud:Bool
    @AppStorage private var language:SpeechLanguage
    @State private var showing = false
    @State private var access:DashboardSpeech.Access?

    init(store:Workspace,voice:VoiceInput,signed:LoginSession,room:String?,prepare:@escaping () -> Void) {
        self.room = room
        self.prepare = prepare
        self.store = store
        self.voice = voice
        service = DashboardSpeech(signed:signed,level:store.profile?.permissionLevel)
        let key = "speech.\(signed.account.controller.base.absoluteString).\(signed.account.userID)"
        _cloud = AppStorage(wrappedValue:false,key + ".dashscope")
        _language = AppStorage(wrappedValue:.zh,key + ".language")
    }

    var body:some View {
        HStack(spacing:2) {
            Button {
                access = nil
                showing = true
            } label: {
                Image(systemName:"chevron.down").font(.system(size:10,weight:.medium))
                    .frame(width:20,height:24).contentShape(Rectangle())
            }
            .accessibilityLabel("语音识别设置")
            .accessibilityValue(cloud ? "百炼" : "本地")
            .help("切换识别方式和语言")
            .popover(isPresented:$showing,arrowEdge:.top) {
                VStack(spacing:0) {
                    VoicePreferences(cloud:$cloud,language:$language,access:access)
                    if access == .signIn {
                        if service.signed.account.matrix == service.signed.account.controller {
                            DashboardSignIn(store:store,account:service.signed.account)
                        } else {
                            Text("请使用同一工作区的统一登录地址。").font(.caption).padding(.bottom,12)
                        }
                    }
                }
                .task(id:"\(service.signed.account.id)-\(service.level ?? 0)") {
                    let result = await service.access()
                    guard !Task.isCancelled else { return }
                    access = result
                    if result == .denied || result == .unconfigured {
                        if language == .auto { language = .zh }
                        cloud = false
                    }
                }
            }
            if let room {
                Image(systemName:"mic").frame(width:22,height:24).contentShape(Rectangle())
                    .gesture(LongPressGesture(minimumDuration:0.55).exclusively(before:TapGesture()).onEnded { result in
                        switch result {
                        case .first: store.listeningRoom = room
                        case .second: record()
                        }
                    })
                    .accessibilityLabel("语音输入").accessibilityAddTraits(.isButton)
                    .accessibilityAction { record() }
                    .accessibilityAction(named:"持续语音") { store.listeningRoom = room }
                    .help("点击录音，长按开启持续语音，明确指令自动发送")
            } else {
                Button(action:record) { Image(systemName:"mic").frame(width:22,height:24).contentShape(Rectangle()) }
                    .accessibilityLabel("语音输入")
                    .help(cloud ? "开始录音，结束后上传至百炼并按量计费" : "开始本地录音，音频不上传")
            }
        }.buttonStyle(.plain)
    }

    private func record() {
        prepare()
        Task { await voice.start(cloud:cloud ? service : nil,language:language) }
    }
}

struct DashboardSignIn:View {
    let store:Workspace
    let account:AccountSession
    @State private var password = ""
    @State private var busy = false
    @State private var problem = ""

    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            Divider()
            Text(account.userID).lineLimit(1).truncationMode(.middle).help(account.controller.base.absoluteString)
            HStack {
                SecureField("当前账号密码",text:$password).textFieldStyle(.roundedBorder)
                Button(busy ? "登录中…" : "登录") {
                    let input = password
                    password = ""
                    busy = true
                    problem = ""
                    Task {
                        defer { busy = false }
                        do { try await store.reconnectDashboard(for:account.id,password:input) }
                        catch APIError.http(401,_) { problem = "登录失败，请检查密码。" }
                        catch { problem = "未能恢复 Dashboard 登录，请检查工作区连接。" }
                    }
                }.buttonStyle(Primary()).disabled(password.isEmpty)
            }.disabled(busy)
            if !problem.isEmpty { Text(problem).foregroundStyle(Color.danger) }
        }.font(.system(size:12)).controlSize(.small).padding([.horizontal,.bottom],14).frame(width:272)
    }
}

struct VoicePreferences:View {
    @Binding var cloud:Bool
    @Binding var language:SpeechLanguage
    let access:DashboardSpeech.Access?

    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            Text("语音输入").font(.system(size:13,weight:.medium))
            HStack(spacing:2) {
                option("本地 · 免费",remote:false)
                option("百炼 · 按量付费",remote:true)
                    .disabled(access != .available)
            }.padding(2).background(Color.canvas,in:RoundedRectangle(cornerRadius:8))
            Text(access == .available
                 ? (cloud ? DashboardSpeech.Access.available.hint : "在这台 Mac 上识别，音频不上传。")
                 : (access?.hint ?? "正在检查百炼配置…"))
                .foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
            Divider()
            HStack {
                Text("识别语言")
                Spacer()
                Picker("识别语言",selection:$language) {
                    Text("中文（简体）").tag(SpeechLanguage.zh)
                    Text("English").tag(SpeechLanguage.en)
                    if cloud { Text("自动识别").tag(SpeechLanguage.auto) }
                }.labelsHidden().fixedSize()
            }
            Text("所有会话共用，每次最多录音 60 秒。").foregroundStyle(.secondary)
        }.font(.system(size:12)).padding(14).frame(width:272)
    }

    private func option(_ title:String,remote:Bool) -> some View {
        let selected = cloud == remote
        return Button {
            if !remote && language == .auto { language = .zh }
            cloud = remote
        } label: {
            Text(title)
                .foregroundStyle(selected ? Color.ink : remote && access != .available ? Color.secondary : Color.primary)
                .frame(maxWidth:.infinity,minHeight:26)
                .background(selected ? Color.actionPrimary : Color.clear,in:RoundedRectangle(cornerRadius:6))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}
