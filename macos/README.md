# AgentTeams for macOS

在 macOS 14 或以上安装 Swift 5.9+ 和 macOS SDK 后，从本目录运行 `./build.sh`。打开 `../output/macos/AgentTeams.app`。应用使用本机架构和临时签名，尚未公证。复用同一提交里的 `ios/Sources/ATCore`，无需修改 iOS 工程。

输入 Matrix 和 Controller 地址。两个服务共用入口时，Controller 一栏留空。默认入口是本机开发服务 `http://127.0.0.1:18080`。登录成功后会话存入钥匙串，退出时清除。只在信任的部署上登录。开发启动参数 `--login-local-stdin` 只接受管道的两行账号和密码，固定连接本机默认入口。请勿将密码写在命令行或仓库里。

用 ⌘1、⌘2、⌘3 切换助手、我的团队和工作台。⌘R 刷新资源，⌘F 搜索当前已加载消息。右键消息可复制、引用或打开话题。加密房间只显示说明。

## 验收记录

同址部署会探测 Dashboard 会话接口。服务可用时使用统一登录，保留 Matrix 会话和 Dashboard 的会话 Cookie。头像按完整 Matrix ID 匹配账号，使用 Dashboard 的账号头像、Matrix 媒体、Dashboard 默认图及首字逐级回退。头像仅在内存中缓存，退出清空。管道启动为临时登录，跳过钥匙串读写。

- 设置 `AT_TEST_AVATARS=1` 与本机登录测试变量会验证 Dashboard 会话、账号一致性和图片解码。本机验证本人、平台助手与 8 个 Worker 共 10 张图片成功。截图测试可指定 `AT_SNAPSHOT_ASSETS` 指向 Dashboard 的 `public/avatars` 目录。

- `./build.sh test` 覆盖同一消息的流式更新、非原作者编辑、回执、运行控制、话题及部署路径前缀。
- `./build.sh snapshot` 在输出目录生成浅色与深色窗口截图。测试数据独立于真实账号。
- 设置环境变量 `AT_TEST_LOCAL`、`AT_TEST_USER`、`AT_TEST_PASSWORD` 后运行测试可登录本机服务，测试结束退出独立会话。额外开启 `AT_TEST_SELF_ROOM=1` 会创建无邀请的临时私有房间，确认仅有本人后发送、编辑两次、标记已读，最后离开并遗忘房间。
- 2026-12-12 在本机 main-dev 验证通过上述测试。Swift 客户端读到 19 个房间、2 个团队、20 条任务记录和 1 个 Manager。实际窗口已通过登录并显示聊天输入框。没有向真实群聊或助手发消息。
- 目前是分阶段开发版本。上述结果不代表三端互通、不同角色、各运行时及 F01–F50 全部验收完成。
