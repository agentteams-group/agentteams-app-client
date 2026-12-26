# AgentTeams 轻量手表端

独立的 FA / JS 工程，设备类型为 liteWearable，最低和目标 SDK 均为 API 10。优先测试 WATCH GT 5、GT 5 Pro、GT 4、FIT 4、FIT 4 Pro 和 D2。上述型号尚未安装验证，系统 API 版本相同也不保证网络和调试能力相同。

## 工作方式

手表通过华为运动健康的网络能力向个人 HTTPS 中转服务请求一条卡片。中转服务运行在受信任的电脑上，复用全智能版的 Client 登录、权限检查、过期检查和提交逻辑。手表无需输入实例密码，不能直接操作任意 Matrix 房间。无需更改 AgentTeams 服务端。

可查看助手消息、任务进度和待审批，允许对符合条件的请求二次确认批准或拒绝。超过 320 个 UTF-16 单元的正文或超过 48 个单元的标题只读。切换卡片或提交后，旧操作标识失效。查看下一条时重新获取最新列表，列表可能重排。无后台推送、任意发消息或掉线重试。中转服务按单用户单手表设计，适合开发验证。

## 试运行

1. 在本目录使用 Node 22、TypeScript 5.8 和 OpenSSL 3。执行 `sh bridge/build.sh`，然后执行 `node --test bridge/check.mjs`。测试临时生成本地证书，实际用 HTTPS 跑手表页面 JS 和中转服务，模拟穿戴网络 API 及实例。无需外部账号。
2. 准备手机可访问、证书受信的 HTTPS 地址，使用独立端口或域名。将 `entry/src/main/js/MainAbility/endpoint.js` 的示例地址改成该服务的完整 `https://域名:端口/watch`。该地址打入包内，禁止在其中放密钥。禁止重定向和记录请求正文。中转默认仅绑定回环地址，可在可信网络中设置 AT_BIND 指定监听 IP，默认 AT_PORT 为 8443。
3. 设置 AT_CERT 和 AT_KEY 为 PEM 证书链与私钥的本地文件路径，先执行 `node bridge/bridge.mjs --demo`。演示使用模拟实例，有真实的配对和网络传输，不会提交到生产环境。
4. 用支持 API 10 和 FA 的 DevEco Studio 单独打开本目录，配置本地签名和调试设备，构建 entry。通过华为运动健康与应用调测助手安装签名 HAP。签名材料和本地配置请勿提交。
5. 两分钟内在手表上输入终端显示的六位码，最多五次尝试。配对令牌只在内存中保留，最长一小时。断开配对、重启应用或过期后，先终止再重新启动中转进程以重新配对。按 Ctrl+C 结束，进程会尝试注销上游会话。异常结束需在其他设备检查会话。
6. 实例联调时，通过受信任的进程环境提供 AT_SERVER（HTTPS 根地址）、AT_USER、AT_PASSWORD，执行 `node bridge/bridge.mjs`，不要使用 --demo。确保中转所在主机可访问 Matrix 与 Controller，勿在命令历史、仓库或手表中保存密码。

## 设备限制

[华为轻量穿戴开发指南](https://developer.huawei.com/consumer/cn/doc/lite-wearable-guides/lite-wearable-bpta-guide/) 指出，GT 5 及更早运动表与 iPhone 配对时无法发起 fetch 请求。此组合不计入已覆盖范围。还需逐机验证网络权限、系统和配对手机版本、包体限制、圆屏与方屏滚动、完整显示审批参数和触控确认。若需要更旧的系统或不支持网络请求，不能仅修改版本号后宣称兼容。
