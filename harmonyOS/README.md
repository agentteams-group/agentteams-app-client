# AgentTeams for HarmonyOS Wearable

独立的 ArkTS / ArkUI 手表客户端，面向 HUAWEI WATCH 5、WATCH 6 和 WATCH 6 Pro 的全能模式。最低运行版本为 HarmonyOS 5.1.0（API 18），编译目标仍为 API 23。网络层通过 Remote Communication Kit 禁止自动重定向，避免登录密码和令牌随请求跳转。

以上为适配目标，尚未通过真机验收。GT、FIT 和 D 系列请使用独立的 [Lite Wearable 工程](lite/README.md)。两个工程复用 Client 协议和审批规则，安装包不通用。详见[机型与销量覆盖验收](coverage.md)。

## 运行

1. 首次构建前在本目录运行 `sh prepare-voice.sh`，从固定版本下载约 24 MiB 的[普通话 Zipformer 模型](https://huggingface.co/csukuangfj/sherpa-onnx-streaming-zipformer-zh-14M-2023-02-23/tree/204ad334e2e683fd295359930cc16fc0432a23ac)并验证 SHA-256。使用带 HarmonyOS API 23 SDK 的 DevEco Studio 打开本目录，完成工程同步，或运行 `ohpm install` 安装 [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx/tree/master/harmony-os)。模型随全智能版打包，不进入 Git 和轻量版。已下载的文件通过校验后可离线复用。
2. 选择 Wearable 模拟器或已配对的开发手表。设备安装需在 Project Structure 中配置本地签名，勿提交签名配置及私钥。选择 entry 并运行。已安装 DevEco Studio 和 DevEco CLI 时也可在本目录执行 `devecocli build --modules entry`。
3. 在登录页向下滚动并选择“离线体验”。示例使用内存里的模拟接口，无需账号，不会访问网络。首页应有一条待读取文件的请求。点拒绝或批准，取消一次，再次选择并确认，待审批应清空。发送一条指令并在最近消息中检查。退出后示例数据会清除。
4. 使用真实账号时，填写 HTTPS 实例根地址（允许端口）、账号和密码。同一域名需直接提供 `/_matrix/client/v3` 和 `/api/v1`，证书需受系统信任。手表通过系统提供的网络访问实例，不需要配套手机应用。未实现私有根证书配对和明文 HTTP。

## 范围

- 登录后用系统关键资产服务保存实例、用户 ID 和 Matrix 访问令牌。密码仅用于本次登录。无法保存会话时显示提示，本次仅在内存使用。退出会清除本地记录并请求服务端注销，网络失败时需从其他设备撤销会话。
- 在已加入的 Manager 或本人管理的团队 Leader 双人私聊中发文字。仅处理 Controller 提供的目标，跳过归档、加密、无发言权和成员不全的房间。每个房间读取最近 50 条事件，跨会话展示最近 20 条消息。任务页读取任务索引前 40 条中的非执行项。
- 审批限上述私聊。仅允许低风险读取类工具（结构化回答或 OpenClaw、QwenPaw 传统指令）和明确发给本人的合规任务验收。操作需二次确认，提交前重新读取并核对权限、事件和参数。任务验收走 Controller，工具审批回复 Matrix 原事件。已编辑请求会被隐藏，请在完整客户端检查。其他房间的审批和执行控制暂未覆盖。
- 「待答复」支持上述私聊中发给你的结构化提问，可逐题单选、多选或自填。确认后重新核对原卡再发送。无明确期限时按 30 分钟处理。
- 在首页确认「说给」后面的助手，轻点麦克风，首次使用时允许麦克风权限。想换人可先点「写消息」选助手。首页默认显示上次打开的助手，若不可用则显示列表第一位。
- 看到「请说话」后说普通话，停顿或点「说完了」即可结束，每次最长 20 秒。写消息页的麦克风可继续追加内容。识别在手表本地进行，录音不保存、不上传，只有确认发送后才会发送文字。取消、返回或切到后台会停止听写，保留原草稿。无录音权限时可打字。
- 首页在前台每 45 秒刷新，也可手动刷新。暂无后台推送和持续连接。

## 验证

在本目录和 `lite/` 分别执行 `hvigorw --mode module -p product=default -p module=entry@default assembleHap --no-daemon`。需先将 DevEco Studio 的 Node、Hvigor、OHPM 和 SDK 工具加入 PATH，并安装工程依赖。未配置签名时，产物位于各自的 `entry/build/default/outputs/default/entry-default-unsigned.hap`。

全智能版可在 HarmonyOS 6.1 API 23 Wearable 模拟器上复测。仅连接一个模拟器时，在本目录执行以下命令。

```sh
hdc install entry/build/default/outputs/default/entry-default-unsigned.hap
hdc shell aa start -a EntryAbility -b org.agentteams.watch
```

滚动登录页进入「离线体验」，核对审批二次确认后待处理数从 1 变为 0，向 Manager 发送 `status` 后检查最近消息，再查看任务进度。轻量版使用 Lite Wearable 预览器检查圆屏和方屏布局。离线体验和预览均不能验证真实账号或设备联网。

使用 Node.js 22、TypeScript 5.8 和 OpenSSL 3（`tsc` 和 `openssl` 在 PATH 中）运行 `sh tests/run.sh`。测试覆盖会话、离线体验、消息路由、审批提交及权限变化，也包括轻量版页面逻辑与本地 HTTPS 中转的联调、销量加权计算。构建产物位于被忽略的 build 目录。

分别在 WATCH 5（API 18）和 WATCH 6 系列上检查圆屏边缘、输入法和返回手势，在 Wi-Fi 和蜂窝网络登录测试实例。用测试账号验证登录接口返回 307 时不跟随跳转。锁屏再解锁、杀进程重开并退出，确认会话恢复和清除。用另一端处理同一审批后，再在手表确认，检查服务端没有重复决定。
