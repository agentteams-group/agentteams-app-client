# AgentTeams Apple 客户端发布

## 本地验证

在仓库根目录执行。需要完整 Xcode、iOS 和 watchOS SDK、Python 3 及 Node.js 22+。

```sh
bash scripts/check.sh
make -C watchOS check
bash scripts/apple-release.sh ios
bash scripts/apple-release.sh watch
PUSH=1 bash scripts/apple-release.sh watch
```

默认动作 check 禁用签名，在 output/apple 下创建独立归档。检查实际的根标识、手表嵌入层级和版本、可执行文件、网络例外、iPad 方向及隐私清单。无签名检查不能验证开发者资格、证书、Apple 上传校验或通知送达。

## 签名和分发

使用 Xcode 登录有分发权限的团队。为两款应用在 App Store Connect 分别建 **iOS** 记录，选择两个不同的商店名称。首次上传前核实发行授权和标识可用性。下表列出默认值。

| 对象 | 标识 | 用途 |
| --- | --- | --- |
| 手机 | org.agentteams.mobile | iOS 商店记录，可用 IOS_ID 覆盖 |
| Watch-only 容器 | org.agentteams.watch | 独立商店记录，可用 WATCH_ROOT_ID 覆盖 |
| 手表应用 | org.agentteams.watch.watchkitapp | 根标识加 .watchkitapp，推送使用此标识 |

采用 Xcode 自动签名。确保三个标识均归属同一团队并可创建相应描述文件。已有侧载版如使用不同标识，钥匙串和本地数据不会自动迁移，先保留原安装。容器使用 AgentTeamsWatchStore scheme，运行时无需安装手机应用。手表单独调试仍使用 AgentTeamsWatch scheme。

```sh
# 在本机设置 TEAM_ID 和需要覆盖的标识。每个应用为新上传选择未使用的递增构建号。
export TEAM_ID='替换为实际团队标识'
BUILD_NUMBER=37 bash scripts/apple-release.sh ios export
BUILD_NUMBER=2 PUSH=1 bash scripts/apple-release.sh watch export
```

export 可能向 Apple 注册标识和更新签名材料，仅导出到本地。核对 IPA 的签名和描述文件。启用推送时解包 IPA，用 codesign -d --entitlements :- 查看内嵌 Watch 应用，确认 aps-environment 为 production。不要把证书、私钥、凭据或归档提交进仓库。

确认同一提交、配置和构建号后，将命令末尾的 export 换成 upload 才会重新归档并上传。等待 App Store Connect 处理并完成加密合规问卷。上传不会自动提交商店审核。检查 TestFlight 的自动分发组设置。

## 生产推送

默认关闭远程提醒。启用前为手表子标识配置 Push Notifications。PUSH=1 仅给内嵌应用加入推送代码及生产 entitlement。网关使用与子标识匹配的 APNs 提供者证书及私钥。遵循 [网关接入说明](../watchOS/README.md) 将 Matrix 回调限制在实例内部，避免记录请求体。生产和沙箱使用隔离的实例或路由，不能混用设备令牌。发行方私钥仅存放在自己控制的服务中，禁止下发给第三方实例。普通自建实例没有受信任的生产网关时，仅使用应用内提醒。

```sh
APNS_ENV=production WATCH_BUNDLE=org.agentteams.watch.watchkitapp \
  APNS_CERT=/private/path/cert.pem APNS_KEY=/private/path/key.pem \
  node watchOS/Relay/gateway.mjs
```

在 TestFlight 真机上授权提醒，锁屏触发一条测试审批，检查摘要、点击后重新拉取及退出后的行为。注册成功不足以证明送达。未部署生产网关时省略 PUSH=1。

## 提审准备

- 使用公网可信 HTTPS 隔离实例，给两款应用分别准备可登录、可重置的审核账号。预置助手、可安全批准和拒绝的任务、测试消息。限制工具权限，禁用生产资源和真实外发。整个审核期保持服务在线。只在审核备注中提供账号和密码。
- 核对实例、模型供应商、附件、语音、推送网关的数据处理和保留策略。依据实际运营方填写隐私标签和联系方式，确认[隐私政策](apple-privacy.md)与实际运营方式一致后，将其与[支持页面](apple-support.md)发布到公开 HTTPS 地址。确认适用地区的备案、品牌授权、年龄分级及加密出口申报。不要随意勾选加密豁免。
- 准备真实 iPhone、iPad 和 Apple Watch 截图。在 TestFlight 验证全新安装、登录、重启、聊天、审批、无通知权限、断网重试及退出。Watch 需单独验证离开手机后的联网。首轮建议手动发布。

### 给审核员的操作说明草稿

AgentTeams connects to an existing workspace. Use the HTTPS workspace URL and credentials provided in App Review Information. No server setup or account creation is needed. On iPhone or iPad, open the assistant list and send a test message. On Apple Watch, enter the same workspace URL and the supplied watch credentials directly on the watch. Open the pending list, inspect a sample approval and confirm or decline it. The watch works independently of the phone app. Notifications are optional.
