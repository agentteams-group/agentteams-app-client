# AgentTeams for Wear OS

适用于 Wear OS 3 及以上的独立手表应用，最低 API 30。Android 工程通过 Gradle 的 `:wearOS` 模块构建 APK，依赖 `:core` 和共享的 Android Keystore 实现。安装、登录、发消息不依赖手机应用。

## 0.0.1 Preview

[下载独立 APK](https://github.com/agentteams-group/agentteams-app-client/releases/download/v0.0.2/AgentTeams-v0.0.1-preview-wearos.apk)，并对照发布页核对 SHA-256。该 APK 使用发布证书签名。请在手表上开启无线调试并配对，仅选择目标手表运行以下命令。

```sh
adb devices
adb -s "$WATCH_SERIAL" install -r AgentTeams-v0.0.1-preview-wearos.apk
```

将 `WATCH_SERIAL` 设为列表中的手表序列号。已安装的开发版如果签名不同，不能直接覆盖。请先保留所需数据。登录后按系统提示授权通知，后台提醒会受省电策略和网络连接影响。

## 开发和安装

准备 JDK 17 和 Android SDK 35。从仓库根目录运行以下命令。

```sh
cd android
./gradlew :core:test :wearOS:testDebugUnitTest :wearOS:assembleDebug
adb -s "$WATCH_SERIAL" install -r ../wearOS/build/outputs/apk/debug/wearOS-debug.apk
```

启用手表无线调试后，用 adb pair 和 adb connect 配对并连接。发布版需要自行配置签名。请勿提交签名文件。

使用实例完整地址、账号、密码登录。服务入口需同时提供 Matrix 与 Controller。使用 AgentTeams 局域网 IP 证书时，首次登录或根证书变更会显示 SHA-256 指纹。请和部署主机上的完整指纹核对，一致后再信任。HTTP 仅限可信局域网。手表单独保存登录会话，退出时会删除凭证、清空通知并取消定时任务。

## 交互和限制

- 首页展示当前助手、待处理、执行中、消息与提醒。支持上下滚动、表冠滚动、向右滑动返回。可在已有 Manager 和可用的 Leader 私聊之间切换。
- 点麦克风所在行打开系统听写，检查文本后确认发送。缺少识别服务时可通过输入法手动编辑。消息回复携带原事件引用，追加指令和停止操作绑定执行标识。
- 审批左侧为拒绝，右侧为批准。第二次确认前不会发出操作。高风险或未知工具仅展示信息，任务交付通过 Controller 提交。提问支持单选、多选或自定义回答。
- 活跃首页每 45 秒刷新，也可手动刷新。最近快照仅涵盖各房间最近 50 条事件和任务索引前 40 项。提交时会重新核验房间权限、内容版本和执行状态。
- 在设置里打开提醒后，系统通过 JobScheduler 每 15 分钟请求一次有网络时的后台检查。首次开启以当前快照为基准，合并后续新增的待办、提醒、提及、阻塞和完成事件。节电和网络限制可能使提醒延后，间隔内出现又结束的请求可能漏掉。尚未接入 FCM 实时推送。
- 支持 Wear OS。鸿蒙、厂商自有轻量系统及不支持安装 Android APK 的手表不在此范围。

## 示例与验收

在 Debug 构建中使用示例数据，所有提交都停留在本地。

```sh
adb -s "$WATCH_SERIAL" shell am start -S -n org.agentteams.wear/.MainActivity --es demo home
```

可将 home 换成 pending、approval、review、settings、voice、run、recent。在方形 Android 模拟器上追加 `--ez round true` 可以检查圆屏裁切。实际 Wear OS 的输入法、语音、后台调度和表冠需要在对应设备上验证。
