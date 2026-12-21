# AgentTeams Mobile · Android

原生 Kotlin / Jetpack Compose 接入端，连接已有 AT，不包含运行内核或服务端。

## 功能

一级导航为助手、我的团队、工作台。工作台包含任务看板、产物和我的文件。开发和验收状态按功能编号记录在 [DELIVERY.md](DELIVERY.md)。

## 构建

- Node.js 22 和 npm 需在 PATH 中。首次构建会用 npm ci 下载锁定的幻灯片解析器，资源打入 APK。幻灯片仅在本地 WebView 解析，不向在线文档服务传输文件。
- JDK 17，Gradle Wrapper 8.12.1。
- Android SDK Platform 35、Build Tools 35.0.0。
- Android 8.0+（API 26），compileSdk / targetSdk 为 35。
- AGP 8.9.2、Kotlin 2.1.20、Compose BOM 2025.04.01，依赖固定版本。

Android Studio 打开本目录，配置 SDK 和 Gradle JDK 后直接运行 `app`。也可以只装 Android 命令行工具：

```bash
sdkmanager 'platform-tools' 'platforms;android-35' 'build-tools;35.0.0'
# 设置 ANDROID_HOME，或在未入库的 local.properties 指定 sdk.dir
./gradlew :core:test :app:lintDebug :app:assembleDebug
adb install -r app/build/outputs/apk/debug/app-debug.apk
```

macOS 的 SDK 默认位置通常为 `~/Library/Android/sdk`，命令行可先设置 `export ANDROID_HOME="$HOME/Library/Android/sdk"`。本机验证使用 JDK 17；可用 `export JAVA_HOME="$(/usr/libexec/java_home -v 17)"` 选择已安装的 JDK。其他系统按自己的 SDK/JDK 位置配置即可。

Windows 对应使用 `gradlew.bat`。Debug APK 自动采用本机调试签名，可直接安装。`./gradlew :app:assembleRelease` 生成未签名的 Release APK；正式签名可在 Android Studio 使用自己的证书完成，不依赖 Play 上架。证书、口令、SDK 本机路径均不提交到仓库。

## 连接 AT

输入手机可访问的工作区统一入口，用现有 Human 账号登录。支持反向代理路径前缀。Controller 必须支持用户 Matrix token 以及项目 workflow / attention 接口，约定见 [接入说明](../docs/integration.md)。

- 真机使用开发电脑的局域网 IP 或 HTTPS 域名，不能使用容器内部域名。
- Android 官方模拟器访问宿主机可用 `10.0.2.2`。
- Debug 和 Release 都支持 HTTP。登录页会提示 HTTP 未加密，建议仅在可信局域网内使用。其他网络请使用 HTTPS。HTTPS 默认使用系统证书校验。局域网 IP 使用 AgentTeams 本地根证书时，首次登录先核对 Dashboard「局域网连接」中的根证书指纹，再点「信任并登录」。扫码携带指纹时会自动比对，仍需首次确认。信任仅保存在本 App 内，换 IP 后同一根证书可复用，原地址换根须重新确认。
- token 使用 Android Keystore AES-GCM 加密，密文放在 `noBackupFilesDir`；密码不保存到磁盘或实例状态。退出时删除密文和对应密钥。

本地 main-dev 模拟器验证时，Matrix 和 Controller 均填 `http://10.0.2.2:18080`。团队文件可从「我的文件」或「账号与连接」连接同一部署的 Dashboard，使用当前账号密码换取独立会话。该入口要求 Controller 根地址下有 /dashboard/ 反向代理。头像优先加载 Matrix 成员头像，再尝试已连接的 Dashboard 账号头像和部署默认头像。加载期间或请求失败时，已识别的账号使用与 iOS 共用的内置头像。构建请保留仓库中的 `ios/Sources/ATUI/Avatars` 目录。

## 本地语音输入

允许麦克风权限后可在输入栏内录音，最长 60 秒。点击方块结束录音并把转写结果追加到当前草稿。录音时主动点「发送」会等待最终识别成功后发送一次。停顿或超时不会自动发送。点叉号、切换房间或离开前台会丢弃未完成的录音和转写，保留原草稿。

优先使用 Android 12 以上可用的端侧识别服务。缺少该服务时使用 Android AudioRecord 和 ONNX Runtime 1.22.0 在设备上转写中文。首次完成录音时从 Controller 同根地址的 `dashboard/speech/ff41770/models/onnx-community/whisper-tiny/` 获取 Dashboard 随附的量化模型、分词表和生成配置，合计约 43 MB。文件校验 SHA-256 后缓存，系统清除缓存后需要重新下载。缺失该版本资源时保留文本草稿并提示重试。

模型请求不携带用户凭据。音频仅保留在本次操作的内存中，不上传至服务端。模型许可随 APK 存放于 `assets/whisper-LICENSE.txt`。语音输入不会自动使用付费服务。

## 测试

```bash
# JVM 契约测试，不需要设备或真实 AT
./gradlew :core:test

# 编译 App、Lint 和 Compose 设备测试 APK
./gradlew :app:lintDebug :app:assembleDebug :app:assembleDebugAndroidTest

# 需要已连接的设备或启动的模拟器
./gradlew :app:connectedDebugAndroidTest
```

根目录也可以执行 `bash scripts/check-android.sh`。JVM 测试使用本地 MockWebServer，覆盖身份传递、登录失败注销、任务隔离、待验收状态、消息路径、重定向拒绝、同步取消、消息修订与撤回、邀请、加密房间识别、六种运行时审批命令及多请求隔离。

Compose 设备测试验证登录表单的空值保护和输入传递，不连接真实 AT。设备测试 APK 能编译不代表测试已在设备上执行。真实会话、Keystore、前后台恢复、任务跳转与审批仍需按 [验收清单](../docs/integration.md#真机验收) 联调。

## 首期边界

不包含团队和 Admin 管理界面、第三方插件、SSO、推送、后台常驻、离线消息数据库、E2EE。检测到加密房间会禁用发送；旧版纯文本审批可在原房间手动答复。
