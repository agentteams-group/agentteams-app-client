# AgentTeams for Apple Watch

这是一个独立的 watchOS 11+ 应用。手表直接访问同一实例入口下的 Matrix 和 Controller，使用自己的设备登录和钥匙串。开发时 Xcode 可能需要借助配对的 iPhone 发现手表。使用时不需要安装 AgentTeams 手机应用。

## 0.0.1 Preview

[下载设备版 ZIP](https://github.com/agentteams-group/agentteams-app-client/releases/download/v0.0.2/AgentTeams-v0.0.1-preview-watchos-unsigned.zip)，并对照发布页核对 SHA-256。解压后得到未签名的 `AgentTeamsWatch.app`。只有适配手表的设备构建，不能直接点击安装或用于模拟器。需要自己的开发者签名和匹配该设备及应用标识的描述文件。建议从同一版本源码在 Xcode 选择自己的 Team 和唯一 Bundle ID，开启开发者模式后按下方说明安装。预览包不包含可用的 APNs 签名授权。

## 本地开发

在 Mac 上安装带 watchOS SDK 的 Xcode 和 Node.js 22+。从本目录执行以下命令。

```sh
make ui-check WATCH_ID="$WATCH_ID"  # 滚动详情后取消、拒绝和确认，使用示例数据
make check       # 模拟 HTTP 的协议测试和推送筛选测试
make preview     # 用 SwiftUI 在 build/ 输出两种尺寸的组件图
make simulator   # 为模拟器编译
make device      # 为手表硬件编译，不签名
```

打开 AgentTeamsWatch.xcodeproj，选择已配对的 Apple Watch 和自己的签名团队，将 Bundle ID 改为自己的唯一标识，开启手表开发者模式后运行。也可以先用 xcrun devicectl list devices 找到手表标识，然后运行以下命令。

```sh
make install-watch WATCH_ID=设备标识 TEAM_ID=开发团队标识 BUNDLE_ID=应用标识
```

在手表填写完整实例地址、账号和密码。使用 AgentTeams 局域网 IP 证书时，首次登录或根证书变更会显示 SHA-256 指纹。请和部署主机上的完整指纹核对，一致后再信任。HTTP 仅适用于可信局域网，连接仍受系统网络策略约束。登录只保存会话凭证。退出会先删除本机凭证，再尝试注销服务端会话。

Debug 构建可用启动参数 `-demo home` 查看示例，替换 home 为 pending、approval、review、settings、question、talk、control 或 recent 可直达对应页面。预览模式不会提交操作。组件图中的时间、表框和数据均为模拟。模拟器上可用以下命令启动。

```sh
xcrun simctl install "$WATCH_ID" build/Build/Products/Debug-watchsimulator/AgentTeamsWatch.app
xcrun simctl launch "$WATCH_ID" org.agentteams.watch.watchkitapp -demo home
```

## 使用范围

- 首页显示当前助手、待处理数量和可控制的执行。支持选择已有的 Manager 或有权限的团队 Leader 私聊。听写使用手表系统输入面板，确认文本后才发送。
- 待处理包括任务交付审批、限定的低风险只读工具请求、单选和多选问题。工具风险不明、参数过长或含额外风险说明时，请在 Web 或手机端处理。任务审批展示服务端风险提示并要求再次确认。
- 通过消息详情回复会引用原始事件。停止与追加按执行标识发送。提交前重新获取成员、权限和事件状态。已提交仅表示接口收到请求。
- 打开应用及回到前台时刷新。首页每 45 秒更新一次，也可手动刷新。每个房间只取最近 50 条时间线事件，任务摘要取任务索引前 40 项。历史待办可能不完整。加密与已归档房间不提供操作。
- 当前支持手动登录。未提供网页设备码授权、表盘组件和常驻语音。本应用不会在后台轮询。

## 可选推送

默认不要求推送签名。启用需要具备 Push Notifications 能力的签名团队、匹配应用标识和环境的 APNs 提供者证书与私钥、支持 HTTP pusher 的 Matrix 实例以及自己管理的网关。网关默认连接沙箱。TestFlight 和商店版需配置生产证书、对应的手表 Bundle ID 和 APNS_ENV=production。详见[发布指南](../docs/apple-distribution.md)。

1. 在实例信任边界内运行下方命令。将证书和私钥放在仓库外，限制文件访问权限。
2. 将实例入口路径 `/_matrix/push/v1/notify` 反向代理到本机 8916 端口。仅允许本实例的 Matrix 服务访问，禁止公共访问和正文日志。确保 Matrix 允许向这个 HTTPS 地址投递。网关读取 Matrix 发送的事件正文以筛选审批、提问、助手提醒、执行结束、交付及明确提及。发给 APNs 的内容仅包含固定摘要和事件标识。
3. 给安装命令追加 `PUSH=1`，登录后在设置中选择开启通知。注册成功只表示 Matrix 接受了推送配置。实际送达还受实例推送规则、网络与系统通知设置影响。点通知后会重新取数据，需在应用里确认操作。

```sh
WATCH_BUNDLE=应用标识 APNS_CERT=/path/to/cert.pem APNS_KEY=/path/to/key.pem node Relay/gateway.mjs
```

真机验收时，请使用测试账号验证锁屏通知、离开手机后的联网、听写与取消、跨端已处理的审批、重复点击、断网与退出登录。不要使用生产写操作测试审批。
