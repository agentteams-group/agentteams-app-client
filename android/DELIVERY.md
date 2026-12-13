# Android 交付记录

基线 `01d3ab8`，分支 `feat/app-android`。按 [共同验收标准](../docs/app-client-delivery-plan.md) 逐项核对。开发中表示部分路径可用，待验证表示已有实现及局部证据，已验收要求真实部署走查。

| 编号 | 能力 | 基线差距 | Android 状态与证据 |
| --- | --- | --- | --- |
| F01 | 配置连接 | 地址校验和连接已有，错误缺少字段定位 | 已验收 · 本地真实服务直连和双路径前缀、地址格式、连接失败、登录拒绝、Controller 404 后撤销登录、冷启动恢复通过。拒绝自签证书，未对可信 HTTPS 部署做成功链路验证 |
| F02 | 登录与会话恢复 | Keystore 已有，401 重新认证和位置恢复缺失 | 已验收 · 普通成员实测 401 过期退出，重新登录恢复到原任务；注销、冷启动及切换账号通过 |
| F03 | 权限投影 | 助手未按房间及团队角色筛选 | 已验收 · Team Admin 与 L2 成员对照，普通成员只看到 dev-team，Manager 列表 403 按权限隐藏。实时切换发言权限后，输入框、编辑、撤回与引用入口同步变化 |
| F04 | 三入口与上下文 | 旧导航需调整，缺少跨页返回栈 | 已验收 · 三入口及子页切换保留关键词与视图。实测从任务到来源会话、从时间线到执行节点再返回，文件关闭后保留目录 |
| F05 | 助手与团队列表 | 旧列表缺少分组、时间、有效摘要 | 已验收 · 助手和团队分组、摘要、时间、未读与角色。实测两支团队列表、4 个协作房间主任务名、聊天标题、成员和产物分组头像，含深浅色 |
| F06 | 房间邀请 | 可接受或拒绝，缺邀请人 | 已验收 · 实测邀请人和房间，拒绝后服务端 membership 为 leave，再次邀请并接受可进入 |
| F07 | 消息历史与同步 | 有增量、历史与修订，需补乱序和分页竞态 | 已验收 · 同一账号两个设备、跨页历史、增量覆盖和撤回、后台与飞行模式缺失窗口恢复、原位锚点均已核验 |
| F08 | 输入与发送 | 可发送重试，缺跨房草稿与发送状态 | 已验收 · Markdown 跨房草稿保留，明文保留标记，已发送到已读切换，断网同一事务重试通过 |
| F09 | 提及与引用 | 有提及，缺引用定位 | 已验收 · 选择头像和成员，实发目标完整 ID 与被引用事件均匹配，跨页引用定位和撤回占位已走查 |
| F10 | 搜索与定位 | 缺搜索与定位 | 已验收 · POST 房间检索分页 50 → 52，点击旧回复加载历史并进入话题，返回恢复原会话。无搜索能力的降级有契约测试 |
| F11 | 未读、已读与提醒 | 能发已读，缺对端回执与提醒定位 | 已验收 · 房间计数、@定位、提醒和历史不抢已读通过。私聊和五人群实测发送时受众、定向已读与成员头像。旧编辑回执不沿用，话题隔离有契约测试 |
| F12 | 消息菜单与话题 | 缺主动编辑、撤回、话题和菜单 | 已验收 · Android 按本人和其他发送人显示不同菜单，长按结构化正文可进入话题，原位返回及引用通过；本人编辑和撤回见实测。共享 Codex Harness 对编辑再次启动运行的风险仍在，详见下文 |
| F13 | 房间上下文 | 缺上下文视图 | 已验收 · dev-team 管理员、Leader 和 Worker 头像及角色在浅深色均可见，关联任务与最近活动能回到原消息。私聊文件保存和回看通过 |
| F14 | 消息块合并 | 有基础替换，缺结构块合并 | 已验收 · 按 Agent、运行、线程和补充隔离。#1853 的工具修订、审批、回复和两文件报告在冷启动、断线和再次加载时各保留单份。迟到及重复投递有单测 |
| F15 | 首段与流式 | 缺流式标记、阅读锚点及回执 | 已验收 · 首段、原位编辑、撤回、已读、停止、后台 105 版、断网 52 版及两轮各 61 版帧提交已测。双 Agent 回复与补充交错时保留展开、草稿与位置。高负载真机流畅度未测 |
| F16 | 执行摘要 | 缺执行摘要 | 已验收 · main-dev 多步折叠展开、指定 Agent、停止及历史状态，隔离 QwenPaw 审批中、等待回执、等待执行更新、文件读取成功和失败均实测。问答分支另有契约测试 |
| F17 | 工具列表和详情 | 缺工具明细 | 已验收 · API 35 模拟器。实际失败 470 ms、成功 2269 ms、参数与错误原因和结果均可展开，中断后显示结果未确认。设备测试核对长输出复制 |
| F18 | 工具类别 | 缺工具分类 | 已验收 · 真实 Matrix 执行历史已核对目录、读取、批量写入、搜索、终端、任务与外部工具。截断、搜索不完整与失败单独标注，未知工具保留原名和通用详情 |
| F19 | 可见思考摘要 | 缺可见摘要 | 已验收 · 在真实 Manager 历史中展开 7 次调用，三段可见摘要与 Matrix thinking.content 哈希吻合，前后顺序与原事件一致 |
| F20 | 任务派发卡 | 缺任务派发卡 | 已验收 · dev-team 群中的 Leader 派发卡含标题、来源、负责人和 5/5。点进 #185 正确详情并打开协作房间，返回保持原位置。已删除任务链接显示不可访问 |
| F21 | 任务与子任务进度 | 缺任务进度卡 | 已验收 · 看板、聊天卡和任务概要显示当前步骤和进度。API 35 模拟器验证待验收、阻塞、返工及 0/1 → 0/2 → 1/2，返工历史不重复计数。索引不完整时隐藏分母及进度条 |
| F22 | 运行时能力 | 缺运行能力检查 | 已验收 · main-dev 五人群切换执行者、停止回执与冷启动重放通过。新旧 QwenPaw 适配器在隔离 Matrix 实测普通发送、运行中补充与排队入口、过期停止恢复。未知状态和能力不全有契约测试 |
| F23 | 当前轮补充 | 缺补充发送 | 待验证 · 三类文本、m.file 定向补充获 accepted，原轮回复读出文件内容。m.image 处理后仍收到 run_ended，已支持核对回复与取回草稿，待 Codex Harness 修复后复测 |
| F24 | 排队 | 缺独立队列 | 已验收 · 普通、引用和话题排队均按不同的 completed 回执实发，离开会话继续处理。断网失败、重试只发一次、移除和房间隔离已验。保留原收件人、话题和引用。截断同步后核对成员及原运行。 |
| F25 | 停止 | 缺停止确认 | 已验收 · 私聊和定向群聊已实测。停止中退出再进入仍显示等待，回执和运行终态对应同一 Agent 与运行号。离线点击未投递，重连保留草稿。 |
| F26 | Ask User | 已有问答协议，需补卡片状态 | 已验收 · 单选、多选、自填、必答、重试、超时、双会话冲突已测。隔离 Codex Manager 原生提问、Android 选择、回执和最终回复两轮通过，默认部署未开启提问开关 |
| F27 | 工具审批 | 已有审批协议，需补回执状态 | 已验收 · main-dev 历史 MCP 请求、仓库范围与参数，隔离 QwenPaw 两份并发审批的允许、拒绝、回执及等待任务唤醒已验。超时、取消与参数变更有设备测试，模型原轮继续单列 F28 |
| F28 | 等待用户与恢复 | 缺跨端后续处理状态 | 已验收 · 双会话同步答复、审批回执和执行结果。同房多请求、不同答复冲突、原轮恢复后成功及失败均已验证 |
| F29 | 语音输入 | 缺录音和转写 | 已验收 · API 35 模拟器通过系统麦克风输入测试语音，设备上真实模型转写中文。权限拒绝、静音重试、录音计时、取消、追加草稿、手动编辑和断网复测通过，未向聊天发送语音 |
| F30 | 文本和附件草稿 | 缺附件草稿与配文 | 已验收 · 系统文件、照片、我的文件、粘贴、预览、移除、类型和大小显示、上传进度及重试通过。飞行模式重试后服务端只有一条图片配文消息。历史保存和下载通过 |
| F31 | 交付与审查卡 | 缺交付和审查卡 | 待验证 · #1853 普通产物与 dev-team 敏感产物已实测，含节点归属、确认下载与撤销访问。审查卡有设备测试，缺真实 review.report |
| F32 | 助手提醒 | 缺主动提醒配置 | 已验收 · 平台助手真实提醒跳转和清除。dev-team 同值保存后回读 180 分钟，过期 revision 返回 409。共享实例保持原开关和周期，未切换实际投递策略 |
| F33 | 状态看板 | 有基础看板，缺搜索与完整状态 | 已验收 · 21 条任务归为 4 个主任务，含进度和负责人头像。Run ID d2bc264e、节点负责人及标题均能匹配主任务，项目 ID、跨团队同名和缺失父项有测试 |
| F34 | 项目视图 | 缺项目视图和排序 | 已验收 · 真实项目同名同编号、任务同编号，按活动和名称排序、筛选、搜索、返回与选择恢复，分别进入对应团队的 Matrix 房间 |
| F35 | 任务概要 | 有基础详情，缺节点与完整字段 | 已验收 · #185 成功、5/5、0:28:45，说明、依赖、下一步、交付和节点已验。实测待验收、阻塞、需修订、取消与成功附说明。通用失败分支尚无独立真实样本 |
| F36 | 依赖拓扑 | 缺依赖图 | 已验收 · 实测适配、双指缩放、平移、图例、节点列表及上下游切换。#1853 汇合节点与五项依赖一一匹配，能打开节点下多个产物 |
| F37 | 事件和 Trace | 缺时间线与 Trace | 已验收 · main-dev 时间线、节点及未配置提示通过。隔离 Controller 读取真实 QwenPaw、Collector 和 Langfuse 的 2 轮 40 步，失败与恢复、长输出和刷新通过。main-dev 的采集和查询配置仍有故障 |
| F38 | 跨入口跳转 | 仅能跳房间 | 已验收 · 聊天卡、任务、节点、事件与产物能互通。#185 来源跨 433 条原始记录直接高亮，原筛选、节点和滚动位置可恢复 |
| F39 | 全局产物 | 缺全局产物 | 已验收 · 两团队独立任务分组，按最近活动或名称排序，点击面包屑返回。#1853 实测 result.md 和 36 份子产物，文档、代码和数据可筛选，同名文件按目录区分，预览返回保持选中。单文件无时间字段，保留服务端顺序或按文件名排序 |
| F40 | 我的文件导航 | 缺个人和团队浏览 | 已验收 · 个人与团队按文件名和路径搜索，列表、目录树、网格、预览和下载已实测。切换到另一团队后回到 dev-team 原目录，搜索结果返回保留。大目录继续加载见下文 |
| F41 | 预览格式 | 缺文件格式预览 | 已验收 · 图片、文本、Markdown、HTML、JSON 及源码、Python、Shell、PDF、PPTX、旧版 PPT 已走查。旧版 PPT 字号与列表符号存在差异，详见下文 |
| F42 | 文件预览状态 | 缺预览状态 | 已验收 · 真实大文件下载、断网重试与清理、未知格式、404、加载与返回保留选中已走查。403 通过设备和契约测试，未改真实文件权限 |
| F43 | 保存到文件区 | 缺保存到文件区 | 已验收 · 历史和当前附件保存后从聊天与「我的文件」重新打开，与原图、系统导出一致。三端协议实现列出并读取同一路径的个人、dev-team 副本，SHA-256 一致 |
| F44 | 文件选入会话 | 缺工作区选取 | 已验收 · 个人文件配文实发收到 FILE_OK。团队附件草稿、团队工作区多选引用、跨房隔离、预览、过期重连已走查，Tester 回传文件校验值匹配 |
| F45 | 取消任务 | 缺取消 | 已验收 · 独立任务填写原因取消，主任务与运行节点转 cancelled，已完成节点和文件保留。未验证工具进程立即停止 |
| F46 | 归档与恢复 | 缺归档和恢复 | 已验收 · 归档只读、看板隐藏、按标题打开历史与节点产物，恢复返回看板。iOS 恢复和 Mac 再归档后 Android 自动切换可写与只读 |
| F47 | 永久删除 | 缺永久删除 | 已验收 · 运行中禁删，确认列出关联记录，核对删除回执。最新一轮 3 条记录的 meta 和 files 全部 404，原 21 条任务状态、团队、房间不变 |
| F48 | 连接恢复与失败 | 有前台同步，需补重连和会话隔离 | 已验收 · 断网保留原内容与草稿，补齐 52 次编辑，普通消息和队列重试只发一次。Matrix 401 重登恢复原任务。Dashboard 401 在文件页和账号页实测重连。429 延迟解析及登录提示已通过契约和设备测试，未触发 Android 真服务限流 |
| F49 | 系统交互与无障碍 | 需重做主题及无障碍适配 | 已验收 · 320dp、1.3 倍字、深色、关闭动画、输入法、返回、键盘和焦点恢复通过。TalkBack 普通话实听助手列表、未读、选中状态、工作台与任务详情，系统无障碍焦点和滚动到达节点产物。 |
| F50 | 跨端走查 | 待真实账号跨端联调 | 待验证 · main-dev 双角色、助手补充和排队、群聊配图及定位、历史附件保存、系统导出、#1853、三端分别取消和清理任务已对照。尚缺该部署群聊结构化答复及回执。Mac 部分操作通过客户端方法驱动 |

## 阶段 1

- 基于 01d3ab8，复用本地 17c9f06 中 android 的团队、任务、文件、执行控制及测试基础。核对 Dashboard 89eda674 的 use-matrix、ChatRoom、message-read-status 及 AgentTeams e5b4cc00 的 internal/server/http.go。
- API 35，main-dev 本地部署，Matrix 与 Controller 通过 10.0.2.2:18080 访问。Human 登录，平台助手收发，团队列表。截图在本地 android/build/evidence 下。对比手机原型，已实现紧凑顶栏、右侧本人和左侧助手。真实 Codex 会分别投递执行状态、预览、终稿，第一版截图出现重复内容，转入 F14。
- Gradle 离线缺 UTP additional-test-output，使用 adb 安装测试包并运行 AndroidJUnitRunner，登录表单两项通过。

## 阶段 2

- Dashboard 89eda674 对照 direct-execution.ts、group-execution.ts、message-read-status.ts、a2ui/protocol.ts 和 assistant-reminder-settings.tsx。Codex Harness tool_progress.py 的 answer_preview 与最终文本是独立事件，使用 sender 和 run_id 限定预览收敛范围。历史记录保留原始事件。
- API 35 模拟器已验证 Manager 回执、折叠和展开思考、运行控制栏与正在输出、助手提醒读取、拒绝录音权限。截图 stage2-chat、stage2-expanded、stage2-run1、stage2-run2、stage2-reminder、stage2-denied。与原型相比当前工具按事件折叠，多步跨事件还需合并。设备没有识别服务，未验证转写结果。
- 团队文件协议差异影响 F40、F43、F44。Controller GET /api/v1/teams/{name}/files 在 main-dev 实测 404。Dashboard 的 src/app/api/agentteams/teams/[name]/files/route.ts 通过服务端 RBAC 后访问 MinIO，Controller internal/server/http.go 仅注册 Human 文件路径。需核对可用的团队文件服务入口及写权限。

## 阶段 3

- 对照 Dashboard collaboration-files 路由，使用同部署 /dashboard/api/auth/login/ 的独立会话，校验完整 Matrix ID，访问 /dashboard/api/agentteams/collaboration-files/。已实测读取团队目录，解决阶段 2 的 404。头像采用 Dashboard avatars.ts 规则和账号接口，见 avatar-assistants、avatar-teams、avatar-both。
- 看板 s3-board、详情 s3-task、拓扑 s3-topology、时间线 s3-events、s3-trace、节点产物 s3-deliverables、预览 s3-preview、团队文件 s3-team-files 和 s3-reports。对比原型，看板采用紧凑分组，拓扑仍需改善长标题及连线。Controller internal/server/observability_config.go 中 Trace 依赖的可观测配置在此部署缺失，保留真实错误。
- API 35 系统选择器读取本地测试文档，未发送。修复离线 WebView 无法加载独立解析 worker，PPTX 第 2/23 页 s3-slides2，PDF 第 2/14 页 s3-pdf2。历史 Markdown 附件保存到个人文件并回看，见 s3-saved、s3-open-saved、s3-render-saved。Gradle test、lintDebug、assembleDebug 与设备测试包编译通过。

## 阶段 4

- Android 15 API 35 模拟器，0.1.0 Debug，main-dev，Codex Harness。Gradle 32 个 JVM 测试通过，lintDebug 0 错误和 3 警告（Debug 明文、allowBackup、KTX 建议），Debug APK 和设备测试包已生成。通过 adb 运行 AndroidJUnitRunner，登录表单 2 项及按钮热区与标签选中 1 项通过。
- 截图 p4-archive、p4-dark、p4-dark-chat、p4-small、p4-ime、p4-board-large、p4-avatars、p4-account、p4-member、p4-chat。深色下卡片、消息和头像仍可辨识，窄屏的长标题改为省略号；字体、屏宽、夜间模式及网络已恢复。
- 首次断网重试在服务端仅有一条请求，切回前台才同步。改为监听默认网络切换，取消旧长轮询，以同一 since 和 timeout=0 补增量。复测见 p4-loss2、p4-restored2、p4-retry2、p4-fully-online，单次重试后前台收到 ONLINE_OK。
- 对照 Dashboard room-archive.tsx 与 Controller task_room_archive.go，删除前重新 GET /api/v1/task-rooms/{id}/archive 校验三个布尔字段，再 POST /api/v1/task-rooms/{id}/delete。服务端可能先清理任务文件再删除房间，出现 409、503 或 502 不能假定全部成功，保留错误并刷新。仅做契约验证，未删除既有业务数据。

## 增量联调

- Matrix 与 Harness 的真实回执见 run-queue1、run-steer、run-ending2、run-tool-details、run-stop2 和 photo-chat。按消息时间戳，收到 completed 后 22 ms 记录排队发送。Codex bridge.py 的 requested_of 只允许目标完整 Matrix ID。Dashboard direct-execution.ts 按 message_id 或 message_run_id 标记停止。
- 图片 29,553 B，单个 m.image 中含文件名、配文、mxc 和类型。见 photo-final、photo-view、photo-saved-team、team-saved-preview、photo-selected、file-ok。公开测试图留在个人与 dev-team 的聊天附件，方便同一部署跨端对照。search-results、found-queue、find-prev 为搜索定位与跨页加载。
- 管理员同时是两个团队的 Team Admin。经授权通过 POST /api/v1/humans 创建仅有 dev-team 授权的 L2 临时账号，未覆盖团队成员配置。GET /api/v1/managers 返回 403，GET /api/v1/teams 仅一个团队，GET /api/v1/tasks 仅该团队六条记录，归档和删除权限均为 false。截图 member-invite、member-home-ok、member-team-ok、member-board-ok、member-team-image。仅令测试账号会话失效，见 member-401、member-return。退出后删除该账号返回 204，Human 数量恢复为一，Matrix 群成员和团队均无该账号。
- 测试任务 AndroidQA-1234 通过团队助手创建，主任务和唯一执行节点取消后核实绑定，归档 → 恢复 → 再归档 → 永久删除。操作前确认无其他任务关联，事后两条 meta 返回 404，归档为空，另 20 条任务仍在。见 qa-checkmain、qa-cancelled、qa-readonly、qa-restored、qa-filter-hidden、qa-deletion-confirm、qa-deleted。执行节点在产物生成前已取消。
- 本轮 JVM 测试 38 项通过，Gradle 构建及 lintDebug 通过。APK 与证据在 android/build/evidence，未入库。

## 任务回看与消息修订

- Dashboard src/lib/nav-hash.ts 与 Harness common/task_native.py 的任务链接在 progress_only 文本块中出现。AndroidQA-File 实际派发、进详情、归档、回看 result.md 和节点 qa.md，见 q2-card-new、q2-detail、q2-archived、q2-result、q2-md。下载到系统目录 q2-saved 的 qa.md 与服务端一致，11 B，SHA-256 为 5740181166eddf5c945fab4dcabc7a63906b55ee93cc20415929814d34b8ac09。确认无其他关联后清理专用房间，两个文件请求均 404，见 q2-purged。
- 个人文件 GET /api/v1/humans/{human}/files?recursive=1 使用 nextKey 作为下一页 cursor，对照 human_files_handler.go。见 tree-unfold、tree-search、tree-results。
- F12 协议影响也涉及 F07、F14。实测同一条私聊测试文本原发和编辑后各收到一次 Codex 运行及 OK 回复，Android 只显示一个更新后的本人气泡。见 f12-menu、f12-thread、f12-back、f12-editing、f12-edited、f12-redacted。与 Dashboard src/lib/matrix-api.ts:534–557 一致，编辑使用 PUT /_matrix/client/v3/rooms/{room}/send/m.room.message/{txn}，附 m.replace、m.new_content。main-dev codex-harness/src/agentteams_codex/bridge.py:117–136 调用 deepseek-harness/scripts/matrix_channel.py:22–94 的 matrix_events，允许个人房间 Human 的 m.text，未排除 m.replace。编辑可能再次触发执行，客户端保留现有协议，其他 Harness 未验证。
- F31 依据 Dashboard review-report-card.tsx:118–137 生成引用原报告的修复草稿，需本人确认发送，不自动创建任务。实测环境尚无 review.report 样本。本轮 42 项 JVM 测试、Debug 构建、lintDebug 通过。

## Android 15 交互回归

- F33–F36、F39 对比 5 个子任务的拓扑，旧图 s3-topology 的父子关系连线穿过节点，改为优先画依赖边、单列居中、跨层绕行，长标题两行和独立的选中边框。截图 g-search、g-fit、g-select、g-files、g-return、g-project、g-global、g-projects 和 g-htmltask。
- main-dev 的 GET /api/v1/tasks 未提供 created_at，任务文件也没有时间戳。对照 Dashboard src/lib/project-time.ts 和 artifacts-section.tsx，按已同步的执行房间最近消息、可用创建时间及项目 ID 日期取最新，缺时间的任务在后。文件页明确显示原始顺序或按名称。
- F41–F42，实测 dev-team 的 18115 B index.html 在 Android WebView 中原先仅有背景色。使用与预览区同高的隔离 iframe，禁脚本、外部资源和跳转，见 current-html 和 current-source。超过 64 MiB 的远端预览改为按原鉴权请求流式下载到系统文档，分块传输与 403 有协议测试。Controller human_files_handler.go 默认个人文件上传上限为 64 MiB，本地无超限实物。
- F26 本地 Codex 在私聊中返回 NO_TOOL，截图 native-asked。bridge.py:1574–1596 仅接收真实 item/tool/requestUserInput 后发送 confirmation，未修改 Harness 配置或伪造运行事件。
- 2026-12-13，Gradle :core:test、:app:lintDebug、:app:assembleDebug、:app:assembleDebugAndroidTest 成功。44 项 JVM 测试，4 项 AndroidJUnitRunner 测试通过。lint 保留原 3 个警告。当前账号头像见 current-list、current-teams、current-chat。

## 会话头像和已读回归

- 当前版本的 dev-team 成员表包括本人、Leader 和三位 Worker，按完整 Matrix ID 匹配头像与身份。见 del-list、del-group、del-members、final-activity 和 final-jump。点击活动回到对应气泡，消息全在一屏内时不再误报新消息。
- 较早气泡收到新编辑且其后已有其他消息时，已读事件跟进最新有效编辑，原消息排序不动。撤回该编辑后重新选择最新可见事件，回归用例 TimelineTest.editingAnEarlierMessageMovesTheReceiptButNotTheBubble。
- 最终本地回归 45 项 JVM 测试和 4 项 Android 设备测试通过，lintDebug 0 错误、3 警告。分阶段 APK、截图、测试结果及对照页在本机 android/captures/20261213，未提交个人会话内容。

## 私密 Matrix 房间联调 · 2026-12-13

- 本地 dev-team 临时普通成员创建仅含测试双方的私密房间。截图 qa2-invite、qa2-rejected、qa2-reinvite、qa2-joined。完成后双方均 leave 和 forget，房间不在 joined_rooms，测试 Human 删除返回 204，平台只剩原管理员，团队已无该成员。未执行 homeserver 数据库清理。
- 原文、两次编辑、终稿分别为 stream-first、stream-second、stream-third、stream-final。真实 Matrix PUT 与 GET m.fully_read 轮询间隔 40 ms，发送端收到投递成功后约 58、49、49、50 ms 观察到对应已读。该延迟包含轮询，不能等同首帧时间。qa2-sent、qa2-read、qa2-undo、qa2-new 和 qa2-self 展示已读、撤回、再次覆盖以及同一账号另一设备的右侧消息。
- 旧版后台错过 53 次编辑时只有修订没有根事件，见 qa2-gap-observed。修复为优先补一页历史，仍缺根时调用 Dashboard matrix-api.ts 的等价原生 GET /_matrix/client/v3/rooms/{id}/event/{eventId}，校验房间、事件与发送人。后台 105 次覆盖后 qa2-auto-gap，模拟器断网前后 qa2-before-offline、qa2-airplane、qa2-recovery。锚点测试 anchor-before、anchor-after、anchor-latest 显示 History check 32 至 43 位置保持，点击新消息后才更新已读。
- F10 共享协议差异。Dashboard src/app/api/matrix/search/route.ts 转发 GET /_matrix/client/v3/search?filter=…，main-dev 返回 405 M_UNRECOGNIZED。原生 POST 同路径，search_categories.room_events.filter.rooms 限定当前房间，results[].result 实测有 room_id，翻页参数 next_batch。检索索引含中间修订，已加载消息按当前正文过滤，按根事件去重。截图 search52、search52-all、search-unloaded-thread、search-located-thread、search-thread-return。
- qa2-pending、qa2-highlight、qa2-mention-menu、qa2-mention-draft、qa2-mention-done、qa2-mention-deleted 分别记录 @提醒、定位、定向引用及撤回。服务端核验 m.mentions.user_ids 与 m.in_reply_to.event_id。qa2-draft3、qa2-draft-other、qa2-draft-self、qa2-draft-md 为 Markdown 草稿隔离及发送。
- Debug SwiftShader 模拟器的 30 次连续修订间隔约 160 ms。移出主线程解析、避免重复 Markdown 排版后，gfxinfo 首轮 P50 20 ms、P95 105 ms，重复测量 P50 133 ms、P95 250 ms。宿主机并行编译，未达成稳定流畅的性能验收。两轮最后的已读与终稿 ID 相符。JVM 测试 50 项，本轮 Gradle 测试、构建、lint 均通过。

## 登录与交互卡回归

- F01，Matrix 授权失败与 Controller 拒绝访问分别提示。Controller 验证失败后注销本次 Matrix 会话。未将原始服务响应放入表单。
- F26–F28，对照 Dashboard intervention-card.tsx 的自填与选项互斥规则。提问与其他块按消息内顺序显示，失败保留填写内容，未修改时重试复用原事务 ID。审批打开确认框时同样检查超时和回执。
- hitl-check 构建、lint 和 53 项 JVM 测试通过。API 35 上 AndroidJUnitRunner 8 项通过，包含 3 项使用测试输入的 Compose 交互卡测试。未用合成消息替代 Harness 实测。

## 助手提醒

- 本地 GET /api/v1/assistant/context?team=dev-team 的 context.lastMessageId 对应 Matrix m.room.message，携带 org.agentteams.assistant_reminder、recipient 和 progress_only。对照 Controller assistant_delivery.go:94 和 Dashboard assistant-reminders.ts，列表摘要与最近活动保留这类提醒。截图 digest-context、digest-settings 和 digest-linked。
- 对照 assistant_handler.go:105–143，使用相同配置及失效 revision 在 manager=default 上检查 PUT 冲突。实际返回 409，GET 复查 owner、roomId、revision、context 完全相同。客户端仅提交 owner、revision、enabled、everySeconds，分钟向最近秒取整。契约覆盖拒绝跨房间配置与保留 summary。
- 修复较早消息的新编辑造成已读位置回退的问题。新增两项测试，55 项 JVM 通过，Gradle 构建与 lintDebug 通过。

## 工具步骤

- Dashboard toolcalls/tool-call-card.tsx、task-tool.ts 及 main-dev Codex tool_progress.py:321–386。工具名精确匹配，展示目标与首行结果。解析 MCP content 文字和 structuredContent，任务 ok=false 不能标成调用成功。群聊用 message_run_id，私聊使用原请求或运行时间，避免将其他轮次加入当前步骤。
- 对照原型折叠双行与 48 dp 热区，dev-team 真实派发见 tools-fold、tools-steps、tools-fail、tools-success、tools-full。首个调用失败、第二个完成，失败数与最后一次状态单独显示。Gradle 构建和 lintDebug 通过，58 项 JVM、9 项设备测试通过，含长内容折叠及完整复制。

## 定向补充、群控与排队

- F22–F25。Dashboard src/app/api/matrix/rooms/[roomId]/send/route.ts:38–48、:89 用独立的 PUT /_matrix/client/v3/rooms/{id}/send/com.agentteams.group_control/agentteams_group_{32位事务ID}。version、action、targets 在事件内容顶层。Controller 仓库 shared/lib/runtime_control.py:12–48 和 group_matrix.py:123–145 按事件类型、目标与运行号处理。修正 Android 之前错发到 m.room.message 的路径，私聊 com.agentteams.control 保持原协议。
- 只展示 steer，stop 不产生聊天气泡。按 Dashboard message-read-status.ts 校验 request_event_id、run_id、发送人和 accepted，排除撤回与其他 Agent 回执。普通 session_receipt 的 received 仅说明投递，不等于 read。
- main-dev 的平台助手在本次私聊队列测试返回 NativeAdmissionBlocked，见 queue-start。Codex admission.py:71–75 要求核验之前的写入结果。未调整服务端、未清理运行状态。两人 dev-team Leader 会话实际使用 group_steer 和 group_stop。见 gsteer-start、gsteer-both、gsteer-observe、gsteer-queue2、gsteer-finish，原轮回复 STEER2_OK。依据 Dashboard chat-message-queue.ts 的 lastReleasedRunId，每次 completed 只释放一条，同一目标两轮结束后分别 29 ms 和 18 ms 录得 Q1、Q2 的请求，两个回复均有终稿。
- gstop-queued、gstop-failed、gstop-done、gstop-retry 和 gstop-end。断网立即发送失败，重连后停止，不重复派发，点击重试只写入一条请求并得到 RETRY_OK。
- main-dev dev-team 团队群只有原管理员与四个 Agent。gctrl-select、gctrl-supp、gctrl-sent、gctrl-terminal、gctrl-ok，选择 tester 后核对实际 targets 及 accepted，终稿 GROUP_OK。再次验证 gctrl-targets、gctrl-no-control、gctrl-back、gctrl-stopping、gctrl-stopped，停止请求 708 ms 后收到 tester 的同运行控制确认，793 ms 后有 stopped 执行事件。没有控制其他 Agent。
- Gradle :core:test 62 个用例、lintDebug、Debug 和 AndroidTest 构建成功。

## 回执异常、队列和跨端文件

- Android 15 API 35。00:49 本地 main-dev Controller 98d433d68ffd、Dashboard 51b379d29ccd、Manager 和 dev-team tester 使用 Codex Harness 6ec0ccc95577。此处为观察时镜像前缀，并行会话曾更新部署。
- F23，共享协议差异。qimage-steer、qimage-sent 记录定向图片补充。发出一个 com.agentteams.group_control，含 m.image、mxc、29,553 B、配文和 tester 目标。实际回复 PHOTO_OK，org.agentteams.run.supplement_event_id 对应请求，随后同一请求的 com.agentteams.group_control_ack 返回 rejected、run_ended。见 main-dev codex-harness/src/agentteams_codex/bridge.py:687–698、1406–1418、1705–1711。该实现以 saved_message 检查持久化，终态仍在 pending 的控制会发拒绝回执。未确定这次未确认的底层原因。Android 在原气泡显示拒绝并提示核对回复，不自动重发，见 native-ack-fixed。停止后全部同 Agent 同 run 预览停止输出，仅在关联终态显示已停止，见 native-end-fixed。
- F24，qimage-isolate、qimage-restored 分别为其他房间和返回群聊。测试队列的“Remove item 01”在点击移除前遇到 completed 而实际发出。立即停止该轮并核对 Matrix 工具，仅两次 ls -la 目录查看，未发现删除写入，dev-team 原六条任务保留。随后改用无副作用的答复测试，见 safe-q-before、safe-q-after，点击移除后等待实际 completed，服务端历史中无 QATEST42 请求。
- F43、F50，只读查看 iOS 工作区 ios/build/current/team-preview.png，确认 dev-team 中同一张 Android-Avatar-1212.png。macOS 315a7f1 的 macos/ACCEPTANCE.md 记录个人区 Android PNG 预览，未重跑 macOS。iOS 阶段 3 saved.png 的 draft-pr-body.md 在 Android 本人文件根目录重新打开。见 cross-mobile-files、cross-mobile-preview，与 Controller 原文一致，2759 B，SHA-256 为 4699cd93835a9ea45cf50e1dd50b6fcc998a4f341100263bf2f63d8b0af972ec。
- native-release-check 为 Debug 构建。Gradle、64 项 JVM、9 项设备测试通过。lintDebug 0 错误、3 警告。

## 看板与事件回归

- F33–F38，对照 Dashboard task-hierarchy.ts、tasks-section.tsx:672–682、task-event-timeline.tsx，按团队和项目归并子任务，只对仍可见的同作用域主任务归并，搜索也检查节点。board-live 中 21 条索引展示 4 个主任务，board-run、board-worker、board-grouped、board-tabback 验证 Run ID 和执行人、项目、入口状态保留。独立任务的 Dashboard Run ID 即 task_id。
- main-dev GET /api/v1/tasks/{id}/meta?team=dev-team，根 history 3 条，created_at 补齐一次创建，五个执行节点各有 5 条历史，合计 29 条。board-main、board-timeline29、board-child、board-kept、board-kept-search，时间与顺序核对通过。Trace 重试仍为 503，见 board-trace503。在缺少任务元数据时不推测耗时。
- F38、F50，task_origin.room_id 与当前任务来源一致时才使用 event_id。房间中该事件前面有 433 条较新原始事件，普通翻页仍为 50 条，定向查找每次拉 100 条以覆盖更多群回执。原先需要点重试，复查直接高亮 13:31 对应文字，见 board-direct。只读查看 iOS 工作区 ios/build/current/events.png、graph-selected.png 和 origin-highlight.png，#185 的来源、5/5、29 条及末条时间 14:01:01 相符。未操作其他客户端的应用。
- board-final 构建通过。67 项 JVM、9 项 Android 设备测试通过，lintDebug 0 错误、3 警告。构建产物不含登录信息。真实截图仅本机保存。

## 成员头像和真实定时提醒

- F13，在「我的团队 → dev-team → 成员与角色」核对管理员、Leader 和三位 Worker 的头像与名称，和房间头像、定向菜单、看板一致。普通成员单独标注，无普通成员时隐藏空标题。roles-light、roles-dark 为 API 35 上的实际截图，系统深色设置已恢复。
- F11、F32，12 月 13 日 01:00:03（本地时间）收到 Manager 定时提醒，见 notify-badge、notify-list、notify-live、notify-read、notify-cleared、notify-after-restart。消息 origin_server_ts 为 1797094803320，Controller 的 lastMessageId 与 Matrix /sync 中该房间 m.fully_read 的 event_id 一致。与会话未读、@ 提醒分开展示。
- 对照 Controller assistant_handler.go:94–146，dev-team 设置读取得到启用、10800 秒。将分钟文本 180.0 补为等值的 180.00，点击保存，在 PUT 成功后 GET 回读为 180.0。独立再次读取 context，操作前后规范化 JSON 的 SHA-256 前缀同为 141fcc3b6979。见 rr-current、rr-unchanged、rr-completed。实际启停和改频会影响共享用户，本轮没有更改。
- team-roles 构建及 AndroidTest APK 成功，67 项 JVM、10 项设备测试通过，lintDebug 0 错误、3 警告。

## Dashboard 头像与文件区重连

- F13、F40、F48，本地 main-dev 在走查期间更换 Dashboard（local-20261213010727）。Dashboard src/lib/dashboard-session.ts:230–245 需要 Cookie 对应的服务器会话仍在，src/app/api/agentteams/avatars/[kind]/[name]/route.ts 的 GET 需要 Dashboard 身份。原有 Matrix 同步仍正常，旧团队文件请求返回 401，见 search-dev-root。此时旧版头像回退到公开预设，roles-light、roles-dark 是预设图。修复后仅在对应 Dashboard 会话失效时提示重连，403 保留权限错误，不记录密码。实测先通过「我的文件」重新连接，后遇到服务重新部署，从头像进入账号页重新连接。见 fs-dev、fs-reconnected、fs-account-recover、fs-account-online。
- auth-avatars、auth-dark 和 auth-members 是已连接时实际账号头像，auth-test-run、auth-targets 是同一 dev-team 的本人消息、Agent 消息与提及菜单。当前账号显示粉色背景的人物头像。头像按完整账号和 Dashboard 会话隔离，未连接或连接过期时使用部署的公开预设。未更改服务器头像。
- F40，对照 Dashboard src/lib/files-search.ts、src/app/api/agentteams/collaboration-files/route.ts:83–123，Controller human_files_handler.go:973–1032。个人递归搜索首批限 1000 条，按服务端 nextKey 继续，目录由各文件的相对路径推导。团队接口只返回直接子项，按 prefix 逐层遍历，每批请求最多 8 个目录，用户点击后继续。搜索同时保留全路径，展示最多 200 条，尚未读完时显示继续搜索。单测验证重复前缀、非法路径、游标停滞和拒绝访问。
- fs-my-search、fs-my-grid 从个人根目录按 avatar 找到两个不同路径条目。fs-auth-results、fs-dev-image、fs-dev-return 从团队根目录找到「聊天附件」中的 29,553 字节 PNG 并原位返回。fs-folder1、fs-folder2、fs-restored 在 dev-team 与 agentteams-team 之间切换并恢复单独路径。服务返回的团队顺序曾随刷新变化，文件页按团队名固定排序。
- account-final 通过 Gradle Debug、AndroidTest 构建及 71 项 JVM 测试、11 项设备测试。lintDebug 为 0 错误、3 警告。账号弹窗保持展开，避免收起键盘后重连按钮处于屏幕外。auth-latest-home、auth-latest-account、auth-roles-final 为最终安装包在模拟器冷启动后截图。重新连接已通过前一构建实际验证，最终构建对密码清除及重连按钮有设备测试。

## F29 设备端中文转写

- 复查 Android 15 API 35 没有系统 RecognitionService。参考 Dashboard 89eda67 docs/voice-input.md、scripts/prepare-speech-assets.mjs、src/components/dashboard/sections/chat/speech.worker.ts、Transformers.js WhisperFeatureExtractor 及本地 main-dev Dashboard 实际模型输入输出。沿用其 ff41770 量化模型和 16 kHz 单声道输入。Android 优先系统端侧识别，后备使用 AudioRecord、JTransforms 和 ONNX Runtime Android，首次缺缓存时仅从对应 Dashboard GET 约 43 MB 只读模型资源。核对模拟器缓存四个 SHA-256 均与源码内固定值一致。通用 Debug APK 同时带多种 ABI 的原生库，本次大小约 109 MiB。
- 旧实例以 -no-audio 启动只能录到静音。只读启动包含虚拟音频的第二台模拟器并确认宿主机真实麦克风关闭。使用 macOS Tingting 合成「你好，请帮我查看今天的任务」，通过模拟器官方 EmulatorController.injectAudio 送入虚拟麦克风。真实 App 录音和设备推理，未注入识别文本，未使用付费服务。voice-new-perm、voice-mic2、voice-proc2、voice-proc3、voice-real 记录首次授权、计时、下载、本地转写及在 QA 后追加正确中文。原有拒绝权限截图见阶段 2。
- voice-edit、voice-repeat、voice-kept 验证编辑后再次录制并取消，草稿保留。voice-offline-draft 记录一次静音失败和输入器提示。再次进入飞行模式重试，voice-offline-rec、voice-offline-result 显示离线转写再次追加；v-cancel-late 记录联网后取消，草稿未再变化。已恢复网络。真人拾音、方言和嘈杂环境识别质量、系统自带端侧引擎待真机补测。
- whisper-v2 通过 Gradle Debug、AndroidTest 构建，74 项 JVM 和 11 项设备测试通过。lintDebug 0 错误、3 警告。新单测对照 Dashboard 440 Hz 特征值、60 秒分段无丢失和错误模型校验拒绝。

## 附件重试、保存与依赖拓扑回归

- F30 对照 Dashboard 89eda67 的 sections/chat/hooks/useFileUpload.ts 与 ChatRoom.tsx 580–624 行，先上传再发房间事件。Android 的附件草稿在同一登录会话和房间内保留上传结果。PUT 失败时重试复用 mxc 和事务，上传本身失败时重新上传，编辑后解除失败状态。单测覆盖以上两类错误、跨房间及重新登录隔离。
- API 35 辅助模拟器用系统文件应用复制 29553 字节的 Dashboard 头像 PNG，粘贴、预览并加配文。飞行模式发送失败，恢复网络后由用户手动重试。GET /_matrix/client/v3/rooms/{room}/messages?dir=b&limit=100 返回唯一匹配事件，类型 m.image，文件名 Paste-avatar.png，配文及 m.mentions 中的 Manager 身份正确，Manager 回复 PASTE_OK。见 clip-system 至 clip-reply。已添加拖入单个 content URI 的入口，分屏跨应用拖入待补测。
- F43 主模拟器从历史保存至个人文件和 dev-team。个人区文件名为 f8c110d32e4759fe-Paste-avatar.png，团队区从 Dashboard src/app/api/agentteams/collaboration-files/route.ts 128–152 行对应 POST 响应读取 key，实际为 聊天附件/c28e84a5-a4b7-4472-8ba0-6242192987bc-Paste-avatar.png。首次团队操作 Dashboard 登录过期，重新连接后成功，Matrix 会话保持。分别从聊天打开已保存的远端文件。原始图片、个人区 GET 和团队区通过系统文件选择器导出的副本 SHA-256 均为 8a086201e7bb454d462ef90bc8e063728c00a5772c1453db549f9e6749665fc7。见 save-latest 至 save-exported。
- F36 辅助模拟器通过 EmulatorController.sendTouch 双触点执行放大、平移和缩小，在 #1853 的 6/6 依赖图中选中 exec-f640b2c7c 开头的汇合节点，五个上游与 GET /api/v1/tasks 对应。另选有 36 项产物的 exec-6f14169d 节点，预览 evidence/baseline-e5b4cc00/AC8_repo_regression_pytest.txt。见 top-board 至 top-node-file。F37 再查 GET /api/v1/tasks/task-d2bc264e2947e6e624cd29efb54426bc/traces?team=dev-team 仍为 503。
- 辅助模拟器使用 upload-retry 构建，走查后退出账号并关闭。主模拟器保留 file-reopen 安装包，Gradle Debug 和 AndroidTest 构建通过，77 项 JVM、11 项设备测试通过。lintDebug 为 0 错误、3 警告。

## F21、F35、F39 任务进度与产物归属

- 核对 Dashboard 89eda67 src/lib/task-hierarchy.ts、src/hooks/use-projects.ts 377 行及 RoomTasksPanel.tsx，Controller main_task_list.go 79–133 行和 task_meta_commit.go 711–718 行。优先使用直接父任务构建层级，Trace 仍使用主任务 ID。按团队、项目隔离，跳过重复、循环和无权限记录。当前步骤优先展示运行中和待处理的节点，未开始节点必须满足前置依赖。只从任务状态计数。索引 complete 为 false 时隐藏比例和进度条。GET /api/v1/tasks 实际为 complete=true，4 主任务、17 执行节点，全部 completed。
- progress-board、progress-overview 显示 #1853 的 6/6 进度，主任务结果可预览。产物列表已从原先的路径首字母和截断路径调整为类型图标、文件名、所属任务、目录、字节大小。artifacts-all 至 artifacts-root 实测团队和类型筛选、活动及名称排序、面包屑、查看和返回。exec-6f14169d 有 36 份产物，按名称排列后 AC8_repo_regression_pytest.txt 分别位于 evidence/baseline-e5b4cc00 和 evidence/head-57131a44。点开第二份显示 136 passed in 1.38s，返回高亮第二份。契约测试验证 GET files 保留完整 name、team、artifactId 和 version。
- task-progress Gradle 构建成功，80 项 JVM、13 项设备测试通过，lintDebug 0 错误、3 警告。新增设备测试覆盖隐藏不完整分母及文件选中语义。未伪造活动中任务或修改共享环境的任务状态。

## F14、F31 报告附件和任务负责人头像

- Dashboard 89eda67 src/lib/chat-ir/assemble.ts 41–43、171–181、316–336、527–537 和 690–699 行按 Matrix 目标事件归并文件，无匹配时单独显示。Controller e5b4cc00 internal/server/task_artifact_projection.go 56–63、97–122 行投递 m.file、m.relates_to 和 org.agentteams.task_artifact。Android 仅合并同发送人的关联，保留原文件事件与修订定位，文件投递重复时按 mxc 和文件名合并。任务必须在当前可见列表中按 taskId 和来源或协作房间唯一匹配，缺失时可单独预览文件。
- 真实 GET /_matrix/client/v3/rooms/{room}/messages 返回 Leader 发出的 testing.md 与 analysis.md，rel_type 均为 com.agentteams.attachment，父事件相同。progress-assistant 是修改前，delivery-after 至 delivery-analysis-node 是 report-compact 实测，点击文件打开，菜单进入对应 exec-6f14169d 和 exec-f274e95c，返回原消息。delivery-final 是 owner-avatars 冷启动后的同一报告。这里是普通验收报告及文件，不能替代结构化 review.report 的验收。
- GET /api/v1/teams 返回 workerMembers 和 leaderName，GET /api/v1/tasks 的节点 assigned_to 实际为短名。只有任务 team_id 与团队 name 精确匹配且成员类型明确，才会为短名查找头像。完整 Matrix ID 沿用原匹配，不按短名跨域回退。delivery-avatars 和 owner-avatars-list 对比相同任务列表，测试、开发、审查及 Leader 头像均可见。
- owner-avatars 通过 Gradle 构建、83 项 JVM 和 13 项设备测试。lintDebug 为 0 错误、3 警告。检查报告预览时发现 Markdown 表格仍显示竖线，需继续对照 Dashboard 的 remark-gfm 渲染。

## F41、F49 真实报告中的表格

- 对照 Dashboard src/components/dashboard/sections/chat/attachment-preview.tsx 和 markdown-message.tsx 的 remark-gfm，新增与 Markwon core 同版本的 ext-tables。保留正文和表格顺序，遇到单行超过八个竖线的宽表不启用网格。表格绘制使用替换字符，提供含原始单元格的读屏描述，切换为纯文本时清除。
- main-dev 的 testing.md 与 analysis.md 原先在 delivery-test、delivery-analysis 中显示为连在一起的文字。table-testing、table-source、table-analysis、table-night、table-dark-analysis、table-dark-testing 对照修正后的浅色、源码与深色模式。owner-avatars-dark 为相同任务负责人在深色列表的表现，检查后恢复系统浅色。
- markdown-files 在线 Gradle 构建成功。83 项 JVM、14 项设备测试通过，设备测试新增两行表格、读屏文本更新和宽表退化。lintDebug 0 错误、9 警告，含 6 项联网检查产生的依赖更新提示、Debug 明文连接、allowBackup 与 createBitmap 建议，未抑制警告。

## F16、F19、F20、F28 执行状态和消息顺序

- Dashboard src/lib/direct-execution.ts 与 group-execution.ts 校验成员、身份、能力及运行 ID。main-dev 的 codex-harness/src/agentteams_codex/bridge.py 701–726、851–860、1515–1526、1586–1627 行显示私聊控制、审批、问题和回执的不同结构。运行期间未决卡片区分等待答复、等待审批和等待回执，用户提交不会推断任务完成。按发送人、运行和请求身份核实回执，保留起始时间，过期后重新计算。群聊缺少明确消息运行关联时不推断等待状态。API 35 设备测试覆盖同一卡片中已完成工具与整轮状态独立、超时不丢展开。真实运行时仍未触发人工审批。
- F19 对照 tool_progress.py 146、312 行及 GET /_matrix/client/v3/rooms/{room}/messages?dir=b&limit=450。选取 00:10:37 至 00:13:43 的真实私聊，消解 m.replace 后将 Matrix 可见摘要的 SHA-256 前 12 位与 uiautomator 展开后逐项对照。顺序为 6c6d2ea54583、229 ms、10bb76f54971、连续四次 1 ms、1661 ms、8c13ac46028b、4 ms、最终正文。折叠计数 7 次调用、0 次失败。截图 run-history-earlier，展开内容及终端命令仅作本地核对，记录只保留哈希及耗时。
- F20 点击 #185 来源会话的派发卡进入对应任务，验证 dev-team-leader、状态及进度，打开协作房间后两级返回到同一条原消息。另有已删除任务显示任务已删除或暂不可访问。见 dispatch-search、dispatch-origin、dispatch-linked、dispatch-room 和 dispatch-return。
- run-status 通过构建、85 项 JVM 和 15 项设备测试，lintDebug 0 错误、9 警告。修正一次测试选择器重名，确保展开时同时检查工具行与摘要行。

## F12、F13、F50 消息菜单和跨端核对

- 在 API 35 的 #185 来源群里长按普通本人消息显示复制、话题、引用、编辑和撤回。发现结构化正文未触发菜单，补齐 Markwon 的长按行为后，长按 Leader 正文只显示复制、话题和引用，点击话题后回到原位置。引用条只显示正文，省略指向任务的内部链接。未提交新答复。见 dispatch-owner-menu、menu-start 至 menu-peer-return、menu-final、menu-quoted。编辑风险沿用前文 F12 的协议记录，未调整共享客户端约定。
- #1853 两份报告关联的文件在会话文件入口仍可访问，点 testing.md 定位回原报告，文件在父事件下按序展示。关联任务行与产物、看板使用同样的负责人头像及短名称，见 report-position 和 context-owners。
- 02:05 本地 main-dev 的 Controller 为 98d433d68ffd，Manager 为 Codex Harness local-20261213011012，Dashboard local-20261213011936。Android 15 API 35 实测 Team Admin 账号。对照 iOS d0a8525 的 ios/Delivery.md，iPhone 17 Pro 模拟器 iOS 26.3.1 中的 #1853 验证节点包含 36 项产物。同一节点的两个 go-overlay.json 在 Android 分别显示 412 字节（evidence/baseline-e5b4cc00）和 415 字节（evidence/head-57131a44）。GET files 带任务、团队、完整路径、产物 ID 及版本返回的 SHA-256 分别为 c0286cc83ebcb1f40c0749c3873d77795835fd50e70b1e4335acf3a6425893f3 和 53065199fc48f7d2cbd97e6d8f4bbb3f73b5fe7bce72440066ee17fd7bb3eea7，均等于该文件的 version。见 cross-json 至 cross-return。
- 另核对 macOS 7152f23 的 macos/ACCEPTANCE.md。macOS 27.2.1 上用 Mac 315a7f1、iOS 7102745、Android f0c5fae 核心库同会话对照，19 个房间、199 条合并修订后的消息、21 条任务、4 个个人文件的 SHA-256 一致。数值来自当时同一批样本。三端界面同时运行及各端多角色验证仍待联合验收。本次只读另外两个分支的已有记录。
- 最终 context-avatars 安装到 Android 15，进入 agentteams-team 助手，展开会话上下文并从 testing.md 定位成功。见 context-owners、context-report 和 context-home。Gradle Debug、AndroidTest 构建通过，85 项 JVM 和 16 项设备测试通过，lintDebug 0 错误、9 警告。

## F41、F42 文件加载、下载和预览窗口

- 12 月 13 日 Android 15 API 35、main-dev 管理员。对照 Dashboard 89eda67 的 src/lib/files-model.ts、preview-limit.ts、document-preview.ts、sections/files/file-detail.tsx 和 Controller e5b4cc00 的 human_files_handler.go。文件区普通文件预览 1 MiB，任务普通文件 5 MiB，PDF、PPT、PPTX 50 MiB。读取附件和原件独立处理。只有流式下载 GET 在收到响应头之前允许传输层重试，已写入部分内容时不拼接重放。
- 个人文件 1,380,000 字节文本超过预览上限，第一次导出连接中断留有零字节文件。改为失败时清理本次系统新建的文档，无法清理时提示。实测打开系统保存页后切飞行模式，失败返回且下载目录无残件，联网重试成功。SHA-256 与上传前一致，49ad0782e09d924123d3ab35d23efa2de68d7a3a31b57b06dfbec5e708151959。另测 138 字节 ZIP 不支持、404、重试、选中回显。见 f42-list 至 f42-open-normal。403 设备测试确认仅可返回。
- Dashboard 验收样本 legacy.ppt 为 15,360 字节 OLE 旧格式，另用 LibreOffice 转出 27,826 字节 PDF 作对照。通过个人文件打开，两页标题与正文一致，翻页、放大和适配正常。与 PDF 比，旧版 PPT 在共享解析器中正文字号偏小、项目符号丢失，保留原件下载。31 字节损坏文件显示失败和下载入口。见 f41-legacy 至 f41-clean。以上五个 AndroidQA 临时样本均复核原始字节后移到个人回收站，根列表恢复四项，未清空回收站。
- 02:20 打开 #1853 的 probe_legacy_deadline.py 时出现一次 5006 ms 焦点分发超时。主线程在 Dialog.dismiss 等待 RenderProxy.destroy，模拟器渲染线程在 dequeueBuffer。旧包窗口标识测试失败。加载、重试、预览改为更新同一窗口。file-window 修复包同一测试通过，四份真实 Python 和 Shell 产物连续打开返回共九次，截图 window-code、window-return、window-case0 至 7、window-end。无新增 data_app_anr，仍需关注长期运行。
- file-window 的 :core:test、:app:lintDebug、:app:assembleDebug 和 :app:assembleDebugAndroidTest 成功。88 项 JVM 测试，19 项设备测试，lint 0 错误 9 警告。

## F23 补充的拒绝回执和草稿恢复

- 12 月 13 日约 02:29，用 Android 15 API 35 从 dev-team 历史重查 com.agentteams.group_control。原请求、目标 Agent、控制 run_id、回执 request_event_id 对应，status 为 rejected，reason 为 run_ended。目标 Agent 发出的回复同时通过 m.in_reply_to 和 org.agentteams.run.supplement_event_id 指向原请求，显示 READY 和 PHOTO_OK。消息 run_id 采用 codex:message: 前缀，不能与控制 run_id 混用。对照 Dashboard 89eda67 的 group-execution.ts、chat-ir/assemble.ts 和 ChatRoom.tsx，保留原始协议与回执。
- sup-history 至 sup-response 记录同时提示拒绝和已有回复、恢复 @dev-team-tester、配文及 29,553 字节图片、保护另一份草稿和查看回复。只恢复本人单目标且仍在房间的请求，不自动发送。复查最近 150 条原始事件，包含 PHOTO_OK 的本人补充仍为 1 条，普通消息为 0 条。未发送测试副本。
- 上传后重新读取登录会话、房间写入状态及运行能力，失效时不下发控制。契约测试使运行在 100% 上传进度时结束，确认只产生媒体上传。显式下一次发送复用同账号同房间的 MXC。该时序未在真实 Harness 复现。supplement 构建和 lint 成功，90 项 JVM、19 项设备测试通过，0 错误 9 警告。

## F14、F18、F26–F28 历史审批和跨端引用

- 12 月 13 日 02:30 至 02:36，main-dev、Android 15 API 35。只读核对两个房间的 Codex MCP 工具审批历史。审批表单和参数来自 org.agentteams.approval，真实 parameters 为 JSON 字符串。对照本机 codex-harness/src/agentteams_codex/bridge.py 1607–1625，只在已知 Agent 的结构化审批与原始英文模板完全匹配时，卡片使用其中的请求说明并省去重复的命令指引。保留非模板正文。对照 Dashboard 89eda67 confirmation-card.tsx 读取目录，另展示实际 MCP 服务和仓库范围。参数面板可独立滚动，回执与操作互斥。
- 对照 Dashboard 89eda67 的 src/lib/hitl-inbox.ts 393–413、pending-request.tsx 49、useOutboundMessages.ts 193。四次实际同账号答复仅通过 m.reference 引用原卡。以前仅处理 m.in_reply_to，会在其他设备答复后、正式回执前继续提供审批操作。问答和审批现在优先读取明确回复，其次读取 m.reference，不用 m.thread 根推断答复。发送仍按 integration.md 使用 m.in_reply_to。未改变服务端协议或其他端。
- 用本次 core.jar 在内存中按序回放两个真实房间的 3 条与 9 条事件。两间房分别识别 1 次与 3 次正式回执前的已提交状态，全部与原 Agent 的 approved 对应。重复输入仍为 3 和 9 条。未操作历史审批，未触发新的工具调用。该结果不覆盖多人抢答或实时执行恢复。
- 历史搜索见 approval-sync-seek，定位到第 56 个偏移处的 #1853 请求 0。与 /messages 的原始顺序核对，工具起始先于请求、本人答复、Agent 回执，工具结果通过 m.replace 回填，后续文本单独展示。对比 appr-full 与 approval-order，审批占用更少空间，状态与标题并排。approval-detail、approval-scrolled、approval-tool、approval-offline、approval-online、approval-sync-history 验证长参数、1700 ms 结果、飞行模式恢复和新包冷启动定位，没有出现第二份卡片。
- approval-sync 构建通过。91 项 JVM、20 项设备测试通过。lint 0 错误 9 警告。

## F10、F16–F18 定位具体调用和回执摘要

- 12 月 13 日 02:38–02:47，main-dev Android 15 API 35。对照 Dashboard 89eda67 的 views/toolcalls/index.tsx、tool-call-card.tsx、task-tool.ts 和本机 Codex tool_progress.py。GitHub MCP 以带团队名的工具命名空间返回。按已观察到的动作区分读文件、列根目录、写文件、批量写入、搜索代码和搜索拉取请求，其余外部工具继续保留原名。TeamHarness 只按明确回执提示待验收、交接、验收通过、退回和返工。工具完成不更新任务状态。
- 从 19 个已加入房间各取最近最多 500 条原始事件，用本次 core.jar 在内存核对 320 份带终态的工具块快照，288 份完成、32 份失败，312 份有摘要，58 份标注服务端截断。统计包含修订，不是去重调用数。只保留聚合统计 tools-replay.txt。tool-multi-top 中 6 次调用有 1 次参数错误，另见 10 份产物、1341 ms 文件读取和搜索结果。tool-dir-detail 对照路径为点的目录请求。located-push 显示真实 3271 ms 批量写入回执中的分支，未执行新的仓库写入。
- 搜索原先只能定位整组，展开后反向布局可能把操作行推出视口。按原始事件匹配 tool_call_id，只自动展开命中组并短暂高亮目标行。手动展开时保持标题可见，收起和展开均有读屏状态。对比 tool-code 与 located-code，8 次调用中直接定位到耗时 1086 ms 的 search_code，0 条结果仍提示 incomplete_results。located-held、located-more 及 located-expanded 验证高亮消失、展开参数及组标题位置。
- 先新增两个失败的分类和回执测试，再修复。tool-locate 构建和 lint 成功，93 项 JVM、22 项设备测试通过，0 错误 9 警告。设备测试含 24 步反向长列表与运行中步骤展开。读屏服务尚未实际运行。

## F01 路径前缀与错误定位

- 12 月 13 日 02:48–02:55，Android 15 API 35。新增测试在旧实现中复现 OkHttp 将缺少双斜线的 https:example.com 解释为可连接地址。改为明确校验 HTTP 或 HTTPS 的协议头和主机，拒绝反斜线和内嵌控制字符，保留 IPv6、端口及多段前缀。TLS 握手异常定位到对应服务地址。
- 单独启动仅监听回环的 Nginx，将 /im/ 下的 Matrix、/at 下的 Controller 和 Dashboard 转发给现有 main-dev 18080。未改动部署。prefix-rejected 为独立 HTTPS 端口的自签证书负例，未安装证书或关闭证书校验。prefix-credentials 为测试登录被拒绝。prefix-controller 对应 Matrix 登录 200，错误前缀 /at/missing/api/v1/me 返回 404，紧接着客户端注销本次会话 200。prefix-corrected 至 prefix-linked 为修正后的真实服务登录及 Dashboard 关联。
- prefix-cold 至 prefix-avatar 为冷启动后访问助手、看板和 dev-team 的聊天附件，文件名含 0c2c34bd 开头的 UUID，PNG 为 29,553 字节。prefix-results.txt 只记录选定的请求方法、路径和状态。结束时主动中断的长轮询在代理处为 499。Dashboard 和 Matrix 注销均为 200。已关闭临时代理并移除私钥和临时证书，prefix-network 为关停后的连接失败提示，prefix-restored 与 prefix-home 为恢复直连及 Dashboard 重新登录后的状态。成功链路使用 Debug 的本地 HTTP，未验证真实可信 HTTPS 部署。
- login-path 构建及 lint 成功，94 项 JVM 和 22 项设备测试通过，0 错误 9 警告。

## F08、F23、F24、F48 失败补充和网络切换

- 对照 Dashboard 89eda67 的 useOutboundMessages.ts 138–142、166–193。重试保留原事务、收件人、运行控制、引用、线程、编辑目标与附件。原运行已终止或能力变化时禁用旧重试，必须主动改为新草稿或编辑，不能通过排队隐式重发。同一份附件上传完成后也要确认同步已恢复。
- 12 月 13 日 02:57–03:06，Android 15 API 35，main-dev 平台助手。仅本人和 Manager 的私聊中执行一次 sleep 35，实测 34,983 ms。飞行模式下发送 OFFLINEQA 补充失败。恢复联网并收到 ROUTEQA 终稿后，点禁用的重试无效，点改为新草稿后恢复编辑，服务端未出现 OFFLINEQA。见 retry-running、retry-offline、retry-blocked、retry-blocked-tap 和 retry-as-new。初次重连时工具状态更新有延迟，现有证据不能确定延迟原因。
- 发现前台重启同步与队列订阅并发，可能根据旧运行状态出队。改为首次成功应用增量后才自动出队、恢复失败重试。默认网络切换时清理空闲连接，保留正在传输的请求。契约测试核对新连接、原 since 和 timeout=0。未对写请求启用自动重试。
- 第二次走查见 retry-sync-failed 到 retry-sync-active。离线失败时重试禁用，联网启用。第一次点重试后很快再次断网，仍保留草稿，服务端未收到。恢复 Wi-Fi 后手动重试，确认收到请求，再次断网。服务端收到本人请求共 1 条，22 秒后产生预览、终稿与 completed。确认服务端完成后关闭飞行模式，按 adb 命令发起时刻计时，retry-t1 仍显示之前的状态，retry-t3 有且仅有一条 SYNCQA 回复，retry-t6 和 retry-t9 保持一条。截图为抽样，未测得精确首帧耗时。
- retry-final 冷启动再次检查仅一条回复。Gradle 构建及 lint 成功，96 项 JVM、22 项设备测试通过，0 错误 9 警告。

## F49 无障碍语义、键盘和对比度

- 12 月 13 日 03:08–03:20，Android 15 API 35、main-dev、Codex。对应设计规范第 147–148、163 行。先在原包复现团队分组和文件名缺少标题语义。补充登录、导航、会话名、任务和文件标题，消息按条分组，合并发送人与时间。头像占位字与旁边姓名不重复朗读，未读数使用状态描述，错误提示采用非打断式播报。新增测试检查 Compose 语义。本机 AOSP 镜像没有 TalkBack 和 TTS，未验证实际语音和朗读顺序。
- 1080 × 2400 设备调整到 540 dpi、宽 320dp、1.3 倍字、深色并关闭三项动画。Tab 从待我处理到平台助手，Enter 打开，继续到输入框。原先两次 Tab 插入两个制表符，紧凑按钮获得焦点后没有明显提示。修复后输入 QA，连续两次 Tab 后焦点在发送，Shift+Tab 两次回到输入框，原值仍为 QA。删除后再反向切到附件，没有发送。见 a11y-focus 至 a11y-prev-file，另见 a11y-sort-before、a11y-sort-after。
- 键盘选中 #1853，进入拓扑、替代列表、实现修复节点、节点产物、43,155 字节的 development.md，系统返回仍选中原文件。对照 contrast-md，快速连续 10 次 Tab 后末项曾在视口下方，原坐标 y=2301–2319 且无可见文字。现在焦点稳定到下一帧后将文件行滚入视口。access-md 与 access-back 均为 y=2062–2238，文件名、归属与大小完整。简化测试在旧包也能通过，真实路径复测见 access-1853 至 access-back。
- 按同一位置截图取色，深色下报告链接对比度 3.64 → 9.89，任务拓扑已完成状态 3.17 → 7.41。对照 a11y-preview、contrast-preview、a11y-graph 和 contrast-graph，取色记录在 contrast-samples.txt。按主题统一 Markdown 链接、任务状态和 Trace 文字颜色，Trace 仍未取得真实部署数据。原包深色待处理对比度测试为 3.43，新包测试检查各状态在纯色和 12% 着色表面上均至少 4.5。已恢复 420 dpi、1.0 倍字、浅色和原动画设置，飞行模式关闭。
- access-final 构建与 lint 成功，96 项 JVM、25 项设备测试通过，0 错误、9 警告。深色对比度单独在 contrast 包测试，浅色在最终包全量测试。恢复后重新通过真实服务打开助手、团队和 dev-team 成员头像，见 access-home、access-teams、access-team、access-members。

## F20、F21、F35–F37、F40 任务动态与返工历史

- 12 月 13 日 03:24–03:45，Android 15 API 35，main-dev、dev-team、Codex。通过 Android 的 Leader 私聊创建两组临时任务。对照手机稿与原型，概要先显示负责人、用时、完成数与下一步，点击阻塞节点先看到原因，拓扑颜色与文字同时区分状态。看板当前步骤可能因长标题截断，详情可见全称。
- 第一组 MissingInput 的执行节点 03:25:18 接单、03:25:38 提交、03:25:59 验收为阻塞。主任务仍在进行，0/1，不能把 Agent 一轮结束算为任务结束。见 mi-created、mi-review、review-active、review-timer、review-events、review-reason、review-source。任务卡在列表同步前原先误报删除，改为区分明确删除和暂不可访问。新派发卡和已知 Agent 的 task_assigned、task_submitted 增量触发刷新。依据 Dashboard assistant-task-notes.ts、Controller task_plan_dispatch.go、task_submit.go 与实际 Matrix 的 org.agentteams.coordination.channel_meta.teamharness_coordination。详情先读到新状态时同步更新标题和下一步。
- 第二组 Revision0331 首次阻塞，补充具体值后新增一次执行。03:35:55 接单、03:37:02 提交 REVISION_NEEDED，此时是待验收。03:37:38 Leader 要求返工，03:38:07 替换节点完成。主任务仍是 1/2，有独立的阻塞节点。见 rev-check、rev-card-status、rev-corrected、rev-2-board、rev-next-review、rev-final-head 和 rev-final-graph。
- GET /api/v1/tasks 只列当前节点，原执行在 GET /api/v1/tasks/{id}/meta?team=dev-team 仍可读。Controller task_replacement.go 第 123–156 行保留 task_attempts 并创建带 revision_of 的节点。修复 rev-latest 的空详情，沿当前索引的 revision_of 读取直接前一版。校验团队、项目、主任务、执行 ID 与状态，历史不加入进度和拓扑，验收意见只关联同一提交。实测 19 条事件，点「要求返工」看原结果、耗时 0:01:07、意见和 5 条事件，返回位置不变。另从新节点概要可打开。见 history-events、history-review、history-attempt、history-return 和 rev-final-complete。未测连续多次返工，Trace 仍受部署限制。
- 两组均从 Android 提交取消原因，取消时间和备注进入时间线。第二组 20 条事件，耗时 0:11:22，已完成节点保留。逐组核验房间及 ID，归档、删除返回 200。两组主任务及所有执行节点含被替换节点的 meta 和 files 均返回 404，原有 21 条任务记录保留。见 review-cancel-event、review-cleared、rev-cancelled、rev-cleared。既有来源会话保留真实历史。

## F26–F28、F49、F50 验收环境复核

- 本地 codex-harness/src/agentteams_codex/task_protocol.py 第 146–166 行列工具时过滤 taskflow、filesync 和 projectflow，plugins/teamharness/mcp/common/task_cli.py 的 _ACTIONS 没有 request_attention。mcp/room/notify.py 和 hitl_answer.py 有提问收发实现，尚未从该部署触发原生提问。Manager 和 dev-team 的审批模式为 allow，未更改策略或伪造提问、审批事件。
- 重新核对 member-invite、qa2-invite 的两个测试身份。Controller 已只剩原 Human，两人均已离开 dev-team，但 Matrix 的 m.room.power_levels.users 保留两个 50 级条目。按临时成员清理范围移除两项，复读其余配置逐项相同，在群 5 人不变。未修改服务端实现或共享协议。
- 首轮设备测试 24/25。单独断言确认触摸模式下第一项未获得键盘焦点，测试显式进入 Keyboard 模式，先断言首项焦点，保留连续 10 次 Tab、末项焦点与可见性检查。task-verified 构建通过，102 项 JVM、25 项设备测试通过，lint 0 错误 9 警告。与 history-attempt 实测包的 SHA-256 一致。

## F03、F12、F22–F28 房间写权限

- 12 月 13 日 03:47–03:51，Android 15 API 35，main-dev。按 Matrix m.room.power_levels 的 users、users_default、events、events_default 对完整 MXID 和事件类型判定。Dashboard 89eda67 的 src/app/api/matrix/rooms/[roomId]/send/route.ts 第 38–48 行将群控和普通消息分开投递。Android 在发送前、附件上传结束时重新检查相应权限，失去群控权限时不把补充自动改投普通消息。撤回仍限本人消息，另外检查 m.room.redaction。当前账号不能写时不把问答、审批列为可提交项。
- 只在新建的单成员私密房间操作。用临时设备测试入口进入真实房间，手动发送 QA-WRITABLE-0348。第二条输入后，变更该房间本人的级别为 50，普通消息与撤回要求 100。同步后输入区切换为「只读」，长按只保留复制和话题，点击原发送位置无投递。GET messages 只见第一条，退出并忘记房间，joined_rooms 中已无此项。见 power-normal 至 power-still。未改变已有房间。权限恢复、同名不同域、限制群控但允许普通消息、分页与受限同步保留最新权限另有测试。未实测运行中撤销群控或恢复写权限后的草稿。
- 移除临时测试入口后再构建，APK 和实测包的 SHA-256 相同。power-tested 通过 104 项 JVM、26 项设备测试，lint 0 错误 9 警告。重新打开助手、两个团队和 dev-team 的成员与角色，见 power-home、power-teams、power-dev、power-members。

## F07、F14、F15 长会话与流式回归

- 12 月 13 日 03:52–03:59，Android 15 API 35、main-dev，基线 0d9e1b9。先复现已读、完全重复事件导致重建事件表和消息的测试失败。将事件表、修订、撤回、执行和阅读证据索引放进同一份房间时间线，回执及未读数变化共享结果。同 ID 内容变化仍替换，历史、撤回和 Agent 名单变化独立测试。当前房间收到新事件时在后台完成消息合并，不设定时器。
- 通过模拟器直接读取平台助手 5 页各 200 条真实 Matrix 事件，按 ID 序列校验三次一致，合并后 655 条消息。每轮预热 12 次，再用 60 个真实编辑事件分别测一次增量和最后 12 条可见消息的执行与已读计算。测量不含网络、布局、绘制。stream-baseline、stream-index、stream-cached 汇总中各场景校验值相同。1,000 条事件下基线与本次非缓存路径的编辑 P50 从 11.123 降至 5.635 ms，P95 从 14.670 降至 8.727 ms。重复投递 P50 从 11.384 降至 3.225 ms，仅读回执从 1.558 降至 0.004 ms。小样本仅 50 条历史时有些编辑的原事件在页外，不能当作 50 条有效消息。
- 对照 streaming-reply 手机稿，在两个新的单成员私密房间分别跑原版与新版。同一账号另一设备实发原文和 60 次 m.replace，前五次预热，余下 55 次约每 160 ms 更新，文本含 Markdown 和逐步换行。首段、过程与终稿见 stream-before、stream-after。上方输出标志随终稿消失，最终各一条右侧气泡，客户端断言 m.fully_read 与最新修订相同。历史接口均只返回原文和终稿两个消息事件。两个房间 leave 和 forget 均 200，再查 joined_rooms 都已退出。
- gfxinfo 基线 124 帧、P50 17 ms、P95 36 ms、慢 UI 线程 6 次。新版 122 帧、P50 17 ms、P95 24 ms、慢 UI 线程 0 次。卡顿帧比例 62.10% → 51.64%。发送成功到观察到首条已读约 34.7 → 58.0 ms、终稿 28.2 → 32.7 ms，含 20 ms 轮询间隔，不等于首帧时间。单次模拟器数据不能证明稳定流畅，真机未连接。
- 移除临时设备入口后 stream-tested 与实测包 SHA-256 一致，106 项 JVM、26 项设备测试通过，lint 0 错误 9 警告。

## F08、F11、F12、F15 阅读状态

- 12 月 13 日 04:00–04:06，Android 15 API 35，main-dev、Codex。Dashboard 89eda67 src/hooks/use-matrix.ts 第 426、1114 行，rooms/[roomId]/send/route.ts 第 86–114 行及 src/lib/message-read-status.ts。本人消息点击时间或长按「阅读状态」看头像、名称、完整 Matrix ID 和阅读状态，沿用紧凑的 11sp 状态行。只有一人时直接标记，超过一人分别计数。
- Android 从打开会话的 GET /rooms/{roomId}/state 及后续增量记录成员，按完整 ID 生成 com.agentteams.read_audience 版本 1。与网页发送前请求 joined_members 的实现有差别，Android 不增加每次发消息的前置网络请求。未获得完整成员状态或同步空档后暂不附加名单，普通消息的发送不依赖额外查询。仅有延迟入群或离群事件时，名单可能滞后。编辑不重新生成名单，使用根事件的受众及最新修订的回执。旧版无名单的消息保留已有的简要已读状态。
- 对照 use-global-matrix-sync.ts 第 228–261 行，按话题保存 m.read，无法解析事件位置时不使用回执的发送时间推断。支持明确提及、全房间和旧版前缀提及。Agent 必须有受支持的回执，received 与 read 区分。打开详情时才分页请求 GET /_matrix/client/v1/rooms/{room}/relations/{latestEvent}/com.agentteams.session_receipt，保留现有证据，可重试。
- read-page、read-history 是原有 00:10 私聊及 Manager 回执。READQA0403 从 Android 发送，独立核对两人快照、明确目标和 received、read，回复与原消息匹配。见 read-draft、read-quick、read-detail、read-complete。SEEN0404 指定 dev-team-tester，Matrix 发送时 5 人与 joined_members 一致，4 个 Agent 均 received，仅 tester 返回 read。长按及冷启动后点击时间都只列 tester，见 read-directed-menu、read-directed-detail、read-final-chat、read-final-result。原任务计数仍为 21，保留本地聊天记录。
- 补充缺失完整名单、同名不同域、跨话题、编辑新回执、无能力 Agent、历史成员、关系分页和失败重试测试。read-final 构建通过，112 项 JVM、27 项设备测试，lint 0 错误 9 警告。

## F15、F16、F22、F25 执行终态与停止回执

- 12 月 13 日 04:06–04:12，Dashboard 89eda67 的 src/lib/direct-execution.ts 与 group-execution.ts 包含 unavailable。Codex bridge.py 第 851–856、1901–1903 行的私聊结束通知可带 message_id 和 run_id，未定义 unavailable。Hermes hermes_matrix/overlay_adapter.py 第 449–462 行也发送执行状态。群聊可用 message_run_id 关联。修正此前只按 message_run_id 结束流式显示的处理，按发送者和对应输出匹配。仅在相同 Agent 的同一 run_id 确认 stopped 后才收起此前的停止请求。
- API 35、main-dev，Manager 私聊 STOP0409。Android 发出后 1,147 ms 收到 running，21,144 ms 看到工具，29,370 ms 发起停止。相对停止请求，853 ms 后 stopping，1,450 ms 后取消正文，1,452 ms 后 stopped。end-live、end-stopping、end-wait、end-stop、end-expand 对照过程。已停止后保留一份结果，未收到工具结果显示「结果未确认」。冷启动 end-reopened 仍未重复展示请求。end-team-chat、end-readers、end-avatars 对照实际群聊、定向已读和成员头像。
- 先复现两个失败断言，再覆盖另一 Agent、其他轮次、较晚的请求以及乱序。当前部署历史无 unavailable 样本，保留待验证。end-status 构建通过，114 项 JVM、27 项设备测试，lint 0 错误 9 警告。

## F43、F50 同一服务端的交叉核对

- 12 月 13 日 04:15–04:16，main-dev、Codex、同一管理员。Android d3a3ec3 在 Android 15 API 35 模拟器运行临时设备测试。另在 macOS 27.2.1 用 Swift 6.4.2 编译 macOS 5fa75dc 的 Core 与其依赖、iOS 92fdce4 的 ATCore，两份命令行程序只做读取。Swift 两端共用临时会话，Android 使用模拟器已登录的独立会话。测试结束临时 Dashboard 和 Matrix 会话退出均返回 200。未在其他工作区写文件。
- 三份结果按完整 Matrix 账号散列。按团队、任务 ID 和状态排序后的 21 条记录一致。同步中正文含 SEEN0404 的 5 个事件以房间、事件 ID、发送者、正文比对一致，含控制等事件，不能据此推断有 5 条可见消息。从个人区和 dev-team 各自列出、读取先前保存的两份 Paste-avatar.png，均为 29,553 B，SHA-256 为 8a086201e7bb454d462ef90bc8e063728c00a5772c1453db549f9e6749665fc7。三份汇总逐字节相同，见本地 tests/{android,mac,ios}-cross.txt、VerifyCross.kt、Compare.swift。
- Android「工作台 → 我的文件 → 聊天附件」分别打开这两份副本，退回后个人区保留选中。见 triple-desk 至 triple-return。F43 的三端文件可见性按真实列表和文件下载结果验收。F50 仍需同时走查三端界面，Swift 命令行没有覆盖 UIKit、SwiftUI 和各系统生命周期。

## F40、F43 过滤团队存储的目录占位文件

- triple-shared 实际显示 0 B 的 .agentteams-keep。服务端 2676de169 的 agentteams-controller/internal/service/deployer.go 第 1235、1246 行在团队共享区写入大小为零的 .keep 和 .agentteams-keep。与 iOS 92fdce4 的 ATCore/Dashboard.swift 一致，Android 只在团队文件列表和搜索中隐藏这两种零字节文件。不删除远端对象，其他空文件、同名目录、大小未知或有内容的文件均保留。
- 先复现 ApiTest.teamListingOmitsOnlyEmptyStorageMarkers 失败，修复后 markers 通过 115 项 JVM 和 27 项设备测试，lint 0 错误 9 警告。模拟器实测 dev-team 根目录仍有 5 个目录，knowledge 提示文件夹为空，搜索 keep 到末页无结果。两份聊天附件仍在，重开上面核对的团队图片。见 markers-root 至 markers-search-page4。

## F05、F40 团队头像和次序

- 12 月 13 日 04:18–04:20，markers-teams 和 markers-teams-now 复现刷新颠倒列表。main-dev 连续读取 12 次 GET /api/v1/teams，其中第 8 次 dev-team 排第一，其他 11 次为 agentteams-team。刷新周期 15 秒且可手动触发，原地点击可能进入另一团队。Dashboard 96881f2 的 src/components/dashboard/sections/chat/agent-conversations.ts 第 44–54 行按团队显示名称本地化排序。
- Android 使用当前语言环境比较团队显示名，同名时用内部名称确定次序。保持同一个团队对象、Leader 和房间的关联，不影响房间活动时间顺序。先用相同显示名、不同 Leader 的正序和逆序响应复现失败。修复后 order-teams、order-reload0 至 5、order-members、order-chat、order-read 在模拟器连接本地服务手动刷新 6 次，第二行一直为 dev-team，打开后看到了对应的 5 名成员和 tester 的定向已读。order 构建通过，116 项 JVM、27 项设备测试，lint 0 错误 9 警告。

## F37 任务链路

- 12 月 13 日 04:21–04:26，main-dev，Codex，Android 15 API 35。GET /api/v1/observability/config 返回 backend=langfuse、configured=false、enabled=false。GET /api/v1/tasks/task-d2bc264e2947e6e624cd29efb54426bc/traces?team=dev-team 返回 503。对应 Controller ea92bf80d 的 internal/server/observability_config.go:327–344 和 task_tracing.go:353–361。采集侧另有独立故障，main-dev-tracing-collector-1 日志为 open /var/lib/otelcol/exporter_otlphttp_langfuse_traces: permission denied，Langfuse 3.227.1 健康检查正常。未修改共享部署。
- Controller task_tracing.go:255–310 与 task_tracing_test.go:121 读取 includeRelated，旧 Android 项目请求发送 related=true 导致服务忽略关联节点。先由契约测试复现，再改为 includeRelated=true。主任务及其执行节点仍查主任务。Controller 查询预算 90 秒，Android 原先 45 秒读超时、60 秒整次超时，仅对 Trace 放宽到 100 秒、120 秒，解析移到后台。
- 对照 Dashboard 96881f2 的 src/lib/tracing-types.ts:52–100 与服务端 task_tracing.go:198–209、467–530。逐字段取 usageDetails 及 usage，只有部分计数时注明下限。处理嵌套 attributes、HTTP 错误、已取消与未结束，缺失原因合并展示，采集详情保留原始记录。权限失效不保留旧链路。移除输出 32,768 字符截断，长内容在卡片内打开分段滚动的详情，不丢末尾或拆开代理对。
- trace-detail 构建通过，120 项 JVM、28 项设备测试，lint 0 错误 9 警告。设备测试读取 33 KiB 后的最后一行并返回原卡，属于组件测试。真实主任务时间线刷新失败后仍可跳到执行节点，见 trace-new-board、trace-new-main、trace-new-events、trace-new-state、trace-new-retry、trace-new-node。不以组件数据代替线上链路。

## F16、F26、F28 提问卡原位更新

- 12 月 13 日 04:27–04:31。Dashboard 96881f2 src/lib/a2ui/protocol.ts:64–99、intervention-card.tsx:55–70、237–253、ChatRoom.tsx:818。Codex bridge.py:1459–1490、1585–1605 以选项 label 兼任 ID，另发 description，限制每题单选。TeamHarness mcp/room/notify.py:566–575 传递实际 options。Android 仍根据每题 multi_select 决定多选，按服务端 ID 回传。推荐选项在最前，每题最多默认选中一个，用户按提交才会发送。不对审批预选。无正数期限的提问不按已超时处理，空白 ID 和标签不作为有效选项。
- Android 对同一用户、同一原事件、同一 Agent 和 confirmation_id 的 ask_user 答复读取可见答案，冷启动后也可由时间线还原。另一端已提交时不再展示本机草稿，按 Agent 回执显示最终状态，不推断继续执行。答复失败保留输入和事务，切换到自填时清除该题选择。提交后禁用重复操作，回执后保留问题与答复。
- 按 lime-mobile.png 与原型第 271–280 行对照。在 Android 15 API 35 组件预览使用同一组示例，330 dp 宽时两项、自填和提交一行，242 dp 时按钮换行，视觉高度 28 dp、热区至少 48 dp。示例图和临时预览代码仅存本地 previews/，与真实会话截图分开。没有向本地服务注入提问或审批。移除预览入口后 ask-verified 构建通过，122 项 JVM、29 项设备测试，lint 0 错误 9 警告。真实原轮恢复待验。

## F07、F12、F15 修订画面、结束事件和撤回

- 12 月 13 日 04:33–04:38，Android 15 API 35、main-dev。用临时设备测试在 AppViewModel 暴露新消息时记时。预绘制阶段匹配 Android Markdown TextView 的正文标识和最后一个版本标记，在硬件加速窗口通过 registerFrameCommitCallback 记录同一单调时钟的提交回调。计时不含此前的网络、同步解析与消息投影，也不是物理屏幕发光时间。该测试覆盖本人同账号从另一设备发送到私密房间的修订，不等同于多 Agent 长会话。
- 真实 Matrix 自发自收共五个测试房间。逐一核对 joined_members 只有本人，结束后逐一 leave、forget，再查均已退出。第一组按首段及三次修订投递，后续两组各 60 次修订，另有一组 48 次不等间隔修订，最后一组 60 次修订后撤回。长组前两次修订目标间隔 0.6 秒、2 秒，再等 2 秒进入连续更新。固定间隔组后续 160 ms，不等间隔组后续 140–360 ms。每组终稿只有一个气泡，已清除输出提示，m.fully_read 与最后一版一致。

| 样本 | 记录到回调的版本 / 状态版本 | 首段 ms | P50 ms | P95 ms | 最大 ms | 终稿 ms |
| --- | --- | --- | --- | --- | --- | --- |
| frm0433 | 4 / 4 | 67.25 | 49.47 | 67.25 | 67.25 | 33.26 |
| frm0434a | 61 / 61 | 82.99 | 52.47 | 135.45 | 210.44 | 37.82 |
| frm0434b | 61 / 61 | 78.99 | 51.16 | 92.87 | 194.00 | 34.58 |
| frm0435 | 49 / 49 | 84.48 | 38.72 | 55.08 | 84.48 | 42.20 |
| frm0437 | 61 / 61 | 68.09 | 34.23 | 53.81 | 68.09 | 41.50 |

- 前四组为 3d01bf2，第五组为本次修复包。测试期间观察到宿主机同时编译，前两次长组，gfxinfo 卡顿帧分别为 73.57%、84.56%，后两组分别为 54.24%、49.65%。这些比例与上述状态到帧提交的耗时是不同指标。没有固定等两秒，但样本负载不同，不作帧率稳定或整体加速结论。
- 先复现 TimelineTest 两项失败。修订事件的 unsigned.redacted_because 在分页与重放交错时会被非撤回副本覆盖，修复后保留撤回信息。limited 同步只跨缺口保留撤回 ID，不沿用旧消息内容或成员完整标志。群控参考 Dashboard 89eda67 src/lib/group-execution.ts:69，message_run_id 可指向原事件或修订事件。结束后迟到的同一输出不再挂着流式标志，其他 Agent 的气泡不变。测试还逐一检查六种标记、最终编辑、引用及已读。
- frm0437 中实际依次撤回最终修订与原事件，各 200。模拟器回到 V59，再清空气泡。设备断言未产生缺失原文查询，本地搜索也没有结果。见 frm0437-rollback、frm0437-removed。服务端历史仍返回 61 条原始消息类型的记录，不能依赖服务端压缩隐藏旧修订。测试源码和时间记录见本地 tests/FrameProbe.kt、frame-before.kt、frm*。移除临时测试，frames-verified 实测 APK 与回归构建 SHA-256 一致。125 项 JVM、29 项设备测试通过，lint 0 错误 9 警告。

## F31 审查报告有效性与引用

- 对照 Dashboard src/lib/a2ui/protocol.ts 341–386 行、parser.ts 155–160 行和 review-report-card.tsx 的 dispatchFix。先复现非法结论仍生成草稿、陈旧选择被部分发送两个失败。只接受有效轮次、约定结论和至少一项有效问题。无效报告不覆盖正文，也不重复展示同一消息内其他块。重复 ID 的问题可读但不能勾选。
- 收起时显示轮次、结论、阻断与建议数，展开时整行可勾选，原事件被编辑时清空选择。只将所选问题写入带原事件引用的草稿，需手动发送。只读状态无勾选和引用。Gradle 构建、126 个 JVM 测试、lintDebug 和 API 35 的 30 个设备测试通过。图库 previews/review-* 是单独标注的组件预览，未写入 Matrix，未计入真实消息验收。

## F23 图片补充回执追查

- 12 月 13 日 04:46，只读复核 main-dev dev-team 最近 250 条事件。仅有一个包含 PHOTO_OK 的 group_control。对 Matrix 事件 ID 取 SHA-256，前缀 5430ca9f7f，与 dev-team-tester 原生会话里补充指令开头的事件 ID 摘要一致。匹配到 00:43:18.959 一条用户输入，内容类型依次为 input_text、input_text、input_image、input_text。00:43:26.234 有含 PHOTO_OK 的回复。该请求回执 rejected / run_ended。
- main-dev Codex Harness bridge.py:1070–1084 组装补充，client.py:188–196 在 turn/steer 附加 localImage。native_input.py:40–52 的 saved_message 仅接受 content 等于单元素 input_text 列表的记录。对上述真实输入原样比较为 false。bridge.py:687–698 只有命中才确认，1705–1711 将终态仍未确认的请求标记 run_ended。因此此次回执不能证明图片未被处理。仅确认该条群图片补充，未推断其他 Harness。Android 保留双重提示、查看回复和手动取回，不重发，不改共享协议或 Worker。

## F49 系统无障碍焦点与操作

- Android 15 API 35，main-dev，04:51。临时设备测试用 UiAutomation 请求触摸探索，执行 ACTION_ACCESSIBILITY_FOCUS 后刷新目标节点核对 isAccessibilityFocused，再通过 ACTION_CLICK 激活。实际到达工作台、按项目、全部项目、dev-team 独立任务、#185、已完成、拓扑、子任务概要、节点产物共 9 个目标。拓扑需先执行 ACTION_SCROLL_FORWARD。选择器状态为「已收起」。见 tests/reader5-reader.log 和 reader-board、reader-issue、reader-node。测试后触摸探索为 0，未开启常驻服务。
- 这些结果覆盖系统无障碍节点和动作。测试按可见文字寻找目标，不能证明 TalkBack 自动朗读顺序、播报内容或实际语音质量。该镜像仍缺 TalkBack 与语音引擎。

## F33–F35 看板项目切换与房间隔离

- Dashboard 89eda67 tasks-section.tsx 第 603–619、675–685 行按项目名称或时间排序并检查过期选择。Android 保留全部项目视图，在多个分组间可单独选择，搜索无结果、切到产物、详情往返和状态恢复都保留原选择。任务索引完整且加载无误才清除已消失的选择。依据设计将长任务编号移到详情，可选中复制，不影响 Run ID 搜索。
- 对照 Controller project_handler.go:946–989、1244。GET /api/v1/projects/{id}/workflow 携带 team 和 includeTasks。契约测试复现响应缺少 team_id 时无法区分同标识任务，改为沿用请求范围并拒绝显式团队或项目不符的响应。设备测试验证同标识、不同团队记录的搜索、恢复、索引暂缺和删除后的回退。
- Android 15 API 35，12 月 13 日 04:52–04:53。main-dev 返回项目数 0，任务 21。nav-state 至 nav-restored 记录四个主任务分组，选择 dev-team 的 #185，打开 5/5 详情及 4 人房间。改选 agentteams-team 的 #1853，打开 5 人协作房间。返回、进入产物、再返回仍保留团队和按名称排序。对照看板分组与任务行设计，修复共享选择器在产物页显示省略号的问题，nav-artifacts 复核两组 15 和 6 项及「全部团队」。未创建无法通过项目 API 清理的持久样本。
- tasknav 构建成功，127 项 JVM 测试与 31 项设备测试通过，lintDebug 0 错误、9 警告。

## F05、F34、F40 头像与房间标题

- 12 月 13 日 04:55–04:57，Android 15 API 35，main-dev。沿用团队入口的 Leader 头像标识团队、产物分组和可确认唯一归属的任务房间。来源会话不推断归属。消息和任务负责人仍用各自身份，成员短名识别兼容 members 里的 human、worker 与 team_leader，同名不同角色不猜测。图片组件按会话图像源与身份重新创建加载状态，切换时不沿用前一个人的位图。
- GET /api/v1/tasks 里四个协作房间分别有 6、7、2、6 条记录，每个房间都先返回执行节点。原先拿第一条做标题，#1853 会显示「按测试结论推进 PR 状态并汇总交付信息」。修复后只取同团队、同执行房间的唯一根任务，否则保留房间名。见 icons-rooms、final-group 和 final-dev。#1853 与 #185 从团队进入的房间标题与看板入口一致。
- 对照 nav-artifacts、icons-dev-only、icons-team-only 和 final-artifacts，团队头像与对应助手一致。final-members、final-dark 记录同一管理员、Leader 和 3 个 Worker，恢复浅色。avatarfinal 构建、129 项 JVM、32 项设备测试通过，lintDebug 0 错误、9 警告。

## F09、F12、F15、F24 排队引用与流式预览定位

- 12 月 13 日 05:02–05:08，main-dev、Android 15 API 35、本地 Codex dev-team-leader，仅管理员和该 Agent 两名成员。Dashboard 89eda67 ChatRoom.tsx:551–559、useOutboundMessages.ts:164–193、chat-message-queue.ts 在排队时记录引用和目标。Android 复用普通发送的 Matrix 关系字段，展示队列顺序、全文、收件人、话题、引用和失败状态。编辑不参与排队。见 qrel-reply、qrel-both、qrel-left、qrel-result。
- 从 App 启动 WAIT0501 对话，引用正在输出的预览排入 QUOTE0502，再从本人原消息话题排入 THREAD0502，离开会话。查 Matrix 历史，两条投递均只有一条 m.room.message，均带完整 Leader 提及，无运行控制。前者的 m.in_reply_to 指向 answer_preview，后者 m.thread 和 m.in_reply_to 均指向原消息。服务端时间戳分别比对应 completed 晚 13 和 15 ms，均收到正文完全匹配且引用各自投递的终稿。
- qrel-locate 实测预览被终稿隐藏后跳转误报不可访问。对照 Dashboard chat-ir/assemble.ts:248–262、840–853 及 Codex tool_progress.py:22–29、141–155。按发送人、run、话题与 supplement_event_id 保留预览及其编辑的定位关系，补充确认不当作终稿。qrel-highlight、topic-quote 确认回点可定位 WAIT0501_OK，不改 Matrix 引用。
- qrel-thread-old 只展示了两条消息，Agent 用普通引用回复时遗漏上下文。按 Dashboard room-replies.ts 和 ChatRoom.tsx:929–935 合并普通引用链与原生话题。topic-active、topic-peer-open 从两端不同消息进入同一话题，均显示父消息、两条排队消息及三条回复，topic-return 回到原位置。缺失父事件、循环和跨话题隔离有测试。topic 构建、132 个 JVM 与 33 个设备测试通过，lintDebug 0 错误、9 警告。

## F22、F23、F25 断线与停止请求

- API 35，main-dev，05:10–05:11。参考共享 group_matrix.py:123–145、runtime_control.py:12–48，按本人、房间、Agent 和运行号从 Matrix 历史恢复停止请求。排除其他人的同名运行、已撤回、未知版本和替换事件。最新拒绝允许重试，运行结束清除等待。同一投递前和附件上传后检查同步、完整成员名单、运行标识、能力与停止状态。
- STOP0511 在只有管理员和 dev-team-leader 的两人会话实测，运行时使用 group_stop。stoprev-ready、stoprev-off、stoprev-blocked、stoprev-online 记录打开飞行模式、分别点击停止和发送补充、恢复网络。两项控件先禁用后恢复，PRESERVE0511 未投递。联网点停止后立刻退出再进入，stoprev-wait、stoprev-back 同为「停止中」。同一目标和运行只有 1 条停止请求，对照请求事件 ID，1,432 ms 后收到 stopped 群控回执，2,083 ms 后收到 stopped 执行事件。stoprev-confirm 显示已停止，工具结果未确认。stoprev-clean 清除测试草稿。恢复飞行模式为关闭。stoprev 构建成功，133 项 JVM、34 项设备测试通过，lintDebug 0 错误、9 警告。

## F22、F24、F48 同步截断与后台队列

- 12 月 13 日 05:14–05:18，Android 15 API 35，main-dev。Dashboard 89eda67 的 ChatRoom.tsx 以 running 或 stopping 判断直接控制，历史私聊完成事件不应遮住后续群控。新增设备测试先复现旧终态遮挡，再覆盖新运行、缺起点、错误输出 ID、缺成员和停止。后台有队列的房间遇到 limited 后重取房间状态。无法核实成员时保持暂停。
- 只读设备检查从 /messages 恢复真实起点，另取 /sync?timeout=0 限制窗口，再取 /rooms/{roomId}/state。agentteams-team 15 条只有 completed，dev-team 3 条只有 stopped，均为 limited 且无 running。补齐成员前两者都暂停，之后仅前者允许出队。只验证判断，未用该探针发消息。日志见 tests/qgap-live.log，实际后台发送见 QUOTE0502 和 THREAD0502。
- qrestore 构建和测试通过，133 项 JVM、35 项设备测试，lintDebug 0 错误、9 警告。切换主题时发现成员弹窗关闭，另行处理。

## F05、F49 主题切换保持团队头像

- 12 月 13 日 05:17–05:20，Android 15 API 35，main-dev。qrestore-members 切换主题后弹窗消失，见 qrestore-dark。新增设备用例先复现重建后找不到 Leader。改为保存弹窗开关，每次按当前团队标识读取最新成员。测试覆盖重建、替换 Leader、团队从名单中移除。没有更改服务端成员和角色。
- 真实 dev-team 管理员、Leader 和三位 Worker，浅色 → 深色 → 浅色连续切换，不重新点击弹窗，见 roster-day、roster-night、roster-restored。头像与角色保持一致。roster 构建通过，133 项 JVM、36 项设备测试通过，lintDebug 0 错误、9 警告。

## F14、F15 流式编辑和可见行

- 12 月 13 日 05:20–05:27，Android 15 API 35、main-dev。先由测试复现一条新编辑重建所有消息。仅在已投影且只有新增 m.replace 时按根事件更新，引用、顺序、发送人校验和有效修订选择与全量重放共用实现。遇到同 ID 替换、撤回、混合新消息和分页仍重新计算。减少重复解析运行 ID、为无附件的消息构造集合、为纯正文计算执行状态和重复生成菜单。
- 平台助手五页共 1,000 个真实事件，序列摘要 1616139586，654 条消息。模拟器在同一份历史上取 60 个编辑，预热 12 次，比较单次编辑。perfCurrent → rowsFast，样本编辑复用 0 → 653 条。消息合并的 P50 / P95 为 1.303 / 2.009 → 0.431 / 0.484 ms。含可见列表、末 12 行执行和已读计算的 P50 / P95 为 5.603 / 7.917 → 4.062 / 5.077 ms。各路径校验值相同。200 条子样本有原文在页外，不按等量有效消息对比。
- 另建五个私密房间，各核对只有本人。另一台设备用同账号实发 36 条历史、首段和 60 次编辑，后段间隔约 125 ms 加投递请求耗时。各组均得到 37 条消息，保留一条修订气泡，终稿取消输出提示，设备和服务端 m.fully_read 均指向终稿。依次 leave、forget 后均已退出。截图 renderC2-0、1、60 对照 streaming-reply。测试程序、帧统计和回调时间见 tests/frames，计时从 AppState 发布到提交回调，不含服务端与同步时间。

| 顺序 | 版本 | 状态 / 提交 | 首段 ms | P50 / P95 ms | 最长 ms | 慢 UI 帧 |
| --- | --- | --- | --- | --- | --- | --- |
| renderA | c671a97 | 59 / 55 | 78.34 | 70.66 / 216.40 | 289.05 | 56 |
| renderB | 仅核心层优化 | 61 / 59 | 192.14 | 45.13 / 139.13 | 192.14 | 40 |
| renderC | 完整优化 | 61 / 61 | 47.75 | 37.57 / 49.25 | 58.28 | 8 |
| renderA2 | c671a97 | 61 / 61 | 72.71 | 37.25 / 54.34 | 72.71 | 19 |
| renderC2 | 完整优化 | 61 / 61 | 61.19 | 37.32 / 61.19 | 98.85 | 13 |

- 宿主机有并发编译，第二轮旧版 P95 低于新版。两轮新版 gfxinfo 卡顿帧为 48.55% 与 55.71%，不能由此断言高负载下稳定更快。移除临时探针后 timelinePerf 与实测 APK 哈希一致。134 项 JVM、37 项设备测试通过，lint 0 错误、9 警告。

## F16、F26、F28 提问有效期、改题与并发答复

- 12 月 13 日 05:27–05:35，Android 15 API 35。更正前次对 Dashboard 截止时间的理解。89eda67 及 96881f2 的 intervention-card.tsx 第 139–144 行和 src/lib/intervention-timeout.ts 第 19 行优先读有效 expires_at，缺省为原请求时间加 30 分钟。Android 不再让无有效期限的旧卡长期可提交。测试覆盖边界、显式期限、历史编辑。重建时按完整请求恢复草稿，保留同一问题，内容变更则清空旧选择。修复前同一选项 ID 从「本团队」改为「所有人」仍被选中，设备测试先失败后通过。
- 单独在本机启动 main-dev 镜像 3307d28add97 的 Tuwunel，临时存储、关闭联邦、仅本机随机端口，房间只有提问者和成员。TeamHarness ea92bf80d plugins/teamharness/mcp/room/notify.py 的 _send_attention_notification 实发确认卡。模拟器通过 /sync 接收，设备测试挂载正式 RoomQuestion，点击提交后用正式 QuestionRequest.response 和 ApiClient.send 发送。校验原事件引用、Agent、actor、提及。hitl_answer.consume 用真实 Matrix 事件核对并回写 answered，原提交重复处理一次，服务端只留一条回执。/messages 再次读取确认。单次答复保留「仅开发团队」。
- 同账号两个独立 Matrix 设备会话，由同一模拟器并发提交「仅开发团队」和「所有人」。先复现错误，两个事件相隔 3 ms，处理器先处理后投递的「所有人」，先到的「仅开发团队」被拒绝，客户端却按时间显示第一份。修复后同样条件下相隔 2 ms，显示「已提交不同答复，回执未指明采用哪一份」。相同答复重放不触发冲突。处理顺序由测试刻意控制，不能假设后提交必然获胜。
- 覆盖范围是 Matrix、卡片和处理器的协议契约。设备测试自行连接临时会话，未走完整登录或运行模型。以临时文件替代 _commit_task_guarded 的持久化，不计作 Controller 事务、Worker 原轮恢复或两台物理设备验收。容器与凭据文件已清理，未更改 main-dev。测试与记录在 tests/askrace、tests/askone。图片见 askone、askrace。
- 共享协议差异。hitl_answer.py 第 83–95 行、codex-harness bridge.py 第 718–727 行的回执没有选中的答复事件 ID。Dashboard intervention-card.tsx 第 149–153 行结合 static-identity.ts 第 229 行允许平台管理员代答，Codex bridge.py 第 811–820 行检查原请求人或配置里的团队管理员，TeamHarness hitl_answer.py 第 23 行检查任务请求人列表。Android 对明确指定的提问仍按完整 Matrix ID 限制答复，未替服务端扩大权限。未修改共同协议。
- 探针移除后 APK 哈希不变。askVerified 通过 134 项 JVM、39 项设备测试，lintDebug 0 错误、9 警告。原账号回到 main-dev 重新走查 dev-team 消息菜单、话题、返回位置、工具展开和成员头像，见 askverified 系列。

## F22 运行能力与失效控制

- 12 月 13 日 05:36–05:49，Android 15 API 35。再次核对 origin/main 为 01d3ab8。Dashboard src/lib/direct-execution.ts:22–50、group-execution.ts:27–49 从原始 m.room.message 读取能力。App 现在核对指定接收人的完整 Matrix ID，丢弃带有其他房间 ID 的同步、历史与搜索记录。替换正文、群控、空白运行 ID、未知状态或能力不全均不能开启控制。原始通知被撤回后不再生效。先在旧包复现跨房间事件与错误接收人仍有控制，再用 TimelineTest 与 TeamRolesTest 回归。
- 对照 Dashboard ChatRoom.tsx:342–347、chat-composer.tsx:539–551。QwenPaw 11fffca 的 channel.py:600–652 对已消失的运行发送两条消息，先是 unavailable 通知，再是普通说明。调整后状态位于输入区，时间线只显示一条原文，不显示已停止，失败状态同样与文字说明分开。见 qwire-normal、qwire-ready、qwire-unavailable。
- 在仅本机可访问的临时 Tuwunel 上，Android 与 QwenPaw 实际收发。Controller ea92bf80d 的真实 HTTP 路由与 Matrix 鉴权使用临时 Kubernetes 测试对象。旧版取自 AgentTeams 998f71109（引入私聊控制的 #1621 之前）的完整 agentteams_matrix 模块，用同一镜像的 Python 依赖运行。Android 发出普通消息，旧适配器收到并回发原生文本，无状态事件、无控制事件，见 qwire-legacy。新版使用 main-dev 镜像 fc702f31e669。用适配器对原始用户事件发布运行状态，刻意不启动模型，使停止进入实际的过期处理路径。每次均只有一个控制事件，状态依次为 running、unavailable。临时房间及账号随实例清理。该测试覆盖适配器与 Android 的交互，实际模型执行与停止见前述 main-dev 验收。
- 使用 Compose 测试宿主在快速发送时两次遇到 layout state is not idle before measure starts，栈位于消息列测量，未证明唯一根因。将发送和跟随消息的立即滚动改为下一次布局定位。新适配器连续 5 轮和旧适配器 1 轮均通过。临时测试入口、日志及复现代码在本地 captures/20261213/tests/qwen，移除测试入口后 APK 的 SHA-256 与联调时一致。
- capFinal 构建、签名与安装通过。135 项 JVM、39 项设备测试，lint 0 错误、9 警告。回到 main-dev 冷启动后检查助手、dev-team 会话、成员头像和历史停止状态，见 caps-main、caps-dev、caps-members。

## F27 同房间的两份工具审批

- 12 月 13 日 05:50–05:55。按 integration.md 第 8–13、56 行，Dashboard 96881f2 src/lib/runtime-approval.ts、approval-severity.ts 和 confirmation-card.tsx，以及 QwenPaw 11fffca channel.py 第 3297–3307、4845–4893 行核对。请求和回执校验数字版本 1，结构化答案只认 approved 或 rejected，拒绝空运行时。显示已知风险等级与说明，WARN、WARNING 转成 MEDIUM，未知不推断。正文已含相同风险提示时不重复。确认框补充 Agent 和工具名。
- 设备测试先复现同一请求变更工具参数后，旧确认框仍可点击。现按完整审批和可操作状态重置确认，参数变化或暂时只读后重新选择。原请求及同一选择的重试交易标识不变。HITLTest 先复现把字符串版本当作合法数字，新增无效回执和未知决策测试。
- 使用与 F22 相同的隔离 Tuwunel、Controller 测试路由和 QwenPaw 镜像。通过 QwenPaw ApprovalService.create_pending_summary 创建两个仅限同一请求人的临时审批，以真实 send_approval_notification 投递。设备第一次按列表顺序选错测试卡，收到拒绝的是读取请求。改为按反向列表选择并在提交前核对完整请求 ID，确认弹窗同时展示工具名。连续两轮分别拒绝写入、允许读取。由 _on_room_event 解析 Matrix 回复，测试代码将出队指令交给 ApprovalCommandHandler，wait_for_approval 两个等待者分别收到 denied 和 approved，允许后测试协程读取容器内临时文件。Matrix 核对每个 m.in_reply_to、request_id、context_id 和决策回执，只有两份答案。未调用模型、未向 main-dev 提交审批或更改策略。真实模型原轮继续由 F28 跟踪。
- 对照 lime-mobile.png 和设计规范第 85、124 行，见 apwire-pending、apwire-reject、apwire-allow、apwire-settled。两张原卡在同屏分别更新，工具参数入口保留，操作消失。保留双方历史消息。隔离测试源码和日志在本地 captures/20261213/tests/qwen-approval，复用 tests/qwen 下的 Controller 测试。测试脚本未打入应用。
- apFinal 移除独立联调测试后重新构建，APK 哈希一致。136 项 JVM、40 项设备测试通过，lint 0 错误 9 警告。main-dev 走查见 ap-main、ap-dev、ap-members。

## F16、F17、F27、F28 审批后的执行状态

- 12 月 13 日 05:58–06:07，Android 15 API 35。按 integration.md 第 7–13 行及设计第 52、57、85、124 行核对。F27 前次联调只覆盖了两个审批等待任务，这次运行 QwenPaw 11fffca 的 channel.py 第 781–857、3297–3307、4845–4893 行，progress.py 的 tool 与 publish，镜像内 QwenPawDriverApprovalGate 和 read_file。Android 发送普通消息，由 _on_room_event 解析后交给 _stream_with_tracker。进程内测试程序按固定步骤发起工具调用，原生审批服务阻塞等待。收到 Android 结构化决定后，原生 ApprovalCommandHandler 处理，校验恢复的是原事件号和同一个 asyncio.Task。通过 m.replace 更新工具原事件并核对最终状态。该验证不涉及模型生成或更改共享部署。
- 在批准前后各留出观察时间。旧版收到 approved 就显示进行中，见 resume-before-ack。新版在原卡显示已允许，摘要与输入区显示等待执行更新，见 resume-ack。仅在同轮后续输出或运行终态到来后更新。区分原始发送与最后一次有效修订的时间，拒绝以其他发送者的修订作为恢复依据。另测还有未决请求时优先提示该请求、历史答复不串轮、展开状态不因回执而重置。
- 对比 Dashboard 96881f2 AgentTurnGrouper.ts 第 105–116 行、normalize.ts 第 66 行及 QwenPaw channel.py 第 4202–4232、5383–5387、5446–5454 行。仅对已知 Agent 同运行、同话题和补充段的相邻工具过程折叠纯进度占位，保留原事件及修订定位。QwenPaw 静默工具轮即使工具报错也可能把占位编辑成已完成，避免重复显示这条通用标记。保留普通正文，工具状态取实际调用结果。路径按 QwenPaw agents/tools/file_io.py 的 file_path 显示。
- 复用 F22 的临时 Tuwunel 和 Controller 测试路由。同一模拟器上登录两份同账号独立 Matrix 设备会话，第二份由 Android ApiClient 按 since 增量同步，分别验证等待审批、等待回执、等待执行更新及终态。成功轮从容器内读出随机文本 READ_OK_85b4e6e0，失败轮不创建文件，实际报不存在。两轮均批准，工具结果分别成功与失败，整轮 completed 不覆盖失败。对照 resume-approval、resume-sent、resume-ack、resume-finished、resume-details 和 miss 系列。测试代码、两个会话记录和 Matrix 校验在本地 captures/20261213/tests/qwen-resume。第二份会话未使用独立物理设备。隔离容器和临时登录文件已清理。
- 移除临时测试入口，resumeFinal 构建与安装成功，APK 哈希与上述成功及失败两轮联调一致。137 项 JVM 和 40 项设备测试通过，lint 0 错误、9 警告。回到 main-dev 走查助手、dev-team 历史执行摘要及成员头像，见 resume-main、resume-dev、resume-members。

## F15 双 Agent 回复、工具与补充交错

- 12 月 13 日 06:11–06:20，Android 15 API 35 模拟器，main-dev、Codex、dev-team。发送前检查只有当前管理员及四名 Agent，定向给 tester 和 reviewer，共四轮。期间任务数前后均为 21。对照 streaming-reply 和设计规范的阅读历史状态，头像与正文按发送人分列，执行摘要默认收起，展开后仍能看到补充、排队和停止。
- 三个设备回归先失败后通过。上翻后未读数为零时，显示行内的修订和折叠工具进度也能触发「↓ 新消息」，向前分页不触发。编辑和补充保留历史位置。执行栏收起时以高度差校正倒序列表，旧版工具卡从 1253 移到 1379 像素。追加正文时沿用同一处工具卡组件，避免 Compose 重建展开状态。
- FLOW0614 与 FLOW0617 未通过展开检查，FLOW0615 证实位移。更新后 FLOW0619 收到 6 次 m.replace，两个 Agent 同时 running，群补充收到 accepted，历史卡从倒序下标 9 变为 15，起止纵坐标同为 851 像素。查看历史期间已读未前移，点「新消息」后追到最新版本，输入框仍保留 DRAFT0619。最后一条查找 reviewer 的测试断言用子串匹配，误计包含同一文字的思考摘要。保留原失败日志，不计整条探针通过。
- 随后重新打开真实房间，用完整正文复核同一批 9 行。根事件唯一，工具、reviewer 回复和 tester 带补充标识的终稿顺序正确，无残留输出状态。重新输入草稿后，往返底部与历史仍保持卡片展开和草稿。截图 multi-start 至 multi-bottom 来自实时轮次，multi-review、multi-overlap 与 multi-return 为重开后。原始日志及仅本地运行的探针在交付目录 tests/multi，已从测试包移除。
- multiFinal 构建、137 项 JVM 和 43 项 Android 测试通过，lint 0 错误、9 警告。实测主包与交付 APK 的 SHA-256 均为 f9b010859c71943ae841962501291b11ed114107f8d2f408c7d2929da9ccaad7。这里验收功能与位置保持，高负载真机性能仍需单独测量。

## F50 三端运行画面对照

- 12 月 13 日 main-dev，Controller 98d433d68ffd、Dashboard local-20261213011936、Manager 和 dev-team 的 Codex Harness local-20261213011012。见交付目录 cross.html。Android 15 模拟器使用先前 end-stop、triple-desk、triple-personal 和 c422b0a 的 multi-bottom，iPhone 17 Pro 模拟器 iOS 26.3.1 取 ios/build/current 下 04:08–04:16 的 live-workImage、live-inboxAssistants、live-inboxBoard、live-inboxTeamRooms。iOS 图未嵌入构建号，04:15 的协议核对使用 92fdce4。
- macOS 27.2.1 使用 5fa75dc。首轮发现 macos/Sources/Library.swift 第 377–380 行在 SNAPSHOT 下固定显示示例 Markdown，相关图片全部排除。06:24 将应用启动入口替换为只读探针，仅在 Android 临时构建目录编译，未定义 SNAPSHOT 或 SAMPLE_AVATARS。使用实际 RootView、FilePreview 和独立会话离屏渲染。未操作其他客户端窗口。Dashboard 及 Matrix 临时会话注销均为 200。程序、编译命令及摘要见 tests/visual-cross。
- 对照 04:15 三端核心库数据，本次 Mac 账号、21 条任务状态摘要、29,553 字节个人文件 SHA-256 完全相同。三端可见同一水豚头像文件及 04:09 的平台助手取消结果。iOS 仅看列表摘要。Android 与 Mac 另看到 06:18 的 FLOW0619 和 EXTRA0619_OK，早先的 iOS 团队列表不用于验证这条新消息。
- GET /api/v1/tasks 按 parent_task_id 区分后，agentteams-team 为 3 个主任务和 12 个子任务，dev-team 为 1 和 5，全部 completed。Android TaskTimeline.kt 的主任务分组和 iOS 均显示 4 个已完成，Mac Workbench.swift 第 83–98 行按所有记录分组显示 21 条，#1853、#1854 节点完成数一致。已记录展示差异，不更改跨端协议。
- Android 普通成员和 Team Admin 的验证、账号删除及残留权限清理见前文。另两端尚无同一部署下按 feature-scope 六组场景覆盖两种角色的完整证据，F50 保持待验证。

## F37 真实模型、工具与 Trace 回读

- 12 月 13 日 06:26–06:40，Android 15 API 35。main-dev 项目外的主任务查询仍为 503，Collector 仍因文件队列权限反复重启，独立复核 Langfuse 的 observations 和 traces 均为 0 行。未更改配置或重启共享容器。
- 在隔离环境按 AgentTeams ea92bf80d 的 docs/design/task-tracing-analysis.md 和 examples/observability/capture_qwenpaw_live.py 运行。QwenPaw fc702f31e669 经限定模型的本地代理调用 qwen3.6-plus，实际在临时容器中读写文件。首次代理未连通，失败批次未导入。成功后共 5 批原生 OTLP。首次写入遇到 NoSuchBucket，按 start.sh 初始化独立存储桶，重放同一批次到 Collector，Langfuse 3.227.1 实际入库 2 条 Trace 和 40 个步骤。
- 复用 Controller 的 TestQwenPawLangfuseAcceptance 方式，项目元数据和 Kubernetes 资源为隔离测试对象。通过临时 Tuwunel、Controller 正式路由及 Matrix 认证，独立管理员只为隔离 Controller 配置查询，Android 用 L2 成员从看板进入任务的「事件」页。GET /api/v1/projects/tracing-acceptance/tasks/full-session-acceptance/traces?team=tracing-team&includeRelated=true 的两个 Trace ID 与原始采集完全一致。8 次模型、6 次工具、6,213 Token。结果的 retrieval_complete 为 true，仍显示「仅为本次查询快照」。该项目没有事件历史，29 条时间线及节点跳转使用上文 main-dev 实测结果。
- trace-old-summary 复现两个同名条目无法区分。对照 Dashboard src/lib/task-tracing.ts 和 task-trace-panel.tsx 第 87–112 行，按起始时间排序，同一条链路内按步骤 ID 去重。摘要增加时间、步骤数、耗时、错误数和短 ID。展开显示完整 ID、步骤及参数。原生结果优先展示正文，保留原始输出与元数据，未采集时明示。测试先复现屏幕底部展开时错误原因不可见，再自动滚动显示详情。
- trace-live-summary 至 trace-live-back 记录两轮实测。第一轮 711d12dc、失败步骤 c089bc74bc9b654c 读不到 result.txt，随后写入并读回。第二轮 63231902 读回 TEAM_TRACE_OK 与 SECOND_TURN_OK 两行。查看模型完整输出及原始数据到末尾、刷新保持展开、收起并返回看板。交付目录 tests/trace 含设备探针、采集摘要、查询摘要、测试日志和清理记录。临时 Controller、Matrix、模型代理、采集与存储容器、卷、网络已清理。已恢复 main-dev 成员头像画面。
- traceFinal 的主包与隔离实测主包 SHA-256 均为 023e0776735def23b892b008675d7222c38670e879f0f28dca83779da6ad88d7。移除临时探针后构建、140 项 JVM、44 项设备测试通过，lint 0 错误 9 警告。

## F34 跨团队同名项目和任务

- 12 月 13 日 06:43–06:48，Android 15 API 35。共享 main-dev 没有可用于重名测试的旧式项目。在本地临时 Tuwunel 和 RustFS 1.0.4 上，通过 ea92bf80d 的 Controller 正式 HTTP 路由与 Matrix 鉴权创建数据。Kubernetes 资源使用内存测试客户端，未启动独立集群。使用 POST /api/v1/projects 和 /projects/shared-check/replan?team=… 分别创建 alpha、beta 两个名为「交付验收」的项目。通过 PUT /tasks/{id}/meta?team=… 携带 If-None-Match * 绑定三个独立 Matrix 房间，两个团队均有 same-id。无外部参与者。
- 初次手动 GET workflow 未传 includeTasks，只有 pending 节点。按 project_handler.go 第 953、1224、1353–1365 行和 Android ApiClient.workflow 使用 team 及 includeTasks=true 后，tasks_detail 返回各自的 room_id 和 assigned。增加契约检查，请求必须区分 team 并按详情映射执行房间和状态。对照 Dashboard tasks-section.tsx 第 658–668 行，扩展设备回归，覆盖最近活动、名称排序和选择恢复。
- 首轮两个详情页的归档查询同时报 503。task_room_archive.go 第 165–168 行需要 Matrix 管理会话，给临时 Controller 配置本轮首次注册账号后，重建数据重跑通过。L2 成员从工作台按项目、排序、切换、分别打开任务并核对房间 ID 和消息，返回时保留选择和排序。搜索「校验」仅剩一行。project-live-board 至 project-live-search 共 11 张。交付目录 tests/projects 含实测探针、两份工作流返回、房间对照、日志及清理记录。临时会话、容器和存储已清理。
- projectFinal 移除探针后构建通过，140 项 JVM、44 项设备测试通过，lint 0 错误 9 警告。主包仍为 023e0776735def23b892b008675d7222c38670e879f0f28dca83779da6ad88d7。已切回 main-dev，复核助手、聊天和成员头像。

## F28 模型发起工具调用后的等待和恢复

- 12 月 13 日 06:49–06:56，Android 15 API 35。沿用 F27 隔离环境，Controller 的 Kubernetes 和存储依赖为测试对象。Android 正式聊天页与独立同账号会话分别使用临时 Tuwunel 签发的不同设备凭据。按 examples/observability/full_session_demo.py 构造 QwenPawAgent，使用 qwen3.6-plus，原生 AgentExecutor、Envelope、Matrix Channel 和审批服务。在容器中只注册一个限制到临时文件的 read_file 工具，调用前经 QwenPawDriverApprovalGate，审批后调用真正的 file_io.read_file。工具选择、参数、调用编号和回复来自模型。测试程序接入审批策略与指令处理，并在回执前和工具读取前各等待 3 秒以检查中间态。未向共享服务发送测试消息，未改动默认策略。
- 首次输入类型不符和未产生有效审批的尝试不计入。之后设备测试发现同一轮同时显示「处理中」「正在输出」和「等待审批」。实测 channel.py 第 4217–4232 行建立根消息，思考以 m.thread 指向它，progress.py 第 39 行的工具在主时间线，最终文本通过 m.replace 更新根消息。仅在已知 Agent、同轮、同补充段、直接指向相邻 QwenPaw 进度占位时合并显示。保留原话题根及搜索定位。其他话题插入时不合并，避免重复列表键。单测先复现两种失败。对照 model-before-approval、model-before-ack 和 modelresume 系列。
- 两次均从 Android 发起，检查第二设备会话的等待审批、等待回执、等待执行更新和 completed，核对审批目标、请求 ID、原输入事件、执行协程、运行 ID 和工具修订。c8287055 实际读出 READ_OK_80f79e09，57d79087 文件不存在，模型回复「无法读取」，工具显示失败和具体路径。均在原事件更新。证据见 tests/model-resume。后者验证整轮 completed 不掩盖工具失败。限一台模拟器的两个会话，未验证两台物理设备。
- 临时容器与设备凭据已清理。移除探针后 modelFinal 构建、141 项 JVM、44 项设备测试通过，lint 0 错误 9 警告，APK 与成功、失败两轮一致，SHA-256 为 6000414956dcb1f53f5b68bfce3603c5fc547cdff9aa2fe3c39064a473b269d9。

## F26 Codex 原生提问和最终回复

- 12 月 13 日 06:58–07:04。核对 main-dev 同版本 agentteams-harness-codex:local-20261213011012 和 codex-cli 0.143.0。默认模式的 default_mode_request_user_input 功能显示为 under development 且关闭。仅在隔离容器中给 codex-app-server 加该开关。独立 Worker 无执行日志，tool_hook.py 第 111–121 行拒绝工具并记录 RecoveryConflict。未禁用钩子，未修改共享部署或协议。以下两次使用单独注册的 Manager 和管理员，Controller Kubernetes 对象是测试资源，Tuwunel 及模型为真实服务。
- 从 Android 聊天页发送要求确认格式的消息。Codex Bridge.run、App Server、qwen3.6-plus 实际调用 request_user_input。按 bridge.py 第 1459–1490、1512–1515、1585–1605 行，选项 label 直接作 ID。第一次设备探针子串匹配到了原提问文本，未提交。改为精确匹配后两次分别选择「PDF (推荐)」与「PDF」。核对 com.agentteams.answer 的 confirmation_id、actor、agent_id、原提问 event_id、题号和选项。未传 recommended 时按原标签展示，不仅凭文字默认选择。用独立设备会话复核同一答复和 answered，随后原运行完成。
- 截图 codex-input-before 发现进度预告在等待答复时仍标为正在输出。现在只对等待决策的当前运行隐藏该标识，不影响其他发送者。第一轮设备断言可提前命中思考内容，最终输出另用 Matrix 核实。第二轮等 completed 后核对最终正文和卡片，见 codex-input-sent 至 codex-input-done。两轮的 Matrix 终稿均包含 FORMAT_OK 和 PDF，回执先于终稿。此前的多选、超时、并发、失败重试验证继续适用。tests/codex-input 提供校验脚本、摘要、日志和临时探针，不分发原始思考事件。此项验收仅代表客户端能力，不能据此断言 main-dev 已启用原生提问。
- 临时服务、容器及设备凭据清理后，移除联调入口。codexFinal 构建、142 项 JVM 和 44 项设备测试通过，lint 0 错误 9 警告。实测与安装包 SHA-256 均为 e99156290b65f72afffba1176ff22ec82b176b6e105f6396b5cc5f291a39f79d。已恢复 main-dev 成员头像画面。

## F50 同部署双角色交叉验证

- 12 月 13 日 07:07–07:09。main-dev 未切换部署，Android 642f8d2 在 API 35 模拟器运行。Mac 5fa75dc 与 iOS 两端的核心库以 Swift 6.4.2 命令行独立运行。初看 iOS 为 9e5d3d5，07:06:51 更新至 0b9f1cd，07:07 编译产物含该提交增加的 searchSupplements。没有启动其他客户端窗口，编译和验收输出都在 Android 工作区。
- 两端 Swift 程序通过各自的登录和退出方法独立获取临时会话。Android 管理员使用已有会话，L2 通过 ApiClient.login 和 dashboardLogin 单独登录并注销。对每个身份比较完整 Matrix ID 的摘要、按团队与任务 ID 排序的状态摘要、团队与管理身份、Manager 和 Worker 列表、个人区及团队文件。客户端按权限处理 Manager 的 403。记录的是资源数，不代表主页的助手卡数量。
- 同一管理员三份结果逐字节一致。两支团队均为管理员，Manager 1、Worker 8，21 条任务。授权的专用普通成员仅 dev-team，管理员身份数 0、Manager 0、Worker 4，6 条任务。个人目录可列出。三份结果逐字节一致。两种身份从团队区读到的 Paste-avatar.png 哈希均与之前的个人副本相同，29,553 字节。删除临时 Human 后，核对原 Human 名单、群内 5 人集合、整份 m.room.power_levels 与测试前完全相同。
- 见 cross.html、tests/roles。以上补齐双角色数据范围，Swift 核心库联调和其他会话的截图没有覆盖 feature-scope 要求的全部六组界面操作。复查其他端交付记录后维持 F50 待验证。移除临时 VerifyCross 后 roleFinal 构建、142 项 JVM、44 项设备测试通过，lint 0 错误 9 警告。APK 哈希同 codexFinal。

## F49 普通话读屏与安装复核

- 12 月 13 日 07:20–07:24，专用可持久化模拟器 AgentTeams_TalkBack_API35，Android 15，简体中文，连接 main-dev。安装同一个 roleFinal Debug APK。系统语言切换后出现过短暂的同步中断，刷新后列表恢复，重启后正常。见 tb-reboot。
- 读屏使用 [Google TalkBack 源码](https://github.com/google/talkback/tree/229212fdf5842191d0a93fc95d9ca1423b346866) 的手机 Debug 构建和 [eSpeak NG 1.52.0](https://github.com/espeak-ng/espeak-ng/releases/tag/1.52.0)。本地使用 AGP 8.9.2、Kotlin 2.1.20、JVM 17 和 SDK 36。首次未编入盲文 JNI 库，服务初始化因缺少 libbrlttywrap.so 失败。改用同一源码中不连接点显器的 BrailleDisplay 实现，开启朗读文字浮层后重装。此测试包仅用于语音读屏，未集成盲文原生库。未修改客户端协议或添加应用依赖。
- 系统绑定 TalkBack_TfP，eSpeak 日志显示 cmn。使用 Tab 移动焦点、Enter 激活，录制模拟器音视频并回听。助手页依次读到刷新、账号与连接、三个助手、助手已选中、我的团队、工作台。第二行播报 1 条未读消息，头像未重复播报。长预览在切换焦点时中断。进入工作台听到标题、刷新、账号与连接、任务看板已选中、产物、我的文件。验证搜索框、分组标题、收起再展开、打开 #1853 和返回按钮。录音中部分较长播报被下一次按键打断。拓扑与预览的键盘和系统无障碍操作见前文，本次未录制这些页面的语音。
- tests/talkback 中保存 tb-nav、tb-desk、tb-board、tb-task 原始 WebM 与增加 22 dB 并限幅的试听 WAV。setup.txt 记录绑定与语音选择，reboot.log 记录重启后的安装包哈希和冷启动。三个哈希与安装文件一致，中文语音与登录仍在。验收后关闭常驻读屏，保留应用，可在系统设置的无障碍中开启 TalkBack_TfP。

## F08、F12、F23、F30 文件补充和编辑草稿

- 12 月 13 日 07:28–07:36，Android 15 API 35、main-dev、Codex local-20261213011012。检查 dev-team 群内只有当前管理员和 4 个 Agent。通过 Android 向 dev-team-tester 发起一次计时对话。在运行时选择该成员，把 15 字节文本文件放入附件草稿，在输入框添加配文，点击「发送补充」。检查唯一的 com.agentteams.group_control 携带 m.file、目标完整 ID、当前运行 ID、文件名、配文与 mxc。下载字节相同。15,190 ms 后收到对应的 accepted，原轮完成。客户端任务数仍为 21。
- 原探针最后要求回复全文等于文件标记，因模型还写了说明而失败。保留日志，不重发。重新打开历史，确认下载文件和关联回复均含同一随机标记，未写入原提问或补充配文。m.in_reply_to 与 org.agentteams.run.supplement_event_id 都指向该补充。见 fsteer-draft 至 fsteer-end、checkfile-reply 和 tests/file-steer。
- 回查同一房间发现，带文本和附件时再点本人旧消息的「编辑」，输入框被旧内容覆盖，附件仍在。已复现，未发送这条编辑。编辑、取回和审查引用现在都检查草稿、附件、已有引用和正在进行的发送。附件上传前拒绝混入文字编辑字段。checkfile-before、checkfile-edit 对照旧包与修复后的同一操作。两台模拟器验证草稿与附件保留，清空后仍可编辑。
- 图片补充仍待复测。对照 main-dev 的 bridge.py 第 1070–1084 行，文件以路径加入补充文本，图片另有 localImage。另查 agentteams-group/agentteams-harness-codex 的 main d37714c，native_input.py 与本地构建输入 SHA-256 相同，bridge.py 第 641–644 行仍用 saved_message 核对群补充。未调整 Worker、共享协议或服务器配置。

## F31 审查问题跨修订恢复

- 依据 Dashboard 96881f2 的 a2ui/protocol.ts 和 review-report-card.tsx，空 anchor 统一回退问题 ID，空复现和节点不填入草稿。补测发现页面恢复时 rememberSaveable 的输入参数不能验证已保存的修订，原有勾选可能带入新版本。按事件 ID 与修订 ID 划分保存状态，同版恢复保留勾选，换版恢复清空。两项 JVM 与两项设备回归均先失败后通过。
- 复查当前 main-dev 的 Codex 与本地 Harness 实现，未发现 review.report 生产路径。此轮为契约和设备回归，未用模拟事件补齐验收。

## F50 三端核对文件补充

- 07:34–07:36，同一 main-dev 管理员，Android 使用上述修复包，iOS dcefd06 与 macOS 5fa75dc 核心库各自独立登录、同步、读取和退出，Swift 编译在 Android 临时目录完成。两份 Swift 初始同步最新 50 条均无此文件，向前翻一页后找到。仅按补充 ID 和文件标记会匹配 3 条关联内容，按原消息引用再筛选，得到唯一对应回复。
- 核对账号、请求（房间、事件 ID、配文与 mxc）、附件 15 字节、回复（事件 ID、发送人、正文）和 accepted 回执 ID 共 5 份摘要，三端逐项一致。见 tests/file-steer/cross。该项是客户端数据对照。尚未取得同部署六组跨端界面操作的完整证据。
- steerFinal 构建、144 项 JVM、46 项设备测试通过，lintDebug 0 错误 9 警告。移除临时历史探针后 steerClean 复构通过。两个模拟器安装同一 Debug APK，SHA-256 为 8ad692423f6713c6faf8308c9f648cd901eee0feb7154f0eb2c43fb624db746d。

## F07、F11、F23、F44、F49 跨日历史和补充回执

- 12 月 13 日 07:42–07:47，Android 15、API 35，main-dev 的 dev-team，Team Admin。对照 01d3ab8 的 streaming-reply.png、原型和 Dashboard 96881f2 的 chat/format.ts。按原事件本地日期分组，日期标题留在首条消息的列表项内。历史加载六页后共 762 个事件、70 行可见消息，picker-day 显示昨天 15:11 到今天 00:39。跨午夜编辑、同日向前分页、单目标和多目标确认有设备回归。
- F23 对照 shared/lib/runtime_feedback.py 和 Codex 的 tool_progress.py。收悉通知、纯进度、预览和未完流式正文不作为拒绝后的答复。picker-accepted 显示 07:28 的普通文件补充，只有单目标且 Agent、请求和运行匹配的 accepted 才显示「已补充至当前轮」。picker-photo 显示 00:43 图片的 run_ended 及关联回复，仍需 Harness 修复后重测。
- F44 从附件菜单进入 dev-team 的「聊天附件」，选择 Paste-avatar.png，类型 image/png，29,553 字节，SHA-256 为 8a086201e7bb454d462ef90bc8e063728c00a5772c1453db549f9e6749665fc7。picker-file、picker-draft、picker-preview 和 picker-return 记录选择、预览和返回。离开再进入群聊后，配文、定向成员和文件仍在，测试通过界面移除图片并清空配文，未发送。测试源码及日志见 tests/team-picker。
- F49 在 AgentTeams_TalkBack_API35 的真实群聊用方向键聚焦，回听普通话「07:28 已补充至当前轮」，按回车打开阅读状态，目标 dev-team-tester 为已读。见 day-status、day-receipt、tests/talkback/tb-status.webm 和 tb-status-listen.wav。未授予电话权限，验收后还原常驻读屏关闭状态。重启验证时的安装摘要另存为 installed-at-reboot.txt。
- dayFinal 构建、144 项核心测试与 47 项设备测试通过，lint 0 错误 9 警告。两台模拟器和 Debug APK SHA-256 一致，前缀 91ea79de0938。仅开发并验证 Android，F31 和 F50 的外部验收条件未改变。

## F08、F23、F24、F44、F50 团队工作区文件引用

- 12 月 13 日 07:53–08:02，Android 15 API 35，两台模拟器连接 main-dev。原「从我的文件选择」保留附件发送能力。当前房间能唯一匹配团队时，附件菜单新增「引用团队文件」，沿用团队文件目录、搜索、列表、树和网格。勾选后保留文件名、原路径、大小和所属团队，支持逐个移除。个人文件仍按附件发送。
- 协议依据为 Dashboard 96881f2 的 src/lib/file-refs.ts、src/lib/a2ui/normalize.ts、chat/ChatRoom.tsx、chat/components/FileRefPickerDialog.tsx 和 collaboration-files/route.ts。读取受权列表的 root 和相对 key，发送 com.agentteams.file_refs.refs 和 Harness 可读的正文后缀。接收端也识别裸数组和旧纯文本格式，只在精确匹配时折叠。引用最多 20 项，Worker 引用只展示信息。预览和发送会复核团队、目录及文件名，文件访问仍由 Dashboard 鉴权。已补测冒用显示名、跨团队同名、路径越界、编辑恢复、引用和分组补充的载荷。排队保留同一载荷，本次没有再实发一轮排队。
- ref-menu、ref-two、ref-draft、ref-restored 记录选两张、撤掉一张、跨房间再返回。实际从 Android 向 dev-team 的测试 Agent 定向发送一次。ref-path、ref-preview、ref-response 记录唯一 m.text 的结构字段、原图和回复。无媒体 URL。原图 29,553 字节，配文未提供摘要，dev-team-tester 返回 SHA-256 前 12 位 8a086201e7bb，与独立下载一致。
- 第二台模拟器最初没有团队文件会话。首次连接成功后未恢复原预览，改为会话页持有预览状态，避免键盘出现时原行离屏丢失。使这台设备本次测试的 Dashboard 会话到期后再次点击预览，在对话框重新连接，自动显示原图。见 ref-connect、ref-connected。深色 1.3 倍字号下重新打开同一条引用、展开路径并预览，见 ref-dark-response、ref-dark-preview。已恢复浅色及 1.0 倍字号。
- tests/file-references/cross/final.log 保存跨端复测结果。iOS 04533d3 核心库解析后再编码，正文与原事件一致。macOS 5fa75dc 通过 RoomFeed 读取事件，以 WorkFile 下载对应团队文件，未验证其界面支持引用卡片。两端与 Android 的账号、请求、引用、文件和关联回复五项摘要相同。F50 仍缺同部署六组界面走查。F23 的图片确认和 F31 的真实审查报告仍需上游支持。
- refsFinal 构建和 APK 复装通过。147 项核心测试、48 项设备测试通过，lint 0 错误、9 警告。两台模拟器安装包 SHA-256 前缀 2021732883ba。真实服务专用验证程序和日志在本地交付目录中，未编进最终测试包。

## F14、F31、F39、F41、F42 带敏感标记的交付文件

- 12 月 13 日 08:07–08:14，Android 15 模拟器直连 main-dev，账号为 dev-team 管理员。向该团队 Leader 的双人私聊发送一次独立测试任务。要求生成 token-count.md，文件名用于触发提示，正文只有四个普通英文单词。没有在 Matrix 消息中写入凭据。以原有 21 条任务 ID 为基线。
- 协议依据为本机 main-dev 的 Controller（ea92bf80d 上的本地变更，运行镜像 98d433d68ffd）。internal/server/task_artifact_projection.go 第 18–47 行向原会话投递 m.notice，以 com.agentteams.attachment 关联验收消息。org.agentteams.task_artifact 带 sensitive、team、taskId、artifactId、version 和 name，不含媒体 URL。Dashboard 同部署 src/lib/a2ui/parser.ts 的 parseTaskFileWarning、chat/components/RoomAttachments.tsx、chat/attachment-card.tsx 和 task-node-artifacts.tsx 分别处理下载与查看确认。此行为以该部署实测为准。
- flag-before 仅有独立通知，flag-warning 已按发送人和父事件聚合。真实通知指向执行节点 exec-249d48869a71df3eb303dd3128f5196e，文件与目录记录完全相同。聊天不自动预览，只有 Agent 身份和团队、任务、来源或执行房间匹配才提供下载，忽略附带的媒体 URL。flag-picker、flag-saved 为系统选择保存位置和导出结果。下载使用受权 GET /api/v1/tasks/{taskId}/files 并带 team、name、artifactId、version。实测 22 字节，SHA-256 为 06a48abd77773e95f854996b2dacc34e455a1e1d8cd3156f0fc5021f88baf8ba，与清单一致。改用错误版本返回 409，没有回退到同名文件。
- flag-row、flag-confirm、flag-preview、flag-global 记录从交付卡进入所属节点、取消、再次确认、预览和工作台产物页。比照手机稿保留文件行尺寸和辅助字号，以警告图标及文字说明风险。系统保存界面跟随设备语言。列表已标记时确认前不获取文件内容。对未标记的普通文本按 task_files.go 第 186–198 行先检查 view=text 返回的敏感标记，最多检查首 32 KiB，增加一次预览请求。旧文本动态标记仅有契约测试。
- 只归档并删除本次测试新建的独立任务房间。再次拉取完整任务列表，与原有 21 条 ID 一致，节点文件列表返回 404。flag-after 显示原会话仍保留消息，失去任务归属后撤下下载入口。已按 SHA-256 校验后移除设备下载样本。实测代码与日志在 tests/flagged-delivery，未编入交付 APK。
- flagFinal 构建、150 项核心测试、50 项设备测试通过。lint 0 错误、9 警告，含依赖更新、调试包明文连接、allowBackup 和位图 API 建议。两台 API 35 模拟器与交付 APK 的 SHA-256 前缀均为 8f052e701945。复核 Codex Harness main 仍为 d37714c，Dashboard 的 review.report 定义仍标注消费侧先行。F23 图片回执、F31 真实审查报告和 F50 三端同部署界面验收仍待验证。

## F37、F50 双角色登录与 #1853 任务回溯

- 12 月 13 日 08:17–08:42，沿用 main-dev 的 Controller 98d433d68ffd、Dashboard local-20261213011936 和 Codex Harness local-20261213011012。见交付目录 role-ui.html 和 tests/role-ui。Android 15 API 35 用 3985ee1 验证普通成员，管理员复测用 SHA-256 前缀 ac5c9ca31c9a 的 APK。iOS 26.3.1 取 90bc9d6 快照在专用模拟器用 XCUI 登录、导航并退出。macOS 27.2.1 取 5fa75dc 生产登录逻辑与 SwiftUI 视图，切换选择状态后离屏取图，未验证鼠标操作。所有探针在 Android 构建目录，未修改 Apple 工作区。对照结论只覆盖这些版本。
- 第 1 组。普通成员只加入 dev-team，可见 4 个 Worker、6 个任务，无助手私聊，个人目录为空。三端「工作台 → 我的文件」可见团队知识、项目、报告、任务和聊天附件目录。iOS 把无权列出 Manager 显示为部分数据不可用，见 member-ios-permission。Team Admin 可见两个团队、8 个 Worker、1 个 Manager、21 个任务。Mac 个人根目录截图少一行 ios-preview，任务列表包含子任务，手机看板按主任务收拢。测试账号已移除，Human 列表、房间成员和权限逐项与基线一致，见 cleanup.txt。专用 iOS 模拟器已删除。
- 第 4 组。三端均显示 #1853 完成、6/6，拓扑进入独立复测节点，查看概要、36 项文件和 AC8_repo_regression_pytest.txt，核对事件并返回同一协作房间。Android 拓扑含主任务。GET /api/v1/tasks/{id}/meta?team=agentteams-team 显示主任务 4 条历史加创建时间，当前 6 个节点共 31 条历史。revision_of 关联的旧执行 exec-fe1559bd4f772be1aa204f9a8ab21b61 另有 5 条阻塞过程，见 history.log。该版 Mac 的 Workbench.swift 展示主任务 4 条，iOS 的 TaskEventList.swift 汇集当前 36 条，Android 包含返工前共 41 条。
- Android 保留原有历史来源。节点加载中显示进度，加载后列明返工前条数，旧记录增加「返工前」前缀及独立读屏操作名，点击同名节点仍分别进入对应执行。time-events、time-revision、time-execution、time-back 记录正常启动 APK 的详情和返回原位置。沿用手机稿紧凑字号和 48 dp 热区。新增同名执行及加载阶段的 Compose 测试。
- 08:33 在临时测试内用 performClick 点击长记录时发生一次 SnapshotStateObserver 并发异常，见 observer-failure.log。系统点击重跑、独立启动正式调试包点击同一项并返回都通过。尚未定位并发原因。临时登录文件与主应用共用了 Keystore 别名，首台模拟器随后需要重新登录，已重连 Matrix 与 Dashboard，见 time-verified、time-main。后续探针需隔离应用身份或密钥。第二台登录有效。
- Xcode 测试构建期间磁盘耗尽，08:20 OrbStack 因 StorageFull 停止。只压缩本工作区可复原的旧中间 APK，08:22 恢复原有栈。08:35 再次核对 21 条任务 ID 和状态摘要、两团队、8 个 Worker、1 个 Human 与 19 个已加入的房间，见 after.log。启动时 Manager 模型检查一度报网络错误。08:41 从 Android 发到仅有本人和 Manager 的会话，收到 ANDROID_RECOVERY_0841，见 time-sent 和 time-manager。原有 Trace Collector 写入目录权限错误在中断前已有，未更改服务配置。
- timelineFinal 构建通过，150 项核心测试、51 项设备测试全部通过，lint 0 错误、9 个警告。两台设备安装包与交付 APK 的 SHA-256 一致。F23 的图片补充回执与 F31 的真实审查报告仍待上游支持。

## F41、F42、F43、F48、F50 同一批文件与导出返回

- 12 月 13 日 08:43–09:00，main-dev，Controller 98d433d68ffd，Dashboard local-20261213011936，Codex Harness local-20261213011012，Team Admin 账号。见交付目录 file-ui.html、tests/file-ui/comparison.txt 和 cleanup.txt。核心库、客户端与探针均在 Android 工作区构建，未修改其他客户端。iOS 用 90bc9d6 的隔离工程，macOS 用 5fa75dc 的 SwiftUI 视图。
- F50 第 5 组。以个人根目录已有的 draft-pr-body.md、此前从历史消息保存的 Paste-avatar.png 和 dev-team #185 的实现节点 index.html 为样本。另通过 PUT /api/v1/humans/{human}/files/{filename} 上传两页 PDF 与中文 PPTX。校验五个原件的字节数及 SHA-256，服务端、Android 系统导出、iOS 下载临时文件和 Mac 的 WorkFile.read 原件全部相符。节点 HTML 与个人任务文件副本也一致。两份临时文件核对字节后移入个人回收站，未清空回收站。递归列表恢复至原有六个文件及大小。模拟器仅移除五份哈希相符的本轮下载。
- Android 15 API 35，71fbdab 导出 PDF、PPTX，中间调试包 3a65f1fbdacd 导出 Markdown，最终包 d6ca80330a1b 复测五种预览和翻页，导出 HTML 和 PNG。手机预览保留返回、原件下载和当前页码，长文件名换行。对照 docs-root 至 docs-clean，退出文件预览后原行仍选中。Android 按执行节点展示该任务的两个文件，iOS 主任务下合并九个文件并标注节点，Mac 选择相同执行节点列出两个文件。
- iOS 26.3.1 独立模拟器，XCUI 通过登录、我的文件、PDF 和 PPTX 第二页、Markdown、历史图片、产物 HTML 及退出，耗时 77.345 秒。采集分享前的临时文件摘要，见 ios.sha。已删除本次的专用模拟器。macOS 27.2.1 通过状态切换打开文件浏览与预览，在测试窗口内投递鼠标事件翻页，并从产物页点击团队、执行节点和 index.html，见 mac-html.log。Mac 离屏截图缺少 PDF 正文和部分 WebKit 图层。另取 PDFKit 当前页缩略图，日志记录两次页码和文本长度。PPTX、HTML 用 WKWebView 实际渲染区域截图。未验证 Apple 的系统导出面板、两端各自从历史消息执行保存的全流程及 Mac PDF 窗口最终合成。
- F48。导出返回后两次出现账号刷新连接中断。doc-issue 为原英文异常，doc-notice 为改后中文指引。保留网络中断、超时、服务地址与 API 权限错误的区别。doc-off、doc-online 为第二台设备飞行模式及恢复。MockWebServer 在复用连接收到请求后、响应头返回前断开，GET /api/v1/me 原先抛 EOF。允许普通 GET 走 OkHttp 已有的连接失败恢复逻辑，Trace 独立超时和取消机制保留，POST 和 PUT 等写操作不启用传输层重试。测试确认刷新在新连接成功，POST 注销请求只发一次，原有写入中断测试继续通过。见 docRetryRed.log、docRetryGreen.log。真实服务两次系统导出返回后未再出现刷新错误，未直接观测真机网络层的重试次数。
- docRecovered 构建成功，152 项核心测试、52 项设备测试通过，lint 0 个错误、9 个警告。两个模拟器与交付 APK 的 SHA-256 同为 d6ca80330a1b3f753785b256f35530967398c21330e71c02914437046a3a5fd9。F23 图片补充回执与 F31 的 review.report 仍需真实上游事件复测。

## F45–F47、F50 同一任务的取消、归档、恢复和永久删除

- 本轮使用本机 main-dev 的 dev-team 管理员和真实 Codex Harness。只在管理员与 dev-team-leader 的双人会话创建 AndroidQA-Life-0905。初始 21 条任务记录，新增主任务 task-f13d983a7b0831f8b1de7c64311f8cd1 和两个节点。第一步 write_life 已完成，第二步 test_cancellation 运行中。归档后 Controller 返回 can_delete=true，Android 仍禁用删除并保留恢复。恢复后 Android 填写 F50-Life0905-keep-result 取消，主任务和第二步 cancelled，第一步仍 completed。此处验证任务状态，未验证运行中的工具进程立即退出。
- Controller ea92bf80d 的 internal/server/task_room_archive.go:200–253 和 task_room_file_cleanup.go:26–84 分开校验房间权限与任务状态。Android 依据 task_meta_commit.go:724–729 的终态集合检查直接绑定记录及同团队 main_task_id 关联项，排除来源房间。同步不完整、权限变化或存在活动任务时禁删。删除确认列出房间 ID、受影响任务及不可恢复提示。归档列表在唯一主任务可用时显示标题与「任务与产物」。
- 对照 Dashboard 的 room-archive.tsx、matrix-api.ts，Tuwunel f60e115 的 src/api/client/room/archive.rs:117–166 及 Controller 的 task_room_archive_live_test.go:158–164。POST /api/v1/task-rooms/{room}/archive 或 unarchive 后 GET 同房间 archive 确认。POST delete 前复查权限，响应必须有布尔值 deleted=true，failed_to_kick_users 非空时显示未移出人数。缺失、错误类型及部分失败回执由协议测试覆盖，未在真实房间制造失败。
- 再归档后 iOS 90bc9d6 在专用模拟器通过 XCUITest 回看历史、任务与拓扑，确认恢复。macOS 5fa75dc 用 Workspace 读取同一任务并再次归档，SwiftUI 离屏渲染，未手动点击。Android 会话自动先恢复输入，再切回只读。iOS 文件走查首次点击节点行中部未进入，重试点击文字后成功并退出登录，专用模拟器已移除。Android 通过系统保存面板导出 life.md，和 iOS 预览文件、Mac 下载内容同为 8 字节，SHA-256 均为 af8992ddd9b4a4686df0e061befb156c72e99716f1e3fdcd82a81e00b21edfb3。
- Android 永久删除前复核该独立房间仅含上述 3 条。删除后归档列表为空，六次查询 meta、files 均返回 404。原有 21 条记录的 ID、状态、团队、房间一致。已清理本轮导出副本。未清除来源私聊的历史消息。Apple 两端未分别发起取消和删除操作。
- captures/20261213/lifecycle.html 汇总三端对照，tests/task-lifecycle 保留接口、摘要、设备权限和测试结果。lifeFinal 用于取消和跨端切换，lifeActions 增加归档任务标题和产物入口，复测预览、导出、永久删除与刷新。构建通过，核心 155 项与设备 53 项通过，lint 0 错误、9 警告。两台 API 35 模拟器安装包摘要前缀 f676ec704422。

## F15、F23、F24、F50 助手补充与排队之间的流式正文

- 12 月 13 日 09:21–09:29，main-dev，dev-team 助手，仅管理员和 Leader。Android 15 API 35、iOS fd4ad24 专用模拟器、macOS 5fa75dc 各发起独立的对话任务，运行时补充结尾标记并单独排队下一条消息。Android 实操，iOS XCUITest，Mac 显式指定 Leader，驱动实际 Workspace.send 和 enqueue，SwiftUI 离屏渲染，未按实体键盘。三轮前后任务数均为 21。
- 每轮核对 com.agentteams.execution.message_run_id 对应原始请求、group_control 的目标及 run_id、group_control_ack 以 request_event_id 确认 accepted。Android、iOS、Mac 各自出队仅一次，分别比 completed 晚 14、50、18 ms。三份终稿分别再晚 463、870、426 ms，回复引用对应补充。各自最后可查的 m.replace 指向预览根，m.new_content 与终稿相同。下一轮独立回复精确为 NEXTAND19、NEXTIOS19、NEXTMAC19。三端再打开 Android 这一轮，iOS 的排队请求仍在终稿上方。iOS 观察时一次登录 429，等待重试后通过，未重发请求。专用模拟器已删除。
- 修复前 Android 将终稿挪到先出队的消息下方，见 flow-before 和 flow-jump。对照本机 main-dev Dashboard src/lib/chat-ir/assemble.ts:697–717、838–840 及同目录 assemble.test.ts:66–135，Codex tool_progress.py:141–155、265–272。按已知 Agent、run、话题、supplement_event_id 合并流式纯文本，保留首个预览的列表位置和键。仅显式 answer_segment 按换行拼接，临时确认不拼入。保留真实终稿 ID、修订、定位与引用关系。未明确标记分段且无终稿的独立输出仍分别保留。
- 两项 JVM 用例先失败。首次修复误合并无分段标志的两个停止片段，原回归捕获后收窄匹配，再补不同补充目标隔离测试。flowNative 构建通过，158 项核心、53 项设备测试通过，lint 0 错误、9 个警告。两台模拟器安装包 SHA-256 前缀 195e8165b68e。flow-first 至 flow-durable 覆盖接收正文、排队释放与终稿位置，flow-again 和 flow-dev 分别为退回重开及另一台设备冷启动。见 captures/20261213/assistant-flow.html 及 tests/assistant-flow。此次真实补充为文本，F23 图片回执、F31 审查报告仍需真实服务复测。

## F01、F02、F48 Matrix 限流提示与同步退避

- 本地 main-dev 09:28，跨端独立观察程序登录 Matrix 返回 429，iOS 观察账号登录也收到「请求过于频繁，请在 5 秒后重试」。随后合并读取三组事件，iOS 观察重试成功，未再次投递。Android 代码原先会提示检查服务地址和路径前缀，后台同步始终等 3 秒。两项契约测试先失败，见 tests/limitRed.log。
- 对照 main-dev Dashboard src/lib/matrix-api.ts:176–222 和 matrix-api.test.ts:26–87。遇 HTTP 429 或 M_LIMIT_EXCEEDED 时优先读取正数 retry_after_ms，兼容数字字符串，其次使用 Retry-After 的正整数秒，缺失时按 30 秒，最大 5 分钟。登录不标错地址或密码，提示向上取整的秒数，保留输入并仅在用户点击后重试。同步协程等待解析出的毫秒时间，原有非限流网络重连间隔不变。
- limit-preview 是 API 35 Compose 设备表单测试的截图，使用测试回调验证提示及不自动提交密码。limit-online 与 limit-dev 为两个模拟器冷启动连接真实 main-dev。未刻意触发 Android 登录或同步限流。limitFinal 构建成功，核心 160 项、设备 54 项通过，lint 0 错误、9 警告。两台设备安装摘要前缀均为 0221463ef78c。
- F23、F31，09:33 只读核对 agentteams-group/agentteams-harness-codex 最新 main 5125cc5。client.py:188–196、bridge.py:1070–1084 仍为图片附加 localImage，native_input.py:40–52 的 saved_message 仍只匹配单段 input_text。bridge.py:687–698 与 1717–1720 仍在结束时对未确认的群补充返回 run_ended。native_input.py、tool_progress.py、client.py 与本机构建输入逐个 Git blob 相同，bridge.py 有工作区检查差异。未修改或部署服务端。该提交 src 未找到 review.report，本机 Dashboard src/lib/a2ui/protocol.ts:134–139 仍标消费者先行。tests/codex-main-check.txt 每个文件按新 main、d37714c、本机构建输入的顺序列出 Git 对象 ID。

## F07、F30、F40、F43、F50 团队原图、配文和保存

- 12 月 13 日 09:38–09:54，沿用 main-dev 同一 Team Admin、dev-team 及 Codex Harness，任务总数保持 21。Android 15 API 35 的 40b2f87 实测定位、发送，groupFinal 复测保存。iOS 763645e 独立 iPhone 17 模拟器通过 XCUITest，macOS 5fa75dc 使用临时 Workspace 与离屏 SwiftUI。构建和证据在 Android 工作区，未改其他端。见交付目录 group.html 和 tests/group。
- F50 第 3 组。Android 在群聊点回复跳回文件引用，选团队现有 Paste-avatar.png 并定向发给 tester。iOS 从相册选择同一原件，Mac 从 Android 原事件读取后引用发送。三条 m.room.message 各有 m.image、文件名、配文和媒体地址。分别从 Matrix 下载，均为 29,553 字节，SHA-256 前缀 8a086201e7bb。Android 从 Mac 引用跳回原图，iOS 搜索 CAPAND0938 高亮同一事件。tester 的 OKAND0938 仅是普通回复。共享 Worker 仍处于自动允许模式，本轮未调整策略，尚待结构化提问或审批及其关联回执。
- F43。对照 lime-mobile.png，原先预览仅能下载，现在聊天原件预览底部保留下载，新增黄绿色「保存到我的文件」及团队菜单。消息行在常规宽度缩成一排，空间不足换行。确认敏感产物、权限拒绝、下载超出预览上限与已保存的副本均不提供原件保存入口。保存复用已加载原件，未打开预览时沿用 Matrix 下载。对照 main-dev agentteams-controller/internal/server/human_files_handler.go:1140、1362 和 macOS Sources/Core/Work.swift 的 confirmCopy，个人 PUT 返回路径或字节数不符时提示核对，避免误报成功。对应失败测试见 gReceiptRed.log。
- F50 第 5 组。Android 从预览分别保存 Mac 与 iOS 的图片，iOS 从 Mac 图片预览保存并打开，Mac 用 copyTarget、uploadCopy、WorkFile.read 保存并重新读取 iOS 图片，未人工点 Mac 保存按钮。Android 从「工作台 → 我的文件 → 聊天附件」打开两端副本。Controller 回读四份文件全部与原件相同，复核路径和摘要后仅将本轮四个副本移入回收站，列表及大小恢复原有六项。iOS 通过「下载或分享 → 保存到文件」导出，核验 On My iPhone 中的原图，重试通过并登出，专用模拟器已移除。Mac 点击下载打开 NSSavePanel，测试进程直接确认时发生 AppKit 异常，改为窗口内按键后无导出文件，仍待验证。
- groupFinal 构建成功，162 项核心测试与 55 项设备测试通过，lint 0 错误、9 警告。两台模拟器上安装的 Debug APK 摘要前缀均为 4d0e7b8eff8a。保留 TalkBack 和中文 eSpeak，常驻读屏开关关闭。

## F31、F50 运行协议版本与历史图片导出复核

- 12 月 13 日 09:55–10:02。Dashboard main 1e6a960 的 src/lib/a2ui/protocol.ts:170–176 和 parser.ts:165–196 分开解析字符串版本、旧版 payload 和当前版顶层字段。原来 Android 会把数字、布尔、数组或对象版本按缺失处理，且新版卡片可能被嵌套旧结论覆盖。两项契约测试先失败，见 tests/group/reviewVersionRed.log。修复后未知版本回退原文，缺省、null 或字符串 0 按旧版读取。字符串 1 只采纳审查块顶层结论和问题。
- dev-team 最近 150 条原始事件含编辑，检查 m.new_content 后统计到字符串版本 1 的思考 10、工具调用 8、正文 3、错误 2，见 tests/group/versions.log。两台 Android 15 API 35 模拟器复测群聊、执行摘要展开、本人和成员头像。未找到 review.report 生产者，Dashboard protocol.ts:135 仍标注消费侧先行。Codex Harness main 5125cc5 的 saved_message 仍只匹配单条 input_text，F23 和 F31 保留待验证。
- F50 第 5 组补证。基于 macOS 5fa75dc 的原始 FilePreview 和 main-dev 账号，在 Android 构建目录创建独立应用窗口。两次用系统下载面板保存 iOS 发布的历史图片。第一次选择了不同于脚本预期的临时目录，实物逐字节比对通过。第二次统一目标目录后自动校验、截图和退出成功。两份导出和 Android 原件均为 29,553 字节，SHA-256 均为 8a086201e7bb454d462ef90bc8e063728c00a5772c1453db549f9e6749665fc7，与 iOS 导出相同。见 group.html、tests/group/gb-mac.log 及 mac-downloads.txt。此结果补齐图片系统导出，不推断 Apple 每种文档都经过系统面板。
- reviewVersion 构建及 164 项核心、55 项设备测试通过，lint 0 错误 9 警告，两个安装包 SHA-256 前缀 43fa63de6433。未改其他客户端或共享策略。

## F45–F47、F50 Mac 发起取消与删除，Android 同步更新

- 12 月 13 日 10:04–10:16。main-dev，Android 15、macOS 5fa75dc、Codex Harness，沿用 dev-team 的管理员账号。见 mac-cycle.html 和 tests/mac-cycle。只在 Android 构建目录生成本地测试程序，Mac 用 WorkItemRecord.canCancel、APIClient.cancelTask、RoomOperation.allowed 和 Workspace.changeRoom 驱动实际客户端请求及 SwiftUI 视图。未手动点击 Mac 破坏性操作菜单。
- 共享协议问题。发到 dev-team Leader 双人会话的两次新建请求均未产生任务。检查 Matrix /messages 和 Leader 原生会话的事件关联，09:06 成功的一轮有对应 Task input references，10:05 的两个 m.text 只见事件 ID，工具报 choose an inputId supplied by the framework。检查 main-dev 容器 /opt/agentteams/codex/src/agentteams_codex/task_protocol.py:54–66、bridge.py:1092–1103、1164–1180、managed_matrix.py:97–113、396。普通会话把引用附加到 instructions，无提及的群聊经 leader_intake 可把当前 inputId 加入消息上下文。确认仍为 21 条后从 dev-team 无提及群聊发送，观察到对应引用并成功新建。未伪造 inputId、重置会话、修改 Worker 或改变发送协议。见 private-refs.log 和 team-refs.log 的字段计数，不据此推断所有私聊都会失败。
- 独立测试任务 AndroidQA-MacLife-1004。首节点交付 life.md，第二节点执行中。Mac 取消回执为 applied，Android 拓扑自动显示 1/2 已完成，主任务和第二个节点已取消。未验证工具进程立即退出。两端都从归档房间读到 MAC1004，Mac 多次回读 7 字节摘要相同。
- Android 353c683 停留在详情时，另一端归档后超过一次 15 秒前台刷新周期仍显示归档按钮，见 mcycle-stale-confirm。旧逻辑只在房间 ID 改变时查询权限。现在按关联房间的归档记录更新权限，废弃旧确认框。中间包 bb89d947c5aa 先移除按钮导致页面上跳，最终包在核对期间保留禁用按钮。mcycle-before-restore 至 mcycle-after-archive 两个方向均在原位置切换，未点击 Android 确认。补充列表和单房间状态的连续响应契约测试。
- 删除前再次核对独立测试房间、3 个测试 ID、成员、权限、两个取消及一个完成的状态、仅一份自建文件的版本摘要，原 21 条任务不属于该房间。Mac 删除后 3 组 meta 与 files 均为 404，归档列表为空，原任务 ID、状态、团队、房间不变。Android 收起操作，提示返回看板。保留来源会话历史。
- mStable 构建成功，165 项核心测试与 55 项设备测试通过，lint 0 错误 9 警告。两台模拟器和 Debug APK 的 SHA-256 前缀相同，均为 f4eadc856411。

## F45–F47、F50 iOS 从取消到删除与 Android 同步

- 12 月 13 日 10:18–10:27。Android 15 API 35 的 mStable 包，iOS 37471f8、iPhone 17 模拟器 26.3.1，main-dev、dev-team、Team Admin、Codex Harness。Android 工作区构建目录内独立运行 iOS XCUITest。对照见 ios-cycle.html、tests/ios-cycle。没有修改其他端工作区。
- Android 从团队群聊创建专用任务 AndroidQA-iOSLife-1018，经任务卡进入详情。第一节点交付 life.md，第二节点运行时从 iOS 填写 F50-iOSLife1018 并确认取消、归档。Android 前台同步后显示取消原因，已完成 1/2，第二个节点取消，底部操作变成恢复。归档回看可见原消息，历史中仍有执行中标记，未推断工具进程退出时间。
- iOS 首次回看登录遇到 429，重试后点击拓扑图的首个匹配按钮未进入详情，改点拓扑页下方节点列表的标题，验证节点概要和产物。两端打开同一已完成节点，预览均为 IOS1018。iOS 临时预览文件 7 字节，SHA-256 与 Controller 文件版本一致。恢复和再次归档均通过，Android 原位置显示对应操作。
- iOS 确认永久删除前，逐一核对自建房间 ID、任务 ID、两个节点 ID、四名成员、归档权限、文件名称及摘要。删除后三个 ID 的 meta 和 files 均为 404，归档列表为空。Android 停留在详情页时已收起原操作并提示返回看板。原有 21 条记录的 ID、状态、团队和房间不变，来源群聊保留历史消息。iOS 测试账号已登出，临时模拟器已移除。
- 本轮只更新验收记录，沿用 mStable 的 165 项核心测试、55 项设备测试和 lint 结果。两台 Android 设备复核安装摘要前缀均为 f4eadc856411，保留 TalkBack_TfP 和 eSpeak，常驻读屏关闭。F50 第 3 组仍需 main-dev 普通提问以外的结构化请求和对应答复，未调整共享审批策略。

## F05、F16–F18、F33、F35、F40、F49 视觉与信息密度复核

- 12 月 13 日 10:29–10:45。Android 15 API 35，1080 × 2400、420 dpi，main-dev。见本地交付 density.html 的 14 组实拍和 tests/density。旧包 f4eadc856411，新包 3da928b73a04。比对 docs/previews/lime-mobile.png、设计规范 111–147 行，参照 [Slack 手机导航](https://slack.com/blog/productivity/simpler-more-organized-slack-mobile-app)、[Linear 视觉复盘](https://linear.app/now/behind-the-latest-design-refresh)、[Codex 手机端](https://openai.com/index/work-with-codex-from-anywhere/) 和 [Android 无障碍要求](https://developer.android.com/design/ui/mobile/guides/foundations/accessibility)。
- 保留 12/18sp 正文、11/16sp 辅助字、54dp 列表行和 28dp 小按钮。主按钮文字 12.08:1，灰底辅助字 5.33:1，深色卡片辅助字 6.59:1。白底黄绿下划线 1.27:1 辨识偏弱，保留规范色、选中文字加深和选中语义。没有把少量会话或文件下方余白计为可回收空间。
- 群聊查看历史时，成员和返回底部入口合并，减少 48dp。滚动列表按运行、附件、普通消息区分复用类型。工具新增箭头和展开状态。短参数和值与复制同排，本例两行节省约 32dp。长结果按实际第八行省略情况展开。原测试在当前宽度恰好排满八行，修正为固定 300dp 和 351 字中文后，收起、展开及恢复高度通过。320dp、1.3 倍字体、深色暴露中间包接收人省略问题，最终允许换行，已验证成员名和操作完整。已恢复常规尺寸、字体与浅色。
- 四处搜索框共用冷灰底色、聚焦描边和语义标签，默认高度 64 → 48dp。真实检索 1853，键盘出现后结果可见。任务详情压缩栏高、进度块和元数据间隔，将两项会话操作合并至下一步卡片并允许换行，#1853 任务说明约提前 98dp。对照拓扑、产物分组和列表、个人文件与 Markdown 预览。
- 5556 的 dev-team 真实历史，dumpsys gfxinfo，每轮三组往返滑动，单程 742px、510ms，间隔 350ms。首批旧版 P95 150/85/97ms，新版 57/44/57ms。重新安装交叉复测，旧版 38/38/81ms，新版 32/34/23ms，最后三轮卡顿比例 7.38%、8.66%、4.28%。宿主机负载和预热不同，不作因果推断。仍有超出 60Hz 帧预算的帧，未验证真机 Release 持续滚动和新版 TalkBack 朗读。
- densityWrap 构建、165 项核心测试、58 项设备测试通过，lint 0 错误、9 警告。搜索高度和短字段并排测试在旧包先失败。未改协议和其他客户端。本轮不变更 F23、F31、F50 验收状态。

## F23、F36、F40、F49 选中状态、可用宽度与真实回执复核

- 12 月 13 日 10:46–10:55，main-dev。见本地 density.html 第 15–19 组及 tests/space。旧包 3da928b73a04，交付包 e3f8c29606ca。浅色页的 2dp 选中线在白底上从 1.27:1 提至 3.44:1（#80931B），主按钮保持 #DAEE7B / #22252A，深色指示线保持 #DAEE7B。设备测试读取实际渲染像素与背景比较。
- F36 拓扑独占一行的节点在中心线两边最多利用两列宽度，#1853 标题由截断变成两行完整显示。并行节点、连线中心与适配宽度已对照。窄列、缩小或更长标题仍可省略。
- F40 个人和团队根目录将搜索与刷新合并到根目录行，列表再提前约 48dp。子目录保留独立可滚动路径。实测进入聊天附件、切换 dev-team 并返回个人目录、回根目录，320dp、1.3 倍字体、深色模式下搜索提示完整，已恢复设备设置。测试覆盖三控件高度至少 48dp、横向不相交及清空搜索。
- 构建、165 项核心测试、61 项设备测试通过，lint 0 错误、9 警告。三项新测试在原实现上均失败。Android 15 两台模拟器安装摘要一致。5556 最终包加载 dev-team 历史后用 gfxinfo 复核，每轮三次往返、单程 742px / 510ms，间隔 350ms。三轮 P95 为 48/34/44ms，卡顿帧 36/280、20/297、26/294。另存 7 秒录屏。比上一轮后半组更慢，仍有掉帧风险，未做真机 Release 性能验收。沿用此前 TalkBack_TfP + eSpeak 中文语音走查记录，新布局未重录。
- F23 只读复核已有 dev-team 图片补充。Matrix 事件摘要 5430ca9f7fd3b8db，com.agentteams.group_control / steer / m.image，29553 字节，单目标 dev-team-tester。使用 Matrix 事件与 context 接口核对，同一发送者在 19504 和 19520ms 后返回含相同 supplement_event_id 的回复事件，在 19934ms 后返回匹配 request_event_id、run_id 的 com.agentteams.group_control_ack，状态 rejected / run_ended。日志仅保留类型、摘要和时序。
- 本地 Codex Harness local-20261213011012 的 src/agentteams_codex/bridge.py:1406–1418 入组，687–698 依赖 saved_message 判定已接收，1705–1711 在轮次结束时拒绝剩余项。已确认同一原生记录文件的 user 消息含 input_text、input_text、input_image、input_text 四段，native_input.py:40–52 与仅含一段文本的列表做全等比较，直接调用原函数未命中。上游 76da995 的 bridge.py:687–698、1423–1440、1729–1732 和 native_input.py:40–52 仍有这一群聊路径。检查结果与源码节选见 tests/space/checked.log 和 contract.txt。未代替 Harness 改写回执。F23 仍需修复后复测，F31 缺真实 review.report，F50 缺同部署结构化问答及回执，未变更共享审批策略。

## F15、F30、F48 群聊图片返回屏幕时复用已解码缩略图

- 12 月 13 日 10:57–11:02，main-dev，Android 15 API 35。原逻辑在 LazyColumn 回收图片行后再次进入时，从空状态重新请求 Matrix 原件并解码。改为在当前会话按 Matrix 媒体地址复用成功解码的位图，按分配字节数限制为 8 MiB，最近最少使用的优先淘汰。切换账号、房间或离开聊天页面不共享缓存，不写文件。保留敏感产物确认、下载和原图预览路径。首次加载仍取决于网络，未合并同时发起的请求。
- 旧逻辑下设备断言在图片重新进入时失败，修复后同一地址仅加载一次，换地址或缓存需要重新加载。新增协议测试覆盖 4 MiB + 1 字节时缩略图超过限制、原件仍可下载，校验两次 Matrix 媒体路径和登录凭据。核心测试 166 项、设备测试 62 项通过，构建通过，lint 0 错误 9 警告，两个模拟器交付包摘要前缀 c5d8c975d306。
- emulator-5556，dev-team 加载历史后，滑过 Mac 和 iOS 发来的两张图片。每组由最新消息开始，x=537、y=648 到 1650，反向返回，单程 500ms，间隔 450ms，三次往返。每组前后用 dumpsys netstats --poll 刷新，累加该 UID 前台 tag=0 的接收字节，gfxinfo 单独重置。预热旧版 287804、新版 193398 字节。随后三组旧版 e3f8c29606ca 接收 94320/102815/94320 字节，新版 0/10071/0 字节，合计减少约 96.5%。此统计含同步等流量，不推断每种会话的节省比例。P95 从 42/42/57ms 到 42/34/40ms，仍有掉帧，未做真机 Release 验收。见本机 density.html 第 20 组和 tests/thumb 的 8 份采样及录屏。录屏单独沿用上一轮 742px 滑动。
- 复测从群聊打开照片.png 原图 29553 B，系统返回后聊天区域像素摘要相同（1080 × 2000，左上角 0,260），回到底部正常。应用仓库、Dashboard、Codex Harness 远端 HEAD 分别为 01d3ab8、1e6a960、76da995，部署仍为 local-20261213011012，F23、F31、F50 待验条件未变。

## F10、F15–F18、F22、F23、F26–F30、F41、F49 聊天正文与过程层级

- 12 月 13 日 11:04–11:19，main-dev，Android 15 API 35。按用户本轮反馈调整设计稿的聊天字号和执行摘要样式。正文、聊天 Markdown、输入框和提问正文用 14sp，正文行高 21sp。保留页面列表 12sp、辅助文字 11sp 和 28dp 按钮视觉高度、48dp 操作热区。直接回复上一条时在成员名旁提供原消息定位入口，跨消息回复保留引用摘要。沿用原有同运行、同发送人、同话题、同补充的合并规则，不跨消息强行合并不同请求。
- 纯过程跟在同一 Agent 后时省去重复头像、名称和时间，收起为单行，成功不显示零失败。展开先看调用结果、耗时与失败原因，点调用查看参数和结果。混排时思考可按原顺序显示，单独思考仍可直接展开。设备测试复现切换思考后参数意外收起，改用每个步骤的稳定标识后通过。实拍见本地 chat.html 与 tests/chat/chatRead-tools.mp4。同一组两次调用含一次失败，第一层展开工具区由约 330dp 降至约 150dp，仅为该样本截图估计。另测 320dp、1.3 倍字体、深色，已恢复。
- 工具审批和提问的待操作状态保留风险、范围、选项和确认。收到最终状态后折叠为单行，可展开回看，不再提供提交入口。330dp 和 242dp 预览见 previews/compact-ask-*，使用独立设备组件样例，没有向 Matrix 注入事件，不作 F50 联调结论。预览入口已在交付构建之前移除。
- F23 真实回归。用 PHOTO_OK 搜索、分批加载、定位拒绝回执。取回后接收人为 dev-team-tester，配文 Reply only PHOTO_OK 未重复提及，图片 29553 字节可预览，再取回不会覆盖草稿，查看回复跳转到关联答复。已移除测试草稿，没有重发。修复草稿字节单位孤行、预览标题单个字母换行。标题 19sp 中间省略保留扩展名，复制文件名去除目录和控制字符，不应用本地写盘 150 字符截断，长 Markdown 文件仍可访问源码。
- chatRead 构建、166 项核心测试、67 项设备测试通过，lint 0 错误、9 警告。两台模拟器与 Debug 包 SHA-256 前缀均为 9606e4428dd7。复用上一轮 1002px 往返滑动，预热后三组 P95 为 31、42、32ms，卡顿比例 4.18%、6.65%、5.97%，仍有掉帧。未验真机 Release 或重新录制新版读屏。F23 图片拒绝回执、F31 真实审查报告与 F50 同部署结构化请求仍待验，未改审批策略。

## F10、F15、F26–F28 审批历史合并与搜索定位

- 12 月 13 日 11:20–11:32，Android 15 API 35，main-dev。按 Dashboard AgentTurnGrouper.ts 170–200 行、confirmation-card.tsx 166–184 行、runtime-approval.ts 41–49 行和 Codex Harness 76da995 的 bridge.py 1517–1547 行、mcp_approvals.py 27 行核对回执。仅修改 Android 消息展示。按已加载的可信 Agent、话题、上下文和请求号归并结构化答复及标准回执。保留原事件与搜索定位，处理 m.reference 和 m.in_reply_to。用户另写的说明、附件、不匹配的请求、未加载原卡的历史保留独立行。待审批卡继续显示操作和风险。
- 实际扫描当前 19 个已加入房间，103 页，17885 个事件。复读团队助手私聊和 #1853 任务房间中的 4 组真实记录，通过 Android 核心逐事件回放。12 条事件形成 4 张已允许卡，关联的 12 个事件 ID 均能定位。见本地 tests/approval-fold 下的 scan.log、shape.log、CardReplay.java 与 replay.log。F31 未找到真实 review.report，F50 两个团队群均无可用的结构化审批样本，私聊和任务历史不算团队群三端实时验收。F23 仍待 Harness 的图片补充回执修复。未更改服务、共享审批策略或其他客户端。
- 真实团队助手对话中，工具后紧接同一 Agent 的已处理审批和对同一消息的回复，工具和审批各占一行，保留最终回复旁的原消息入口。正文首行间距离按 1080 × 2400、420dpi、系统字体 1.0 的截图估算，从约 350dp 降至 155dp，仅代表本例。实测收起、展开、定位原消息、搜索 Codex approval 后自动展开查看答复和回执，见本地 chat.html。
- inlineChat 构建、167 项核心测试、69 项设备测试通过。lint 0 错误、9 警告。两个模拟器安装包 SHA-256 前缀 07a77aea41f8。历史事件回放未提交新决定。本次未重测真机性能和读屏。

## F10、F15、F16、F26–F28 人工答复前后的流式顺序及回执

- 12 月 13 日 11:33–11:43。重新 fetch 应用仓库 origin/main 为 01d3ab8，Dashboard HEAD 1e6a960，Codex Harness HEAD 76da995。Dashboard src/lib/chat-ir/assemble.ts 314–320、705–745、837–845 行区分临时文字、正文片段与实际答复时序。Codex tool_progress.py 148–152、264–271 行发送预览和分段标记，bridge.py 的 question_receipt 发送单个 ask_human 终态块。保留 Matrix 原事件和服务端状态判断。
- 先用已留存的两轮真实隔离环境 Manager 问答各 14 条 Matrix 事件做设备回放。测试数据来自此前 07:01、07:02 的 Android 与 Codex 交互，未在 main-dev 注入消息。中间版本在回放中将确认 PDF 的最终答复放到了选择之前，原因是预览总占用同一次执行最早的临时文字位置。现取同一发送者、话题中最近一次提问或审批之后的首段，没有该片段时保留最终答复本身的位置。普通排队仍按首段原位更新。先失败的用例见 tests/ask-order/askOrderRed.log 和 questionFoldRed.log。
- 仅在原问题已加载、源 Agent 和话题相符、单独的标准提问回执不带额外附件时收进原卡。相邻的本人标准答复保留在右边，省去自动生成的提及和答复前缀，附言及非标准消息保留原样。原问题可展开查看时间和回执，按回执 ID 定位会自动展开。设备回放验证两组问答的实际顺序、手动展开、原文定位和回执定位。回放驱动仅用于测试，已移出源码，见本机 tests/ask-order 和 chat.html。再次连接 main-dev 搜索展开历史审批，并回放同部署现有 4 组 12 条审批事件，全部匹配。
- askFinal 构建、169 项核心测试、70 项设备测试通过，lint 0 错误、9 警告。两台 Android 15 API 35 模拟器和 Debug 包 SHA-256 前缀 50643a59fe52 与回放时一致。在 5556 上定位团队助手 #1853 对话，滑动从 (537,648) 到 (537,1650) 再返回，单程 500ms，间隔 450ms，一组往返三次。每次重置 gfxinfo，首组预热后取三组。5554 同时跑设备测试时 P95 为 69/89/97ms。5554 测试结束后单独重测为 36/38/29ms，卡顿帧 34/319、31/293、21/331。两台均使用 SwiftShader，仍有掉帧，不能推定真机 Release 性能。
- F23、F31、F50 继续待验。main-dev Worker 仍为 local-20261213011012。dev-team 四个 Worker 当前 runtime.yaml 均为 allow，github-dev-team 未单独覆盖，runtime_control.py 的 mcp_approval 继承成员默认值，mcp_approvals.py 的 automatic_response 自动应答，不能仅凭生成的 config.toml 中 prompt 判断会出现新卡。未修改共享策略。问答回放不算同部署团队群三端答复。图片补充回执问题和真实 review.report 缺失仍未消除。

## F15–F19、F23、F49 长执行列表与历史顺序核对

- 12 月 13 日 11:44–11:56。用 core.jar 回放 main-dev 当前加入的 19 个房间、103 页、17,885 个 Matrix 事件。合并编辑后可见 1,380 次工具调用。按房间、发送者、运行、话题、补充事件和调用 ID 检查，未发现同一调用重复计数或原工具事件无法定位。最长 92 次。29 组超过 8 次的执行合计 722 次。12 条群控制补充在可见时间线上未发现关联步骤提前到补充前。dev-team 群的 7 条各对应一条回复。上述检查只覆盖已加载历史，不能据此认定图片已获 accepted。见本机 tests/tools-window/TimelineCheck.java 和 timeline.log。
- 对照设计稿的原位展开要求，超过 6 次调用时用最高 288dp 的滚动列表，全部条目按序可达，首屏优先定位正在执行或搜索命中的步骤。其余沿用原布局。保留独立展开、思考切换、复制和 48dp 点击区域。点开靠下的条目时将其移入视野，失败仍展示错误摘要。92 项设备回归在旧版无法显示进行中的最后一步，现能回到第一步、跳转中间步骤并保留展开详情。另测重复 ID 和靠下的失败项。
- emulator-5556，Android 15 API 35，1080 × 2400，420dpi，1.0 倍字体，Debug。搜索 comprehensive test report，分批加载至 12 月 12 日 11:46 的 dev-team 群消息。真实 46 次调用含 10 次失败，展开后可看到下面的回复，滑动列表、打开搜索拉取请求的失败详情、查看参数和结果、再收起。另将同一组 96 个实际块传给测试组件交替安装复测。两版各两组，每组 5 次去掉第一次预热，测试框架点击至空闲中位数 343.5ms → 124ms，初次可见列表组合条目数 46 → 6。耗时含测试框架，不等同真机帧率。群聊实拍和单独组件截图已在本机 chat.html 分开。测试驱动已移出源码，设备临时事件文件已删除。
- toolWindow 构建、169 项核心测试与 72 项设备测试通过，lint 0 错误、9 警告，两个模拟器与交付 APK 的 SHA-256 前缀均为 486d76098fd0。此次未重录 TalkBack。origin/main、Dashboard、Codex Harness 仍为 01d3ab8、1e6a960、76da995，服务 local-20261213011012 未变化。F23 图片回执、F31 审查生产事件及 F50 同部署团队群真实人工决策仍待验证。未改动部署配置。

### F49 长工具列表读屏补测

- 11:56–11:58，emulator-5556，Android 15，已安装的 486d76098fd0，TalkBack_TfP 和 eSpeak。回到 dev-team 上述 46 次调用的真实群聊。Tab 从「查看思考」进入首项，回听录音确认读出「获取任务上下文」、失败、63 ms、HTTP 404 和错误内容开头。回车展开详情，回车收起，再用 Shift + Tab 经「查看思考」回到摘要，焦点提示包含 46 次调用、10 次失败。再次回车收起列表，Shift + Tab 回到最终回复，听到已收起及英文正文开头。未验证全部 46 个条目的完整朗读。
- 本机 chat.html 可播放 tests/tools-window 中的 tb-longtool、tb-longback 两段模拟器 WebM 及增益 22 dB 后限幅的试听 WAV。结束后已将该模拟器常驻读屏服务、无障碍总开关和触摸探索恢复为 null、0、0，保留已安装应用与中文语音引擎。

## 2026-12-13 移动端界面对齐复测

Android 15 API 35，AgentTeams_TalkBack_API35，main-dev 本机既有登录。自 5e104b1 起的改动仅在 android/，协议与投影 2f2f516，客户端 0d08a58。对照 12 月 13 日指南 14 页及 iOS 9d42823 的 ConversationTasks.swift、ChatView.swift。Controller 的 project_handler.go 在 source_room_id 为空时取 reply_route.target_session。保留现有 15 秒前台刷新，任务更新按 team、project、task 和来源房间隔离。未改 Controller、Harness 或部署策略。

本地证据在 captures/20261213/aligned/，保留原批次交付件。截图来自本次多轮构建，final 前缀为最终安装版本。最终 Debug 包 SHA-256 为 7dba91abd4152a343a4bb02bf113c7d61053c5803f511f3fa57fae3dc68aa2d3，与设备回读一致。

| 编号 | 本轮结果 | 证据与尚未验证的场景 |
| --- | --- | --- |
| F01–F06、F11 | 已实测冷启动、助手与团队组合头像。Debug 和未签名 Release 的应用名及图标资源已核对 | groups。未安装未签名 Release，普通成员与管理员切换沿用前轮结果 |
| F07–F12、F14–F15、F19 | 私聊正文无重复身份栏，本人回执在下，执行耗时匹配轮次，保留 0 秒。引用去重、取消编辑恢复草稿、历史位置有测试 | finalChat、ConversationTest、InteractionCardTest。新一轮首段时延、断线重发和面板遮挡时远端已读变化待实测 |
| F16–F19、F22–F25 | 已实测一行统计、查看思考、展开工具。运行中停止和摘要分开响应，排队移入加号。失败仅在展开单步时显示原因 | dmdetail 与设备测试。未向运行中的共享任务发停止或补充，待在专用轮次联调。此前 F23 图片回执差异仍保留 |
| F08–F09、F29、F49 | 输入区原位录音、取消还原已有草稿，输入栏与末条消息未跳动 | vDraft、vBusy、vCancel。设备端识别和本地转写均接入主动发送，真机语音、连续点击与接收端仅一条仍待验证 |
| F13、F20–F21、F31 | 实测灯泡拖动、收展、任务列表、文件分页、详情返回。进度提醒已覆盖首次基准、子任务更新、不同房间清除与归档 | panelNew、roomfileslive、TaskTimelineTest。未观察到同进程真实任务进度变化，review.report 仍缺真实事件 |
| F26–F28、F30–F32 | 关联图片支持缩略图选择，原图适配时可横滑切换。预览增加系统分享原件 | 多图和跨端并发决策待真实样本复测。草稿沿用单附件选择 |
| F33–F39、F45–F47 | 任务操作固定在三个标签旁。完成样例仅见归档。定位来源曾被原任务面板遮挡，现已独立保存跳转状态。修复切标签时旧内容残留，连续轮换六次并核对截图 | finalTask、more、run1 至 run6、finalEvent、finalLocate、finalBack、finalRoomReturn。未对共享任务执行取消、归档或删除 |
| F39–F44 | 复用现有 PPTX 渲染器。两份文件分别在模拟器中翻至第 21 页，检查首页、目录、第 3 页、末页、放大、适配及回退。实际会话文件列表翻页找到两份，预览并下载原件后分别与本机样本比对 SHA-256 一致 | 27115、33036 系列为设备端渲染检查。decklive2、deckoriginal、decks.txt 为真实会话文件入口。其余入口逐份复测、外部分享接收方和权限变化待验证 |
| F48–F50 | 约 316 dp 宽、深色、2 倍字号下图标移至第二行右侧，已恢复原系统设置 | smallBig。尚缺本轮读屏、弱网及同部署三端联合回归 |

最终回归通过 172 项核心测试和 76 项 Android 设备测试。Gradle 的 :app:testDebugUnitTest、:app:assembleDebug、:app:assembleDebugAndroidTest、:app:assembleRelease 和 :app:lintDebug 成功。设备用 adb 覆盖安装并直接运行 AndroidJUnitRunner，保留既有登录。lint 0 错误、9 警告，涉及依赖版本、调试明文连接、allowBackup 和位图 API。apksigner verify 通过。构建与设备记录见 b10、lastcheck、devFinal、lint-results-debug.txt。
