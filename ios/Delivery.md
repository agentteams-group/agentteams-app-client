# iOS 交付与验收

基线 01d3ab8。验收条件见 [分阶段交付](../docs/app-client-delivery-plan.md)。已检查五张视觉稿，在 393 × 892 浏览器操作原型，核对折叠、审批、提问、补充、拓扑、事件、文件翻页与保存。示例只用于视觉对照。

|编号|能力|基线差距|iOS 进展|
|---|---|---|---|
|F01|配置连接|字段错误与重试|实测无效端口、Matrix 连接拒绝、账号拒绝、Controller 前缀错误，正确部署前缀有契约测试|
|F02|登录与会话恢复|失效清理与恢复定位|本机令牌失效、同账号重登恢复原会话和草稿、钥匙串重启恢复、主动退出再重启均通过|
|F03|权限投影|平台权限、团队管理员、成员资格|平台管理员实测 1 位平台助手和 3 位团队助手。非平台账号跳过 Manager 目录、权限变化及过期重登契约通过。普通成员已用隔离服务走查，修复后普通账号实登与真实撤权待验|
|F04|三入口与上下文|四栏改三栏及返回栈|模拟器已检查三入口和任务详情返回原会话位置|
|F05|助手与团队列表|会话摘要、团队分组、任务房间|已验证本人、Agent 和群聊头像、角色、会话恢复、可读摘要及团队待处理计数。其他成员按完整 Matrix ID 映射已单测，第二个真人账号待验|
|F06|房间邀请|邀请来源|实测 19 个已加入房间与同步一致、零邀请时隐藏入口。接收、拒绝、错误重试与另一端已加入契约通过，待真实邀请|
|F07|消息历史与同步|分页锚点、编辑顺序与完整回执|手动翻页已改为上翻到顶部自动加载。真实会话连续四页覆盖长表格与执行步骤跨页合并。四个房间已实测恢复跨页编辑、历史去重及高亮气泡位置。已复测 66 行历史中输入与清空草稿时的定位，编辑、撤回及分页重新分组有测试覆盖。模拟器首个分页请求失败后点击重试通过，iOS 17 手势路径和整机断网仍待实测|
|F08|输入与发送|草稿隔离、失败重试及发送状态|本机实测普通发送、注入失败后重试、同步先到或后到及保留修改后的草稿。补充失败仅回放验证，失权后阻止发送和保留原草稿已做契约及预览测试，整机断网待验|
|F09|提及与引用|成员引用与跳转|提醒引用原文校验、键盘定位与取消保留输入已测。模拟器验证引用、取消、跳转和去除任务链接，话题中引用文件、提交和编辑已实测。19 间房的成员与提及只读核对、头像筛选、光标插入和删除已验。群聊回复补载历史、定位团队文件并返回通过，跨账号送达待验|
|F10|搜索与定位|搜索定位|真实工具名搜索已从 38 个事件核对 19 次调用，包含 3 次失败。搜索列表随键盘适配，定位时连续页合并一次发布，命中思考摘要直接展开对应过程。房间索引两页、群聊补充、已加载消息合并后与 8 页真实历史逐条核对 41/41。已测默认与最大辅助字号搜索、滚动、定位和回到最新。历史审批定位、四页群聊文件补充定位已测。无索引部署为契约测试|
|F11|未读、已读与提醒|末读位置、提醒定位|已读写失败展示重试，旧回执不清除新未读已测。跨页末读定位、无标记时不推算未读行、重试、话题回执目标和提醒收件人过滤已测。真实团队和平台助手提醒均从三入口核对范围、定位及清除，独立登录验证平台单条未读从 1 到 0。已核对上翻时编辑不推进已读、返回后跟进最新编辑。群聊补充接受回执及读者头像已在模拟器验证。已修正面板遮挡期间的提前已读及返回漏标，隔离验证五条路径。前台提醒即时到达、跨端 @ 待验|
|F12|消息菜单与话题|主动编辑、撤回及话题|本机 Matrix 编辑和撤回通过。实测长按权限、话题父消息、草稿隔离、返回及引用回复编辑和撤回按钮提交。编辑保留收件人及只通知新增账号已做契约测试。实测取消编辑恢复输入，晚到编辑回执恢复话题草稿有单测。编辑与本人撤回按事件权限分别判断|
|F13|房间上下文|房间上下文|实测成员、角色、头像、会话文件多图切换与原图返回、活动定位及关联任务详情往返。异权限场景待验|
|F14|消息块合并|有编辑合并，缺有序块与撤回重放|提问按块序嵌入、编辑、混合块及引用终稿去重通过测试，团队终稿已在模拟器核对。插话之后的工具回执按轮次和调用更新原行，跨线程隔离已测|
|F15|首段与流式|流式标记、上翻、断线|首段、终稿、重放、停止与断线后编辑契约通过，跨页终稿实测。已回放 13 轮真实分段回复，24 个中间状态均保留前文。本机 Matrix 自测房间验证连续编辑、上翻保持位置、未读、键盘输入和后台恢复终稿。真实 Agent 运行中断网和多方交错待验|
|F16|执行摘要|运行摘要|过程摘要最小高度 44 pt。含失败步骤时显示红色感叹号，保留整轮状态。模拟器已见整轮完成且一项调用失败。新版改为单行步数和工具次数，已在 iPhone 17 Pro 模拟器验证单行展开和触控高度。等待审批、答复及回执已有单测。停止中与输入栏一致，已用历史事件回放，实时等待态待验|
|F17|工具列表和详情|工具详情|旧版四次调用的历史消息已验证空列表、任务预览和单步失败，新版时间线在模拟器验证了单次调用展开和收起。折叠时隐藏错误和失败命令，显示红色感叹号，点开查看原因和退出码，收起保留位置。同一工具步骤从 52 降至 44 pt，操作名与来源分开，展开可读全名。模拟器已展开任务与外部调用、参数、耗时、失败原因、结果全文。估算和精确耗时隔离通过测试。独立剪贴板回读参数与结果通过，通用剪贴板待验|
|F18|工具类别|工具类型|实测创建任务、MCP 外部工具和终端命令。终端摘要和退出码经真实历史核对，已验证从同名工具中定位到指定步骤。实测 GitHub 外部工具的文件路径、PR 查询与计数、Issue 详情与评论。TeamHarness 产物列表、读取、下载、发布和发送已核对历史，模拟器实测定位 PPTX 发布步骤。原生文件读写、目录、网页搜索及未知类别已做单测，缺对应的真实运行记录|
|F19|可见思考摘要|可见摘要|本机团队助手真实历史跨页命中 4 次工具调用的思考摘要。已在浅色常规字号、深色最大辅助字号验证自动展开、原位收展与回到最新。实际读屏待验|
|F20|任务派发卡|任务关联|模拟器已从助手回复打开真实五节点任务，未命中旧链接保留原文|
|F21|任务与子任务进度|步骤进度|已核对 5/5 和拓扑，实测单节点由待开始到运行、取消。待验收到阻塞、卡片与看板和详情一致已实测。返工待验|
|F22|运行时能力|运行能力|本机 3 个助手房间的直接和群聊控制能力已核对，测试覆盖群控受限时保留普通消息权限、禁止补充降级，跨 Harness 待验|
|F23|当前轮补充|补充|回放实测双人 Leader 默认补充。目标变化、媒体能力及多 Agent 定向补充请求契约通过，4 条真实单目标群控补充的接受回执已核对，含 Android 发出的文件。多目标和拒绝有契约测试与独立界面预览，iOS 主动发送、真实拒绝及多目标实发待验|
|F24|排队|独立队列|36 组真实历史完成回执去重通过。测试覆盖并发回执、队首移除后的重新检查及失去发言权限。回放走查顺序、失败数、逐条原因、重试状态和移除。附件失败重试保留排队目标及群控确认仅移除对应失败项单测通过，团队引用失权拦截已测，真实自动发送待验|
|F25|停止|停止确认|两组真实群控停止请求和回执与原文核对通过。跨页定位已实测。隔离应用重启回放已验，重复、拒绝、撤回和乱序有契约测试。iOS 发起真实停止待验|
|F26|Ask User|已有选项与提交，缺终态保留|已接说明、推荐项、答复确认与超时。单选、多选、文字、指定答复人、原位更新后旧答复拦截已测，发言受限时隐藏待办并保留原卡状态有测试，真实问答待验|
|F27|工具审批|已有审批，缺参数折叠、提交态|四组真实 Codex 审批答复和回执原卡核对，模拟器实测历史参数及已批准状态。旧版拦截、权限变化与失败重试通过测试，真实新审批、过期待验|
|F28|等待用户与恢复|跨端回执|原位回执、超时、取消、重复提交与消息版本已测。待多端同时处理与恢复执行验证|
|F29|语音输入|录音和转写|实测语言选择、取消保留草稿及独立应用拒绝麦克风后继续输入。临时应用用合成语音实测设备端中文转写、计时、停止、中断后采用或放弃、连续追加和手动编辑。真机收音、系统中断及完整权限流程待验|
|F30|文本和附件草稿|附件发送与预览|系统文件选择、PNG 与配文同发、话题文件、下载原件和预览已实测。相册选图、取消、恢复和移除已实测。PDF 和 HEIC 发送前预览、返回保留配文、点按移除通过。跨 App 粘贴 PNG、预览、移除及保留配文已实测。拖入通过数据提供器测试。写消息前注入断网后重试复用图片和事务，下载原件一致。失权阻止上传和上传中退房阻止发布有测试。跨 App 拖入、实际弱网待验|
|F31|交付与审查卡|交付及审查|真实交付卡→文件预览→所属任务通过。报告选择、分级与修复文字契约通过，缺真实 review.report|
|F32|助手提醒|助手提醒配置|7 条本机提醒原文和 2 条未读核对通过，回复实发待验。平台和团队提醒读取、重新读取与历史定位通过。保存失败、版本冲突重读和权限拒绝契约通过，真实跨端保存冲突待验|
|F33|状态看板|仅项目工作流，缺主任务接口|实测 1 进行中和 4 已完成，5 项节点数与详情一致，折叠分组、按团队筛选和搜索恢复通过，子任务检索已做单测|
|F34|项目视图|项目排序及恢复|两个团队独立任务的筛选、切换、按名称排序及恢复已实测。项目时间排序、同名项目隔离契约通过，真实项目待验|
|F35|任务概要|基础详情缺依赖、进度、交付|实测待验收更新为阻塞、缺少输入的执行说明及空产物，旧执行的验收未通过、阻塞和产物已实测，返工状态待验|
|F36|依赖拓扑|拓扑|已实测双指缩放、适配、点按、上游跳转、子任务概要和多个产物往返。缩小保留字号及独立触控区域。16 个并行节点有分层与布局测试，隔离预览横滑并点中末项。真实宽图待验|
|F37|事件和 Trace|事件与 Trace|含替换前的两次执行，五节点主任务 39 条、六节点主任务 41 条与独立请求核对通过。缺节点时保留 24 条，仅重试缺失节点。真实 503 的重试与收起通过，断网保留和失权清除用独立预览验证，成功查询受部署阻塞，项目路由有契约测试。按 Agent 查看执行、用量和长输出已用独立示例预览走查|
|F38|跨入口跳转|双向跳转|看板到节点、历史执行、历史文件、来源原消息高亮及回到最新通过。产物预览到主任务、当前节点、历史执行及原位置往返通过。#1854 从全部节点打开 Markdown，侧滑返回保留范围和文件行位置|
|F39|全局产物|全局产物|按团队、文档、扩展名筛选，名称排序、独立任务分组、节点名、结果标识与返回实测通过。24 个文件哈希匹配。真实项目待验，时间排序采用项目或任务日期|
|F40|我的文件导航|文件目录|已实测个人列表、团队树、网格、跨团队返回、搜索与 PNG 预览，文件区菜单及搜索框下沿点击通过，最大辅助字号键盘打开时首个结果可点击|
|F41|预览格式|多格式预览|实测 Markdown 表格和长文本、HTML 中文及两份同名节点 JSON 的预览和源码。中文 PDF、PPTX 和 PowerPoint 97 的 .ppt 已实测翻页、放大和适配。已在模拟器从聊天卡片和会话文件打开 27 KB 修订版 PPTX，核对 21 页文本，真机显示待验|
|F42|文件预览状态|预览状态|实测完整路径、关闭同名文件回到同一节点列表，全屏返回保留目录树与搜索并收起键盘。系统保存 PDF 至模拟器本地并核对字节通过。超限下载、关闭清理、强制重启、真实 404 和 206 后重新下载通过。隔离端点 403 返回、断连重试及真实 Dashboard 401 原地恢复已实测，预览期间移出团队、换根、403 后隐藏缩略图与迟到响应已隔离验证，非管理员真实拒绝待验|
|F43|保存到文件区|保存附件|个人附件、任务文件已重开并核对字节。团队写入契约与确认取消通过，确认时撤权已隔离验证且零上传，个人及团队同一图片已核对三端摘要，iOS 主动向团队保存待验|
|F44|文件选入会话|工作区选入|个人附件可选，团队文件选入、发送前预览、返回、保留提及和配文及本人临时房间引用收发实测通过。其他端团队引用历史已核对。真实 Matrix 单消息双图引用与配文已读回，跨账号权限变化待验|
|F45|取消任务|取消任务|本机管理员取消运行中主任务，节点同步取消，时间线核对原因通过。项目、多角色和部分完成待验|
|F46|归档与恢复|归档与恢复|归档、按团队过滤、只读消息和文件、恢复看板及输入框实测通过。其他角色待验|
|F47|永久删除|永久删除|已实测删除确认返回和 ATCore 永久删除。另复核 37471f8 的确认按钮、删除成功提示、空归档及服务端清理记录。当前版最终操作与其他角色待验|
|F48|连接恢复与失败|离线恢复与账号隔离|已读标记 503 后重试已用隔离预览验证。增量同步中断后手动和自动重连已验证，保留真实消息及草稿。调试注入 429 后沿用原游标重连本机服务通过。模拟器注入写失败后重试、服务端接收后丢失响应、同步先到解除发送状态均通过，账号与部署切换隔离契约通过。冷启动重试同时恢复账号和消息已测，整机断网、真实换号待验|
|F49|系统交互与无障碍|深色、大字、触摸、读屏|最大辅助字号下已复测搜索终端、定位、详情展开、参数和结果复制入口及收起。深浅色语义色、提醒引用键盘与最大字号定位已检查，调试版长刷新间隔待真机分析。已检查浅色、深色、大字和系统返回按钮。已实测会话附件预览及聊天侧滑返回、输入框边缘点按和软键盘避让。工作台图片侧滑回到原搜索结果通过。六页热区、控件说明和特性检查通过，含 320 pt 深色大字。PDF 窄屏大字时翻页与缩放分两行，幻灯片保留文档原色。工具折叠和复制反馈已检查。最大辅助字号的任务完整标题、时间线和节点往返已测。已走查系统减弱动态效果下的定位、折叠和返回，聊天默认与最大辅助字号做过自动审计。完整 VoiceOver 和真机待验|
|F50|跨端走查|多角色和跨端验证|已核对六组历史跨端记录及版本，见下文。普通成员修复后的真实登录、结构化提问或审批的跨端答复及当前版本联合回归待验|

## 第一阶段走查

Xcode 26.3，Swift 6.2.4，iOS Simulator SDK 26.2，iPhone 17 Pro 26.3.1。模拟器包及原始截图保留在本地 ios/build/phase1，不提交真实会话内容。模拟器登录本机 18080 后以无登录辅助代码的正常构建重新安装并恢复会话。与 lime-mobile.png 对照，已消除首页多余的任务搜索栏。chat.png 显示旧执行通知与预览重复、底部跟随不稳，第二阶段处理。未做真机签名。

18 项自动化测试通过。额外的 localManagerConversation 需要显式提供 AT_IOS_LOCAL_DM=1 与 AT_IOS_USER、AT_IOS_PASSWORD，仅访问回环地址，校验双人房后会发一条真实测试消息。实测 5.89 秒完成登录、同步、历史读取、发送、收到 IOS_OK、已读和注销。尚不能据此认定 UI 发送验收通过。

## 第二阶段走查

相同 Xcode、Swift 与 SDK，模拟器构建成功。22 个测试中 21 项常规测试通过，真实私聊测试独立按需执行。ios/build/avatars/assistants.png 和 chat.png 为本机真实会话，验证了重启恢复、原消息定位、消息两侧与标题头像。ios/build/phase2 为本阶段模拟器包。对照 lime-mobile.png，消息密度和头像已调整，原稿的合并执行摘要仍有差距。选择菜单出现系统照片及文件入口，未授权录音、未提交审批或修改提醒。

## 第三阶段走查

同一环境，Xcode 模拟器构建成功。24 项含一个按需私聊测试，其余 23 项通过。模拟器包和 board.png、graph.png、preview.png、saved.png 在 ios/build/phase3。已从真实看板打开 #1854，核对五节点图，选择开发节点，在四件产物中打开 draft-pr-body.md、切换源码，保存到个人根目录并通过独立请求校验 2759 字节及 SHA-256。对照原型，拓扑采用纵向排列和独立可读列表，节点详情用原生 sheet。Markdown 标题显示在截图后修正。未把真实数据提交到 Git。

## 第四阶段走查

Xcode 26.3、Swift 6.2.4、Simulator SDK 26.2，模拟器 iPhone 17 Pro。常规测试 29 项通过，1 项有真实写入的联调用例默认跳过（第一阶段单独跑通）。覆盖连续替换、1000 次乱序编辑、撤回、重放、空片段、停止后迟到片段和同步缺口。按需联调不计入常规用例。深色和 accessibility-medium 大字下检查助手页、团队角色、原生返回、归档空列表、个人文件重新打开及标题预览，已恢复 light 和 large。真实截图为 ios/build/phase4 下 assistants-dark.png、team-dark.png、file-dark.png 和 assistants.png。与 lime-dark.png 对照，大字会压缩会话摘要，尚需更大字号、语音和 VoiceOver 实测。模拟器运行包为同目录 AgentTeamsMobile-simulator.zip，未签署真机版本。没有改动其他客户端、生产任务或执行删除。

### 第一轮走查时尚缺的证据

- 第一轮归档为空。后续已用本次获准的两个 iOS 专用任务覆盖取消、归档、恢复和删除，详见下方 F45 至 F47。多端同步待验。
- Controller 未开启可观测性，Dashboard 的团队文件和自定义头像已接独立会话。见 [协议记录](ProtocolChanges.md)。
- 模拟器单账号通过不等于多角色、多 Harness 或三端通过。每一项仍以表格中的具体验收证据为准。

## 补充走查

ios/build/current/AgentTeamsMobile-simulator.zip 为最新模拟器包。Xcode 26.3、Swift 6.2.4、SDK 26.2 构建并安装，31 项常规测试成功，1 项本机私聊用例默认跳过。截图在同目录，含 avatars.png、tree.png、web.png、text.png。个人目录树展开聊天附件，能看到根目录与子目录文件。工作台按 html 筛选显示 dev-team 的 18 KB index.html，测试了网页、正文和源码。初版网页里的中文在本机 iOS 26.3.1 WebKit 显示方框，后续复测见 F41。文件中的脚本不会执行。

### 聊天执行摘要复核

iPhone 17 Pro 26.3.1 上重开 dev-team 助手，真实记录中同一轮创建任务两次、一项失败，整轮已完成。对照 lime-mobile.png 和 streaming-reply.png，连续步骤合并为单条可点摘要。原先预览和 quiet 标记一直保留，修正后可见最新回复、双侧头像及引用，原图在 ios/build/process/team.png。展开记录为 detail.png，参数及失败原因可读。使用 Xcode 26.3、Swift 6.2.4 和 Simulator SDK 26.2；35 项常规测试通过，另有 1 项真实发送用例默认跳过。未向现有任务发送指令。

### F22–F25 发送队列与停止

对照 Dashboard 修正一次完成放行全部消息以及失败也放行的错误。私聊队列保留附件和引用、支持展开全文、提前发送、失败重试与移除。按房间清理，退出登录清空。使用同一 Xcode、Swift 和 SDK 构建成功。37 项常规测试通过，另有 1 项默认跳过。未对用户正在执行的任务进行停止或插话。

### F26–F28 人工处理卡复核

同一环境构建成功。40 项常规测试通过，另 1 项按需联调。覆盖多选顺序、部分填写、伪造选项、指定答复人、匹配原卡、跨设备提交与运行时终态的区分。没有批准或拒绝真实用户的待办。真实多端及超时界面仍待验证。

### F07、F08、F09、F11、F12 真实 Matrix 回归

Xcode 26.3、Swift 6.2.4、iOS Simulator SDK 26.2。通过 AT_IOS_LOCAL_SELF=1 运行 localMatrixEditsAndReceipts，耗时 0.371 秒。只在 127.0.0.1:18080 新建无邀请、仅当前账号的私有房间。验证同一事务重试返回原事件、增量同步、原位编辑、引用修订、同步读回 m.fully_read、撤回原文和引用、退出本次房间及注销。此项是协议层实测，未替代 iPhone 交互验证。常规包测试 40 项通过，2 项写入真实服务的测试按需单独启用。

### F04、F05、F10、F20、F21 私聊跳转回归

Xcode 26.3、Swift 6.2.4、Simulator SDK 26.2。仓库检查脚本和模拟器签名构建均成功，42 项常规测试通过，2 项本机写入联调默认跳过。当前包和图片在 ios/build/current/。在 iPhone 17 Pro 26.3.1 上重开团队助手，使用“搜索更早消息”翻页。搜索 1854 显示 20 条匹配，点击受理消息进入任务，核对五节点拓扑，返回保留原会话阅读位置。任务长标题可换行，负责人显示可读名称。对照 lime-mobile.png，头像与姓名、消息方向、进度和紧凑操作区域可见。实图为 avatars.png、task-card.png 与 task-card-graph.png。dev-team 的两条旧受理消息没有对应的可见任务，仍保留正文并标记未找到。

### F41 中文 HTML 预览

在同一部 iPhone 17 Pro 模拟器上，通过工作台、产物、html 筛选打开本机 dev-team 的 18 KB index.html。对照 ios/build/current/web.png，调整中文页面内容的系统字体优先级后，web-zh.png 中的标题、姓名与摘要可读。保留原始文件、源码和隔离策略，未启用文件脚本或外部资源。Xcode 26.3 模拟器包构建成功，42 项常规测试通过，2 项真实服务用例默认跳过。真机仍待验证。

### F02、F05、F40 同账号 Dashboard 授权

重新核对 Dashboard 后使用当前完整 Matrix ID 对同一台本机服务器单独登录。Swift 真服务用例 localDashboardFilesAndAvatars 在 0.503 秒内完成连接、读两个团队的根及下级目录、下载并检查文件大小、读个人及 Agent 头像、退出会话。AT_IOS_DASHBOARD=1 才运行。常规测试 44 项通过，另 3 项按需启用。使用 Xcode 26.3、Swift 6.2.4、SDK 26.2。
模拟器首次连接通过临时调试入口注入本机账号凭据，入口已移除，未提交密码或会话。重新安装正常构建、从钥匙串恢复，右上角显示 Dashboard 实际返回的头像。已在账号与连接页确认状态，密码框手动输入流程仍待验。图与运行包在 ios/build/dashboard/ 下的 avatars.png、account.png、AgentTeamsMobile-simulator.zip。

### F30、F40、F41、F43、F44 文件区和会话

本机 dev-team 的聊天附件有一张 30 KB PNG。在 iPhone 17 Pro 上从列表打开，切换到 agentteams-team 的 projects 目录再切回，恢复原位置。输入 Avatar 跨目录搜到同一张图片。修复标题过长和空目录显示 .keep 后，复测见 ios/build/current/team-preview.png。工作台目录与会话选择器独立，选入 dev-team助手后文字仍在，移除引用后文字未变，清空后发送按钮禁用。未把测试消息发给该助手。见 file-draft.png 和 portraits.png。
AT_IOS_LOCAL_SELF=1 同时启用 AT_IOS_SELF_REF=1 后，localMatrixEditsAndReceipts 在本机非公开、无邀请、已核对仅本人在场的房间中发送一条实际团队文件引用。增量同步还原同一引用和原文，撤回并离开房间，0.855 秒通过。未写入真实共享目录。测试默认不启用。对照手机稿，图片保持原比例，预览标题、来源、大小和底部分享入口可见。

Xcode 26.3、Swift 6.2.4、模拟器 SDK 26.2。46 项常规测试通过，另 3 项真实服务测试默认跳过。当前构建安装、签名校验、重启恢复通过。修复 iOS 26 导航栏透出滚动消息，复测图 portraits-chat.png。从 dev-team 产物打开 index.html，保存至本人任务文件，先从成功反馈打开，再从工作台独立找到并打开。Controller 读回的个人副本与任务原件均为 18115 字节，SHA-256 均为 db4b3b37fc610e6d3f709509e3735a3f47ae9b9452eb1956e28385b5f04760cb。保存和重开截图为 save-personal.png、saved-html.png。模拟器运行包为 ios/build/current/AgentTeamsMobile-simulator.zip。

### F33、F35 至 F38 看板、拓扑、事件与来源

iPhone 17 Pro 模拟器过滤 Run ID d2bc264e，四项中仅匹配 dev-team 的 #185。概要显示 5/5、成功和 0:28:45。按 HTML 原型恢复概要、拓扑、事件三页签，交付文件在概要与节点详情。实测从 100% 放大至 120%，选中测试节点，跳到上游开发节点，看到 index.html 和 self-test-report.md。关闭后保留选中与 120%，点适配恢复 100%。图在 ios/build/current/graph-selected.png 和 node-dependencies.png。双指缩放与宽图尚未实机验证。
原先仅展示三条主任务记录。新时间线合并 3 条历史、1 个创建时间以及五个节点各 5 条事件，独立调用核对接口得到 29 条，模拟器总数一致，点击回执节点打开 ready-review-report.md。首次截图 events.png 在还原三页签前。Trace 接口仍为 HTTP 503，提示配置 Controller 可观测性，重试按钮和事件仍可用。
定位来源初测虽取得正确 event_id 但屏幕仍处于新消息。修正滚动锚点后，本机 Matrix 原始事件与 origin-highlight.png 高亮文字均为 13:31 的“issue 185 通过任务跟进啊”。返回最新位置见 origin-latest.png。Xcode 26.3，Swift 6.2.4，SDK 26.2，48 项常规测试通过，3 项按需联调默认跳过。

### F09、F30、F43 历史图片与配文

iPhone 17 Pro 模拟器进入 dev-team 群聊，翻页获取一条 com.agentteams.group_control 补充消息，点击引用回复定位，配文和 PNG 同一条显示，见 ios/build/current/inline-avatar.png。点原图打开 30 KB 预览。选择 dev-team 后确认框明确团队成员可见，取消后没有共享。选择本人文件区，成功反馈可直接打开个人文件下的聊天附件，见 history-photo.png。分别通过 Matrix 和 Controller 读取，二者均 29553 字节，SHA-256 均为 8a086201e7bb454d462ef90bc8e063728c00a5772c1453db549f9e6749665fc7。Xcode 26.3 模拟器构建签名校验通过，49 项常规测试通过，另 3 项按需运行。

### F29、F49 语音草稿与首次提示

参照 Dashboard voice-input.tsx 和 speech-audio.ts，完成录音后停止采集并等待最终转写，60 秒自动结束录音。客户端采用 15 秒的转写超时，保留已收到的部分文字。识别支持本地时优先本地，不支持时提示系统识别可能发送音频至 Apple，由用户选择是否录音。取消和后台打断不会发送消息，只有用户确认后才追加至原草稿。变更限 ATUI，未更改 ATCore 或服务认证。
Xcode 26.3，Swift 6.2.4，SDK 26.2。新增 ATUITests 检查结束后晚到的最终结果、取消后的旧回调、编辑与部分失败。52 项常规测试通过，另 3 项真实联调默认跳过。模拟器包构建、签名与安装验证通过。iPhone 17 Pro 上输入 Draft 29 后点击话筒，首次录音说明显示本地支持，取消保持原文字，测试后已清空。浅色紧凑提示和深色 accessibility-medium 大字可读，图见 ios/build/current/voice-compact.png、voice-large.png、large-chat.png。已恢复浅色和默认字号。未替用户授予系统语音和麦克风权限，未采集实际音频。真机上的录音计时、系统权限分支、转写准确性和中途打断仍待验证。

### F08、F20、F21、F31、F45 至 F47 本机独立任务走查

在 iPhone 17 Pro 模拟器、iOS 26.3.1、localhost:18080、L1、dev-team 助手和 Codex Worker 上执行。经用户同意仅发送两次文字任务指令。下述本地图片在 ios/build/current/，不提交会话内容。与手机稿对照，任务概要保留紧凑的三栏切换和状态，工具默认折叠，执行节点可单独打开。团队页展示 Dashboard 头像，见 qa-team.png。

- 任务 A 从助手卡片进入，在独立房间交付 result.txt，12 字节，正文与预期一致。归档后移出在用列表，团队筛选、归档消息和任务产物可用。修复只读栏与末条消息重叠。恢复后归档列表为空，原会话重新出现输入框与产物，再次归档。已核对 Controller 的 archived 与 can_delete。见 qa-card.png、qa-readonly.png、qa-restored.png。未在恢复后另发消息。
- 任务 B 在运行中发起取消，空原因时确认禁用。主任务与一个执行节点从 in_progress 转为 cancelled，meta.task_cancellation_applied 为 true。模拟器时间线共 8 条，主任务和子节点均显示原因与操作者。超过指定的 180 秒后未出现交付产物。不能据此判断底层进程退出时间。见 qa-before-cancel.png、qa-cancel.png、qa-events.png。
- 归档后核实两个房间与影响提示，旧版窄浮层不利于识别房间，已改系统弹窗并实测“返回”后两项都保留。见 qa-both.png 和 qa-delete-confirm.png。通过同一 ATCore 的 changeArchive 逐一删除，每次先核对基线、团队、原始助手私聊、发起事件和本人身份、新建房间与主子任务 ID、终态、授权和归档列表。实际删除从独立 Swift 联调用例发起，未点击最终删除按钮。之后两项详情及文件列表均为 404，均已不在加入和归档列表，原 21 个任务及节点 ID 和 19 个房间全部在。模拟器归档列表自动清空，原有 4 个主任务仍在，团队及产物页不再展示测试项。见 qa-clean.png。助手私聊保留两次指令和回复。新增成功提示待端到端验证。

本轮 Xcode 26.3、Swift 6.2.4、iOS Simulator SDK 26.2。常规测试 56 项通过，另 3 项真实服务测试默认跳过。包含权限变化、团队隔离、非终态节点判断、原因回填、删除冲突及清理失败测试。Debug 模拟器包 ios/build/current/AgentTeamsMobile-simulator.zip 已验证签名、安装与启动。

### F07、F15、F46、F48 增量同步恢复

- 在 iPhone 17 Pro 模拟器的临时调试构建中，使用本机真实会话和首屏数据，仅在带 since 的请求处注入网络不可用错误。没有改动设备网络、服务、账号或真实数据。同步中断时仍显示头像、消息和输入框。输入 Draft 48，解除故障后点“立即重试”，确认下一次请求带原游标且不等待，收到真实应答后提示消失，同一草稿仍在。已清空草稿，未发送。见 ios/build/current/sync-draft.png 和 sync-restored.png。
- 第二轮将系统错误码换成中文提示。解除故障后未点击重试，约 7 秒自动发起增量请求并恢复，见 sync-offline.png 和 sync-auto.png。聊天页单独的房间加载错误仍提供重载房间的入口。归档历史读回本地后，团队的在用任务列表也按只读房间过滤。助手私聊中保留的 result.txt 经确认是私聊自身的 Matrix m.file 消息，与已删除任务目录分开。
- 仅模拟了增量请求中断。未验证物理断网、写入应答丢失后的 UI 重试、过期后跨账号切换和真实推理期间断线。协议测试覆盖丢失连接时原正文保留、按同一游标取回 m.replace 并原位合并。
- 已移除故障注入逻辑。Xcode 26.3、Swift 6.2.4、SDK 26.2，仓库 scripts/check.sh 通过，58 项常规测试通过，3 项真实服务测试默认跳过。另行构建 Debug 模拟器 App，安装启动并解压校验签名。见 avatars-final.png 和 AgentTeamsMobile-simulator.zip，SHA-256 为 ada026f8f8ac548f7308f1c1ac6e719baaba1c968c7f2fc1fe63a69e3f518503。

### F31 交付与审查

在本机 4 个任务房间和 dev-team 助手私聊各读最近 100 个事件，找到 31 个带任务归属的附件，没有 review.report。iPhone 17 Pro 上按文件名查询 ready-review-report.md，选中原始消息，打开附件、切换源码、关闭，再由卡片下的主任务和执行节点跳回 dev-team 对应的 5 节点任务。见 ios/build/current/delivery.png、delivery-task.png。真实附件是 Markdown，不能作为结构化审查回执的证据。审查卡改为可展开清单，有发言权限时勾选加入本话题或房间的修复草稿，等待用户发送。与现有编辑、其他提及目标或其他引用冲突时不覆盖。
Xcode 26.3、Swift 6.2.4、SDK 26.2。61 项常规测试通过，3 项本机服务测试默认跳过。iOS 模拟器 Debug 构建安装启动通过。

### F08、F14、F31、F41、F42 报告与节点文件

- 对照手机稿，聊天和任务结果中的标题、列表、代码、表格分别排版。原报告的 Markdown 竖线、表头分隔符和标题前缀不再直接显示。浅色及深色大字已复查，表格可横向滚动，长校验值在单独单元格内换行。系统模拟器显示彩色勾号缺字，预览使用绿色勾，读屏标签、源码和原文件保留原字符。见 ios/build/current/markdown-chat.png、markdown-report.png、markdown-large.png 和 md-bottom.png。
- 本机 21 条任务和节点记录中，按文件列表找到 4 个不同目录下的 go-overlay.json。分别经原团队、节点、产物 ID 及版本读回，395、399、412、415 字节，SHA-256 均与 version 一致。iPhone 17 Pro 进入 #1853 节点的 36 项产物列表，打开 412 字节基线，展开路径并切换源码，关闭后打开 415 字节新版，复核来源、文件名、字节数及不同内容。关闭后仍在原节点文件列表。见 node-json.png、node-json-head.png。未将测试文件写入共享目录。现有任务中未找到 PDF 和 PowerPoint，尚未验证实际翻页、缩放或大文件下载。
- Xcode 26.3、Swift 6.2.4、SDK 26.2。scripts/check.sh 通过，65 项常规测试通过，3 项需要显式开启的真实联调测试跳过。已安装运行正常 Debug 模拟器构建，解压后通过签名检查并核对调试库一致。本轮模拟器包 SHA-256 为 451c19bfc952722bf3cc9bc22b2960954fe2aa5e780cad2f1f1ff71b94ef1735。

### F41、F42 文档翻页和下载

- 本机服务未找到现成 PDF 和 PowerPoint。将交付计划中的 F40–F45 制成临时文档，经本人个人文件接口上传并从 iPhone 17 Pro 的工作台打开。首次导出的 Scope.pdf 在系统缩略图中也缺中文，改用嵌入中文字体的 Chinese.pdf 走查。两份三页文档使用相同的前后页、页码、缩小、适配、放大控件，保持 44 pt 点击区域。PDF 翻至第二页并放大。Scope.pptx 从第一到第三页、返回第二页、放大后再次前进，复核首尾禁用和换页恢复整页。横向幻灯片由顶部对齐改为居中，去除缩放时残留的加载提示。退出回到同一目录。见 ios/build/current/ 下 pdf-second.png、pdf-zoom.png、slides-first.png、slides-zoom.png、slides-last.png。该版本通过系统 sheet 打开，后续全屏走查见下。
- Limit.log 共 5,243,856 字节。点击下载前无本地副本，下载后与原件 SHA-256 一致，关闭后临时副本消失。强制结束进程可能跳过释放，改为在 iOS 启动时清理专用预览目录。用既有 Markdown 打开后强制重启，确认该目录已清除，账号及头像恢复。见 large-guard.png、large-downloaded.png、avatars-docs.png。
- 逐一核对路径、字节和 SHA-256 后仅将以上四份临时文件移至个人回收站，未清空回收站。原有六个文件路径全部保留，递归列表与测试前一致，根目录仍有空目录 ios-preview-40381c8c9f8c。通过未刷新的列表打开已移除的 Scope.pdf，重试仍显示文件不存在且可以关闭，见 document-missing.png。403 只通过协议测试，旧版 .ppt、系统分享落盘、其他设备以及断网重试待验。
- Xcode 26.3、Swift 6.2.4、iOS SDK 26.2、模拟器系统 26.3.1。scripts/check.sh 通过，68 项常规测试通过，3 项联调默认跳过。另行启用本机 Dashboard 文件和头像测试，真实团队文件的落盘副本与原接口返回字节一致。Debug 模拟器包安装启动通过，解压后校验签名及调试库一致。ios/build/current/AgentTeamsMobile-simulator.zip 的 SHA-256 为 7d5f6df7735f9273689588041ea29ea4a17529b253755198d4f81f86b5aefe7a。

### F04、F40、F42、F49 文件全屏返回

- 对照设计规范紧凑宽度和文件预览页，文件行与保存结果改为进入所在 NavigationStack。使用系统返回键并隐藏根页面底栏。文件区与产物在已完成加载且目录或任务版本相同时不因返回重置列表，仍支持主动刷新。
- iPhone 17 Pro 从目录树展开聊天附件，打开真实 30 KB 头像原图，点击返回后仍在树模式，展开的四个条目仍在。搜索 Paste-avatar 命中单项，打开并返回后关键字和命中项保留，预览临时文件数回到零。尝试从屏幕左缘拖动未触发返回，不能据此确认系统侧滑可用。长列表像素位置和节点内返回仍待实测。见 ios/build/current/avatar-preview.png、return-search.png、avatars-stack.png。前一轮临时文档已清理，PDF 和 PPTX 截图记录的是改为全屏前的翻页与缩放。
- scripts/check.sh 和 Debug 模拟器构建通过，68 项常规测试通过，3 项联调默认跳过。重新打包、解压校验签名和调试库，已安装运行，当前 AgentTeamsMobile-simulator.zip 的 SHA-256 为 ffafb3cebd62aa3a3e83eb997f251bd3edc0a1be7153ef6a63cc781e1a585f51。

### F07、F10、F11、F15 跨页消息与阅读位置

- 本机只读联调 localMatrixHistoryBoundaries 使用独立登录，读取 19 个已加入房间、669 条首批事件。4 个房间缺少某条编辑的原事件，按原房间和 ID 取回后，逐一核对完整发送者、最新正文及稳定 ID。四条原事件均在上一页再次出现。重复合并仍各只有一条消息。首三行的事件在分页后都能在合并行中定位。另见当前账号的 2 条已读助手提醒、2 条已读提及，未发现未读高亮或话题回复。本轮未向任何用户或 Agent 发消息。一次额外只读检查退出时脚本变量名冲突，已确认并移除该次的独立临时设备会话。
- iPhone 17 Pro 在 agentteams-team 助手搜索 1853。初始 50 条事件内检索到 7 条结果，第一条是刚恢复的终稿。对照手机稿保留左侧 Agent 头像、右侧本人消息、执行摘要与输入区。修复前点击加载更早消息，00:24 的高亮内容跳出了视口。前页会让执行记录重新合并，因此按事件集合查找，新布局就绪后恢复高亮消息或原首行在视口中的相对位置。交付包复测时引用从暂未加载变成真实前文，高亮框上下沿在 1206 × 2622 截图中均为 y=712 和 y=980。点击回到最新显示 01:09 的消息和附件。见 ios/build/current/ 的 first-sync-edits.png、before-prepend.png、after-prepend.png、anchor-initial.png、anchor-post.png、anchor-bottom.png 和 avatars-history.png。
- 非任务会话首次打开时优先定位指定事件，其次是可解析的末读分隔线。未读数和提及数分开显示。点击未加载的提及时按游标向前查找，越过末读边界或没有原文时可重试。当前未验证未读位置超出首批历史、首行高于屏幕、大字和流式写入同时翻页、真实跨端话题回执、实时提醒到达和清除。
- Xcode 26.3、Swift 6.2.4、SDK 26.2。scripts/check.sh 通过，75 项常规测试通过，4 项联调用例默认跳过。另行启用只读历史测试通过。Debug 模拟器构建已安装，压缩包解压后通过签名及调试库比对。ios/build/current/AgentTeamsMobile-simulator.zip 的 SHA-256 为 855f60c5ac8f84d2cd0cf0a8913bd3c96c70aee26c36c28387153d714db8f9b6。

### F08、F22 至 F25、F30、F48 助手执行与排队

- Xcode 26.3、Swift 6.2.4、iOS Simulator SDK 26.2。仓库检查和签名构建通过。83 项常规测试通过，5 项需显式启用。其中 AT_IOS_EXECUTION_HISTORY=1 单独执行通过，登录本机读取 3 个助手房间，逐条回放 8 组 running 到 completed，2 组直接控制、6 组群聊控制。每组只允许首次消费 1 次。测试结束注销该会话。
- iPhone 17 Pro 26.3.1 上使用临时调试构建，截取 dev-team 助手真实时间线到 running，拦截全部非 GET 请求。对照 streaming-reply.png 和 lime-mobile.png，检查辅助文字、头像、方向、默认补充和独立排队与停止。修复两条排队消息重叠及输入框自动纠错修改原文。ios/build/current/qreplay-order.png 显示两行，qreplay-failed.png 显示第二条提前发送连续两次失败仍留在原位，逐条移除后收起。qreplay-draft.png 显示补充失败保留 OnlyDraft 和重试入口。
- 回放未向真实会话写入。URLProtocol 验证群聊控制路径与事务复用、队首放行、拒绝越序和目标变化、媒体降级保护、停止等待回执。未验证新一轮实际插话、附件补充、自动投递和停止。已移除临时改动，重新构建、解压核对签名和二进制，安装正常包，avatars-queue.png 为正常包真实列表。

### F05、F09、F12、F13 头像、引用和房间上下文

- 本机 dev-team 助手，iPhone 17 Pro 26.3.1，Xcode 26.3、Swift 6.2.4、Simulator SDK 26.2。仓库检查、签名构建、包解压及签名核验通过。85 项常规测试通过，5 项本机集成默认跳过。仅变更 ATUI 和测试。活动复用聊天可见行，按最新在前显示至多 5 条，隐藏空文件和任务区。单测覆盖工具和结束回执折叠、话题范围、编辑事件引用、已撤回及缺失原文。
- 对照 lime-mobile.png 与 streaming-reply.png，ios/build/current/avatars-chat-final.png 可见双侧头像、紧凑执行条、文件及引用。上下文原先显示 team_leader 和原始回执，修复后 context-activities.png 显示团队负责人、文件、带时间的执行活动，点击后 context-jump.png 在聊天高亮对应卡片。context-quote.png 是去除任务 URL 后的引用预览，已取消。本人文本长按有编辑与撤回，助手文本无这两项，未提交写操作。
- context-thread.png 为隔离草稿走查，返回主会话输入为空。短话题改为靠上显示，复测见 context-thread-final.png。context-return.png 为返回及点击引用后定位原文，已点击回到最新。当前样本没有实际话题子回复，多回复往返、编辑撤回界面提交、文件和任务从上下文打开仍待验。

### F01、F02、F03、F48 登录与失效恢复

- Xcode 26.3、Swift 6.2.4、iOS Simulator SDK 26.2、iPhone 17 Pro 26.3.1。仓库检查、签名构建、解压签名及二进制比对通过。90 项常规测试通过，5 项按需联调默认跳过。另单跑 localAssistantExecutionHistory 仍为 8 组完成回执。SessionTests 使用内存凭据和 URLProtocol，核对同名不同域、Controller 路径变化、权限撤销、禁止旧目标写入、失去房间后回到团队且不延迟跳回。
- 临时包使用独立 Bundle ID 和钥匙串服务，测试时进程环境预填地址与凭据。对照设计的连接和登录页字段错误要求，ios/build/current/login-port.png、login-down.png、login-rejected.png、login-controller.png 分别显示无效端口、连接拒绝、无效测试账号和错误 Controller 前缀。实际登录使用 127.0.0.1:18080。
- auth-before.png 中输入 AuthDraft，未发送。使用测试入口仅注销本次独立 Matrix 令牌，正常同步与刷新检测失效后回到登录页 auth-expired.png。点击重新登录恢复 dev-team 助手及未发送原文 auth-restored.png。随后不注入凭据重启，确认已登录，进入账号与连接确认退出。再重启 auth-logout-restart.png 只保留已验证的服务地址。测试入口和独立包均已移除，正常包 roles-home.png 仍显示平台助手、两个团队助手和头像。
- 未使用其他人的账号，未改变服务端团队权限。普通成员及不同团队管理员真服务走查仍需对应测试身份。Controller 403、成功的反向代理前缀部署目前仅有契约证据。

### F05、F06 房间邀请与成员同步

- Xcode 26.3、Swift 6.2.4、Simulator SDK 26.2。仓库检查、签名构建与解压核验通过。93 项常规测试通过，6 项按需联调默认跳过。AT_IOS_MEMBERSHIP=1 单独运行 localRoomMembership，前后两次 GET joined_rooms 与首次 /sync 的房间集合一致，19 间，待处理邀请 0。临时登录已注销。
- iPhone 17 Pro 26.3.1 的 ios/build/current/invite-empty.png 显示两个已加入团队，按设计无待处理邀请时隐藏邀请区。契约测试核对完整邀请目标、房间名、邀请人、加入回执房间 ID、拒绝成功和失败、重试、跨端已加入时不发 leave。无实际待处理邀请，未发送、接受或拒绝真实邀请，真实待处理界面和跨端竞争待验。

### F03、F05、F13 团队角色与上下文实测

- iPhone 17 Pro 26.3.1，本机管理员的 dev-team 团队页原先将当前账号标为普通成员。按完整 Matrix ID 及当前房间所属团队校验，避免把同名异域用户识别为团队管理员。管理身份只影响当前团队。列表和上下文活动摘要显示 Markdown 标题、链接文字及附件配文，限制参与摘要解析的首行长度。
- 对照 lime-mobile.png 的紧凑头像、名称和摘要，ios/build/current/member-avatars.png 显示平台与两个团队助手，member-roles.png 核对 5 位成员，团队管理员、团队负责人和 3 位 Worker 分开显示。#185 协作房间实际为 4 位成员。context-room-report.png 从房间上下文打开 2 KB 的 ready-review-report.md，显示表格。返回上下文，进入关联任务核对标题、5/5 和概要、拓扑、事件入口，返回后仍在原房间。见 context-room-task.png、context-room-back.png。
- 最新包 context-room-final.png 复查文件仅保留系统导航箭头，活动标题去除 Markdown 标记。Xcode 26.3、Swift 6.2.4、SDK 26.2，仓库检查、签名构建、解压验签和二进制比对通过。94 项常规测试通过，6 项按需联调默认跳过。角色与摘要只改 ATUI，不改变身份协议。

### F08、F09、F12、F24、F30 附件和话题

- 本机 18080 的 Matrix 私有房间，仅本人，未邀请任何人，未给助手或团队发消息。因三栏导航不列出个人测试房，临时调试构建增加一个仅本人房间入口，把两份测试文件放入模拟器 App 文档目录并临时允许系统文件选择器访问。实际选择、上传、发送、同步和下载均走应用真实路径。已退出并确认不再加入，移除本地两份副本，交付包无测试入口或目录共享。退出不会清除服务器上的媒体和历史。
- iPhone 17 Pro 通过“选择文件”发出项目自带头像及配文，只产生 1 条 m.image。点开原图，进入话题，选入文本并输入配文，返回主会话未带出草稿，重入话题仍有原附件与配文，发送为 1 条 m.file。通过 Matrix 下载，分别与原始 PNG 7955 字节和 TXT 19 字节逐字节相同。重启后两条历史仍在，附件正文可预览。
- 话题内引用文件发送文字，核对话题根指向图片、回复指向文件。长按编辑后原位更新，引用仍在，撤回该文字后原附件仍可读取。回归修复本人在话题内发送及编辑后错误出现的“新消息”提示。未覆盖其他账号新消息。
- 对照手机稿，头像与本人消息靠右，草稿缩略图、类型、大小和移除同排。截图在 ios/build/current/ 下，见 f30-image-draft.png、f30-image-preview.png、f30-thread-draft.png、f30-text-preview.png、f30-thread-edited.png、f30-thread-retracted.png。f30-avatars.png 来自交付包重新安装后。
- Xcode 26.3、Swift 6.2.4、Simulator SDK 26.2。常规测试 98 项通过，另 6 项按开关跳过。测试覆盖读取期间切换草稿、上传期间改配文、413 后原目标重试、上传结果复用和无效媒体地址。两份小文件上传很快，未观测慢网进度变化。未用助手实际运行验证排队或媒体补充。

### F37 任务内 Trace

- 参考 AgentTeams e5b4cc001 的 agentteams-controller/internal/server/task_tracing.go 第 32–65、311–359、465–531 行，Dashboard 89eda67 的 src/app/api/agentteams/traces/tasks/[taskId]/route.ts、src/lib/task-tracing.ts、src/components/dashboard/sections/task-trace-panel.tsx。沿用现有 ATCore 的 detail 和 GET /api/v1/tasks/{id}/traces?team=，只改 iOS 展示，无公共协议修改。响应按任务和团队检查归属，步骤按 Trace 内 ID 去重、按开始时间排列。显示 Agent、房间关联、状态、耗时、失败说明、输入输出、原始数据及采集缺口。
- 本机真实任务 #1854 的 Controller 请求及 iPhone 17 Pro 模拟器均返回 HTTP 503，服务端要求通过 Controller 配置可观测性。未改部署。重试后说明和 29 条事件仍在，见 ios/build/current/f37-trace-retry.png。本机未验证真实成功结果及生产长度的返回耗时。
- 模拟数据仅用于界面预览。f37-preview-only.png 和 f37-preview-expanded.png 检查了两层展开、失败、未结束、400 ms 及 8 行折叠到 18 行全文。预览入口已移除，未计入服务验收。
- Xcode 26.3、Swift 6.2.4、Simulator SDK 26.2，scripts/check.sh 通过，102 项常规测试通过，另 6 项按需启用。覆盖跨任务、跨团队和跨 Trace 响应、嵌套取消状态、缺口及服务错误。模拟器包已重新构建、解压验签、安装和启动，助手页见 ios-avatars-live.png。包 SHA-256 为 a33093749b924d56f7a8c04948ffd95dd9184d421851e40bffc9e3f0d0cc7620。

### F14、F15、F22 至 F25 历史停止与迟到消息

- 本机 18080 只读联调，未触发助手。AT_IOS_STOP_HISTORY=1 单独执行 localStoppedReplies，iOS 初始同步加一页历史查到两次停止，核对同一发送人的最后预览、停止状态、执行回执。AT_IOS_EXECUTION_HISTORY=1 单独执行 localAssistantExecutionHistory，3 组直接控制和 6 组群聊控制的完成回执均只放行一次。未实际投递队列或停止其他客户端的任务。
- iPhone 17 Pro 模拟器进入 dev-team 助手，搜索、翻页、点击旧回复。ios/build/current/stop-history.png 显示原文、头像旁的已停止和折叠的工具终态。对照流式手机稿，标记替换“正在输出…”并保留同一条气泡。截图来自已有历史，不代表本次发起停止。
- 新测试先复现 14 处断言失败，修复后 scripts/check.sh 和 Debug 模拟器构建通过。Xcode 26.3、Swift 6.2.4、SDK 26.2，104 项常规测试通过，7 项真实服务用例默认关闭。

### F20、F21、F33、F35 任务卡、看板与详情

- 对照 Dashboard 89eda67 的 src/lib/task-hierarchy.ts、task-status.ts 和 Controller e5b4cc001 的 task_meta_commit.go、task_begin.go。iOS 在完整索引内按团队、项目和主任务 ID 汇总执行节点，进度来自节点状态。并行节点优先展示阻塞或失败、修订、验收、已开始、派发及待开始的一项，完整清单仍在详情。主任务状态保持独立，已取消或已完成不再提示当前执行步骤。上报不全时卡片和看板不推算分母。没有协议修改。
- AT_IOS_TASK_PROGRESS=1 单独运行 localTaskProgress，5 个主任务通过列表和详情两次独立读取，核对每项的节点总数和完成数。另一次单独登录遇到 HTTP 429，模拟器已有会话继续同步。未发出任务指令或改变其他会话的任务状态。
- iPhone 17 Pro、iOS 26.3.1，真实 dev-team 任务节点由 submitted 转为 blocked，主任务仍 in_progress。对照手机稿，任务卡和看板同时给出 0 / 1 与节点状态，进入详情查看缺少文件的说明及零产物。模拟器分组折叠、打开详情、返回保留折叠、搜索 1854 展开命中组已验证。截图见 ios/build/current/ 下 board-live-progress.png、board-live-blocked.png、node-live-blocked.png、card-live-blocked.png、board-group-search.png。其他会话创建的数据可能已清理。
- Xcode 26.3、Swift 6.2.4、Simulator SDK 26.2。scripts/check.sh 与 Debug 模拟器构建通过。107 项常规测试通过，8 项按需联调默认跳过。模拟器包已安装、启动、解压验证签名及二进制一致性。

### F48 Matrix 限流恢复

- 独立登录曾遇到一次真实 HTTP 429。为避免人为压测，本次只在临时调试包的第一次增量同步注入 8 秒限流响应。iPhone 17 Pro、iOS 26.3.1 上助手列表和头像保持可见，顶部倒计时从 8 秒变为 5 秒，期间不提供立即重试。8.16 秒后用相同 since 请求本机 Matrix 并收到 HTTP 200，提示消失。见 ios/build/current/ 下 rate-injected.png、rate-countdown.png、rate-recovered.png。未实测服务端主动限流增量同步。
- 限流等待与消息草稿、同步位置、前后台取消及退出清理已补测试。去掉调试注入后 scripts/check.sh、Debug 模拟器构建通过，110 项常规测试通过，8 项按需联调默认跳过。Xcode 26.3、Swift 6.2.4、Simulator SDK 26.2。已检查交付二进制无注入标记，解压校验签名及二进制一致性，安装启动后实拍 avatars-rate-live.png。

### F32 助手提醒

- iPhone 17 Pro 打开平台和团队助手的会话上下文，均从本机 Controller 读到开启、180 分钟。平台重新读取结果一致。页面显示账号、Agent 头像和对应角色，对照手机稿使用 12 pt 正文与紧凑保存按钮。见 ios/build/current/reminder-platform-live.png 和 reminder-team-live.png。未修改线上或本机提醒配置。
- 保存直接采用 Controller 返回的新版本。冲突后停止使用旧版本，重新读取后才能再保存。契约测试覆盖无效间隔、关闭开关、保存失败重试、冲突、成功回写、身份及房间变化、无权限。跨端真实写入冲突与未读提醒跳转尚未联测。
- Xcode 26.3、Swift 6.2.4、Simulator SDK 26.2，scripts/check.sh、签名构建、解压校验、安装启动通过。112 项常规测试通过，8 项联调按需启用。

### F04、F05、F30、F32、F49 真实会话的原生界面测试

- 新增 MobileUITests。测试默认跳过，需已登录的本机测试账号与平台助手权限。开启后会打开助手并可能触发正常已读。不会代发消息或保存设置。用 TEST_RUNNER_AT_IOS_LIVE_UI=1 运行 xcodebuild test，指定 AgentTeamsMobile 工程与同名方案、已登录的模拟器、-parallel-testing-enabled NO 和 -only-testing:MobileUITests。另传 TEST_RUNNER_AT_IOS_LIVE_IMAGE=Paste-avatar.png 走查当前会话中这张已有图片。测试附件含真实会话，仅留本地。
- 首次指定模拟器构建发现 Swift 包仅为 arm64，宿主额外链接 x86_64 失败。Debug 改为仅构建当前架构，通用模拟器包复核仍有 x86_64、arm64。Xcode 的 DTServiceHubClient 在这台机器启动测试时连接异常，本次仅恢复本模拟器中被暂停的测试进程和应用进程，未修改系统配置。最终原生用例通过，用时 25.762 秒。测试结果在 ios/build/edge6.xcresult。
- 先复现输入框可访问性框高度 16 pt。输入区最小布局高度改为 44 pt，整个矩形可触发焦点。按手机稿复核，单行输入栏与相邻操作等高，正文仍为 12 pt。实测点按距中心向下 21 pt 可唤起软键盘。检查输入框下边缘不超过软键盘上边缘，最新一条执行状态仍可见。模拟器外接键盘模式下也可聚焦，已恢复原键盘显示设置。
- ios/build/current/ 中 gesture-assistants.png 与 gesture-conversation.png 可核对账号、平台、团队头像及消息方向。gesture-context.png 展示提醒重新读取与成员。gesture-image.png 为会话附件中真实 30 KB 图片，左缘侧滑回上下文。gesture-keyboard.png 为键盘展开，继续左缘侧滑到 gesture-back.png，确认键盘收起、列表可点。keyboard-delivery.png 和 keyboard-hardware.png 为交付包单独复测。工作台文件区、VoiceOver 和真机仍需独立走查。
- Xcode 26.3、Swift 6.2.4、SDK 26.2、iPhone 17 Pro 模拟器 iOS 26.3.1。scripts/check.sh 和签名构建通过，112 项常规测试通过，8 项服务联调默认跳过。已解压验签、比较二进制、安装并启动。AgentTeamsMobile-simulator.zip 的 SHA-256 为 87ead9d225008d6ce52039c0a52ecce0cecbfc5fe8fba3c3efbdc69c03bb9512。

### F14、F26 至 F28 提问、审批和回执

- 先在隔离测试中复现同一请求经 m.replace 更新后按旧内容发出审批和答复。修复后旧请求零发送，当前请求首次失败后以同一事务重试，成功后拦截重复提交。不同房间各自维护发送状态。过期后禁用提交，迟到的原 Agent 取消回执能替代客户端超时显示。
- Ask User 按块原位置展示。支持选项说明、推荐项、确认会话与答复内容。未给有效截止时间时沿用 Dashboard 的默认 30 分钟窗口，按原消息时间计算。待处理列表和聊天卡按截止时间更新。19 个未加密房间的近期历史共检查 649 条已登记 Agent 消息，未见 Ask User 样本，真实答复待验。
- 单独启用 AT_IOS_APPROVAL_HISTORY=1 只读检查 2 组 Codex 审批，2 条回执按 Agent、运行时、上下文、请求编号匹配并折回原卡。模拟器 TEST_RUNNER_AT_IOS_LIVE_UI=1 和 TEST_RUNNER_AT_IOS_APPROVAL_ROOM=agentteams-team助手 下执行 testResolvedCodexApproval，先搜索已加载记录，再向前一页，定位已批准的 MCP 请求。确认没有批准或拒绝入口，展开参数成功。用时 19.715 秒，结果在 ios/build/approvallive3.xcresult。未向 Agent 发送决策。截图 ios/build/current/live-approval.png 和 live-approvalDetails.png。对照 lime-mobile.png，标题同行显示状态，说明保留原动作，参数在下方展开，待处理时左侧参数、右侧拒绝和允许本次，窄屏整组换行。待处理布局仍需真实请求联测。
- iPhone 17 Pro、iOS 26.3.1、Xcode 26.3、Swift 6.2.4、Simulator SDK 26.2。scripts/check.sh 和签名构建通过，116 项常规测试通过，9 项按需联调默认跳过。模拟器包已安装启动，解压验签及二进制比对通过。

### F15、F17、F18、F42、F49 工具详情与文件返回

- 外部服务的 issue_read 先前被误标为读取文件。按实际工具名识别操作和外部调用，任务动作根据业务回执区分已提交待验收、待返工和失败。服务端只给截断预览时明确标注，展开和复制只承诺预览。完整结果和参数分别可复制。已覆盖 JSON 字符串参数、长中文输出、任务回执及未知工具名。
- 第一次上翻真实历史时发现“回到最新”挡住“复制结果”。移到输入栏上方独立一行后，testResolvedCodexApproval 复测 32.332 秒通过。原审批已批准，展开参数和 github-agentteams-team.add_issue_comment 成功记录可见耗时 1.7 秒。断言两按钮不重叠，复制入口可点，展开全文后回到最新，入口消失。未改写系统剪贴板或重新执行工具。与手机稿对照，默认折叠，时间和状态同行，详情在原消息下展开。截图见 ios/build/current/live-externalTool.png 和 live-expandedTool.png。运行中流式跟随仍待联测。
- testWorkspaceImageEdgeBack 实测工作台“我的文件”搜索 Paste-avatar.png，打开 30 KB 真实图片，左缘侧滑返回，原关键词及可点击结果保留，13.779 秒通过。截图 live-workImage.png 和 live-workBack.png 对照手机稿，图片居中等比展示，返回后“我的文件”仍高亮。两项用例结果见 ios/build/exttool3.xcresult。安装包启动截图 avatars-tools-final.png 可核对账号、平台及两位团队助手头像。
- iPhone 17 Pro 模拟器 iOS 26.3.1，Xcode 26.3、Swift 6.2.4、SDK 26.2。scripts/check.sh 与签名构建通过，119 项常规测试通过，9 项按需联调默认跳过。arm64 和 x86_64 模拟器包已解压验签、比对二进制、安装启动。SHA-256 为 6f2de97bc60c898e3ed8de80e3403c1de071715fe470ca4f95e95f417204d5a2。

### F05、F11、F26 至 F28、F50 待处理与提醒

- 助手、团队列表和任务看板在有待办时显示聚合入口。团队按已加入的群、任务房间和有权查看的负责人私聊过滤。@ 使用 Matrix 给出的条数，当前房间的 @ 单独显示，提醒取第一段摘要并移除链接地址。相同房间、相同事件的 Controller 待办和 Matrix 决策折叠，保留不同审批与提问。已过期操作退出列表，未解决的服务端任务会标为已超时。权限、到期、去重、摘要、读标记及 @ 跳转通过单测。
- 本机团队助手收到一条真实摘要。iPhone 17 Pro 上在三个入口分别看到一条，团队行只有来源团队显示待处理。第一轮只显示助手名，补充正文摘要后重测。对照手机稿，账号和个人助手头像独立，团队为组合头像，摘要最多两行，原会话高亮定位。见 ios/build/current/live-inboxAssistants.png、live-inboxTeams.png、live-inboxTeamRooms.png、live-inboxBoard.png、live-digestTarget.png。
- digestlive.xcresult 已定位提醒、回到最新并侧滑返回，末步按整段摘要查找按钮超过 XCTest 的 128 字符限制，整条用例失败。改用谓词后没有第二条新提醒，当时带 AT_IOS_DIGEST 的分支待复跑，现已完成，见平台助手提醒复核。另启用 AT_IOS_READ_DIGEST 跑 localDigestReceipt，以独立登录的初次同步确认同一助手最新提醒已被 m.fully_read 覆盖，未读数 0。再次运行 testInboxAcrossTabs 通过，耗时 14.085 秒，见 ios/build/inboxread.xcresult 和 read-inboxAssistants.png、read-inboxTeams.png、read-inboxBoard.png，三个入口均隐藏。未发送消息、审批或更改提醒配置。
- Xcode 26.3、Swift 6.2.4、SDK 26.2，iOS 26.3.1 模拟器。scripts/check.sh 和签名构建通过，122 项常规测试通过，10 项按需联调默认跳过。双架构模拟器包已解压验签、比对二进制、安装启动，截图 avatars-inbox-final.png。SHA-256 为 c63aae97b8fbcf9f7a3f5a6e9800d4178a0acc6f82ffdc877f7d5a460adcfb77。

### F36、F49 双指缩放和节点点击

- iPhone 17 Pro 的真实 #1854 主任务。第一次双指缩小时打开了节点详情，导致无法点按适配，证据见 ios/build/pinch1.xcresult。图内缩放手势优先于节点的单指点击后，testPinchTaskGraph 在 pinch2.xcresult 和 pinch3.xcresult 连续通过，分别 14.047 秒和 14.905 秒。用例启用 TEST_RUNNER_AT_IOS_LIVE_UI=1 并设置 TEST_RUNNER_AT_IOS_GRAPH_TASK 为任务标题中的唯一片段。
- 对照手机稿，五节点保持纵向分层，开发和测试并列，状态图例和缩放比例保留。首轮复测中 100% → 200% → 132%，双指缩放无详情弹出。适配恢复初始比例，单指点击打开含节点产物的详情。截图见 ios/build/current/live-graphFit.png、live-graphPinch.png、live-graphShrink.png、live-graphTap.png。16 个并行节点的汇合与排布顺序有单测，尚无同等宽度的真实图走查。
- Xcode 26.3、Swift 6.2.4、Simulator SDK 26.2、iOS 26.3.1。scripts/check.sh 和签名构建通过，123 项常规测试通过，10 项按需联调默认跳过。模拟器包已解压验签、比对二进制、安装并启动，见 avatars-graph-final.png。SHA-256 为 08867e406b0c7641f9a76d1b44dcbc959caab7d8b1d88dcec3f89ec56e2fa7d5。

### F30、F49 系统相册和附件导入

- 原先把 PhotosPicker 放入菜单，点“选择照片”后仍停留在聊天页。改由菜单外层呈现系统选择器。实际图片类型用 ImageIO 读取，保留原始字节。对照 Dashboard 89eda67 的 chat-composer.tsx 第 318–323 行和 hooks/useFileDropZone.ts 第 65–77 行，增加主动粘贴图片和输入栏拖入文件。iOS 沿用原型单附件草稿，已有附件时粘贴禁用，拖入提示先移除，多文件不静默取第一份。无上传 API 或共享协议变更。
- iPhone 17 Pro、iOS 26.3.1、系统样例照片。TEST_RUNNER_AT_IOS_PHOTO_DRAFT=1 启用 testPhotoDraft，photo4.xcresult 与 photo5.xcresult 分别 31.847 和 33.582 秒通过。选择 2.8 MB HEIC 后输入配文，再次打开相册取消，左侧滑回助手列表，再进入同一会话，文件名和配文保持一致。移除后文字仍可发送。未点发送或读取系统剪贴板。Xcode 事后采集诊断日志时报告其子进程找不到 simctl，测试结果和截图均已导出，指定 Xcode 路径安装启动成功。
- 对照手机稿，输入区上方紧凑显示缩略图、名称、类型、大小和移除按钮，键盘展开时配文与附件仍可见，选图后发送按钮恢复黄绿色。见 ios/build/current/live-attachmentMenu.png、live-photoPicker.png、live-photoCaption.png、live-photoRestored.png。使用系统 NSItemProvider 验证图像原始数据、文件形式的 PDF、文字文件、损坏图片、多项拒绝、URL 拒绝及编辑状态保护。跨应用粘贴和拖入仍需系统交互验证。
- Xcode 26.3、Swift 6.2.4、Simulator SDK 26.2。scripts/check.sh 和签名构建通过，127 项常规测试通过，10 项按需联调默认跳过。模拟器包解压验签、比对二进制和安装启动通过，SHA-256 为 554d64ede967e119e6ea4411cd23ceed64c14f1cda8ec1ffbee9d744a70987f3。

### F33 至 F35、F38 看板分组、项目筛选及恢复

- 按状态和按项目分别记住搜索词，按项目保留选择及时间或名称排序。支持子任务标题、Run ID、负责人命中后展示正确主任务。独立任务按团队分组并在详情显示所属团队。依赖名称与来源消息按团队、项目和任务定位，无协作房间时明确提示。区分尚无任务、没有筛选结果、权限拒绝和请求失败。已有工作流遇临时请求错误时沿用同一范围内的数据，由顶部显示同步异常。
- 启用 AT_IOS_TASK_PROGRESS=1 独立读取本机服务，项目接口返回 0 项，两个团队共 4 个主任务，节点数量和完成数与逐个详情查询一致。以 TEST_RUNNER_AT_IOS_BOARD_TEAM=dev-team 和 TEST_RUNNER_AT_IOS_BOARD_SEARCH=1854 运行 testBoardViewRestoration，boardNav1.xcresult 和 boardNav2.xcresult 分别 33.354 和 39.451 秒通过。先在状态页搜索 1854，按项目切换为名称排序，两个分组各 3 项和 1 项，选择 dev-team 只显示该团队任务。回到状态页搜索词及结果仍在。切回项目后往返助手页，选择和排序保留。
- 对照手机稿，筛选和排序控件只在项目视图占一行。首次走查发现单独选中团队后标题重复，已去掉多余的组标题。截图 ios/build/current/live-projects.png、live-projectTeam.png、live-projectBack.png。两项目同 ID、子任务匹配、时间字段缺失、权限拒绝、临时不可用、账号退出等已做单测。尚无真实项目用于跨团队同名和时间排序验收。
- Xcode 26.3、Swift 6.2.4、Simulator SDK 26.2、iPhone 17 Pro iOS 26.3.1。scripts/check.sh 和签名构建通过，133 项常规测试通过，10 项按需联调默认跳过。XCTest 采集附加诊断时仍有 simctl 路径提示，自动化测试与截图导出成功。模拟器包已解压验签、比对二进制、安装启动，见 avatars-board-final.png。SHA-256 为 f5836cb542f441a6fa789f8560193de218c4c76c50ef78e599862a858ff18908。

### F39 产物目录与执行节点

- 工作台按项目、任务、文件逐级进入，独立任务按团队归组。支持团队、五种类型、扩展名、时间或名称筛选排序，可回到项目和全部产物。从文件列表可打开任务详情。首次截图里只显示了较长的执行 ID，第二次在文件列表和预览顶部显示节点名，结果文件单独标记。对照 lime-mobile.png，沿用工作台三栏、紧凑行、浅灰底与黄绿色操作按钮，筛选菜单和面包屑触控高度至少 44 pt。
- 以 AT_IOS_ARTIFACTS=1 读取本机服务。4 个主任务共 24 个文件，其中 20 个来自节点。逐个下载，24 份字节数与 SHA-256 均匹配。不修改任务或向会话发消息。本机没有具名项目，跨团队同名项目与旧项目交付清单只有契约覆盖。目录无文件独立时间，时间顺序基于项目与任务，任务内沿用服务顺序。
- iPhone 17 Pro iOS 26.3.1 运行 testArtifactHierarchy，artNav1 和 artNav2 分别用时 31.217 和 30.406 秒。dev-team → 文档 → 按名称 → 独立任务 → 7 个文档 → index.html 18 KB，预览加载成功。侧滑返回、切换我的文件再回来、面包屑逐级退回通过。截图在 ios/build/current/ 下的 live-artifactRoot.png、live-artifactTasks.png、live-artifactFiles.png、live-artifactHTML.png、live-artifactBack.png。
- Xcode 26.3、Swift 6.2.4、Simulator SDK 26.2。scripts/check.sh 通过，139 项常规测试通过，11 项按需测试默认跳过。XCTest 附加诊断提示找不到 simctl，测试退出码 0，截图已成功导出。签名模拟器构建 arm64 与 x86_64 已解压验签、比对二进制、安装启动并核对头像，见 avatars-artifacts-final.png。AgentTeamsMobile-simulator.zip 的 SHA-256 为 c29c4fb331e3901a5411fafacff5a8d15ae6578535e59b732fe41f83f60bc015。

### F07、F15 手动翻页与长消息定位

- 对照 Dashboard 89eda67 的 src/components/dashboard/sections/chat/structures/ScrollPanel.tsx 第 92–103 行、ChatRoom.tsx 第 452–474 行。翻历史时按已有事件保持可见位置，区分插入历史和实时新增。iOS 先用事件 ID 在合并后的行内定位。长气泡会使惰性列表估算高度不准，气泡进入窗口后再按实际顶边位置校正。翻页等待期间改变阅读位置或继续拖动时放弃校正。iOS 专用代码限于 ATUI，ATCore 和服务端协议不变。
- AT_IOS_HISTORY=1 联调本机。两个团队助手各读四页，对每页原有前三行共 24 个事件验证唯一归属，3 个合并到新行。另有 2 个房间恢复了跨页编辑的原事件，下一页重复合并仍无重复气泡。没有发送消息或新建任务。
- 在 agentteams-team 助手通过 testHistoryReadingPosition 手动上翻，四次点击加载更早消息。第三次首行由 5 步合并为 7 步（摘要由 5 次调用变成 6 次调用和 1 项失败），检查相邻正文。第四次首行是 3,852 字的 22:08 报告，修复前时间标签从 198.83 pt 跳到 1262.09 pt，截图为 ios/build/current/history-original.png 和 history-drift.png。修复后 historyDrag7 和 historyDrag8 两次分别用时 51.554 和 51.380 秒，最后一次原消息的时间标签从 198.83 pt 到 198.72 pt。四组截图见 live-historyBefore1.png 到 live-historyBefore4.png 和对应的 live-historyAfter*.png。对照手机稿检查头像、消息方向、折叠工具摘要、长文和固定输入区。
- 加载旧页时收到新的 m.replace，仍可触发新消息提示。旧页插入或撤回回退到旧版本不触发新增提示。事件判断有测试覆盖，真实 Agent 正在输出时并发翻页及断线恢复尚待验证。
- historyDrag9 在深色、XXXL 字号下第四页从 206.00 pt 到 206.16 pt，四页均通过，用时 95.020 秒。实图 dark-historyBefore1.png 至 dark-historyBefore4.png 和 dark-historyAfter*.png。长助手名在导航栏中截尾，正文会换行、输入区和头像保持可见。模拟器设置已还原为浅色、large。
- Xcode 26.3、Swift 6.2.4、Simulator SDK 26.2、iPhone 17 Pro iOS 26.3.1。scripts/check.sh 和签名构建通过，141 项常规测试通过，11 项按需测试默认跳过，另行运行 localMatrixHistoryBoundaries 通过。Xcode 启动时仍出现模拟器服务连接提示，正式两轮测试成功且留存共 16 张实图。arm64 与 x86_64 模拟器包已解压验签、比对调试库、安装和启动，见 avatars-history-final.png。AgentTeamsMobile-simulator.zip 的 SHA-256 为 a2d899492074b0e33862a274c3f52c736608f8b734f01476d977c41c833669c1。

### F11 跨页末读与失败恢复

- 复核 Dashboard 89eda67 的 src/components/dashboard/sections/chat/ChatRoom.tsx 第 419–448、476–494 行和 structures/TimelinePanel.tsx 第 29–65 行。普通会话用 m.fully_read 绑定原事件或编辑，找到合并行的下一条可见消息才画分隔线。按房间游标补取历史，已知标记缺失、拉取失败时保留重试和手动回到最新的选择。指定消息、@ 跳转、任务房间、归档及加密房间跳过这段自动查找。仅修改 ATUI，ATCore、接口和回执格式不变。
- 本机观察到有通知计数但没有 m.fully_read 的房间，也有通知数为零但末读标记落后的房间。没有标记且有通知时选择首个有正文的已加载页，从可见内容开头阅读，避免把 12 个通知当成 12 行，不加推测的分隔线。默认首批仍为 50 个事件。AT_IOS_READ_POSITION=1 单独登录，真实请求另一次 limit=1 的 /sync，对照普通首批。最后一轮核对 10 个房间，8 个房间发生分页，含 1 个明确分隔位置和 4 个只有计数的房间。检查本地计数和末读标记未被改变。另有跨两页、编辑原件在上一页、503、重复游标及免查询场景的单元和请求契约测试。
- 用隔离的临时测试工程将真实 /sync 窗口缩小到 1，直达已加入的目标房间并在客户端拦截回执写入。首次自动走查发现分隔线在屏外，修复后 readProbe2 和 readProbe3 分别在 368.67 pt 和 368.70 pt 定位成功。后者在首个分页请求注入一次网络中断，点击重试后用真实服务重新加载，通过 24.059 秒走查，未记录到回执调用。测试不包含整机断网或跨设备已读写入。分隔线单独截取以免附带无关房间内容，见 ios/build/current/live-readMarker.png。无标记、暂不可读和重试后分别见 live-unmarked.png、live-readError.png、live-retry.png。
- 正常工程运行 testInboxAcrossTabs 耗时 12.929 秒。对照手机稿复查助手、团队列表、团队房间与工作台的头像、摘要和导航。见 read-position-inboxAssistants.png、read-position-inboxTeams.png、read-position-inboxTeamRooms.png 和 read-position-inboxBoard.png。本轮没有新的可点提醒，前台即时到达和跨端 @ 仍待验。
- Xcode 26.3、Swift 6.2.4、Simulator SDK 26.2、iPhone 17 Pro iOS 26.3.1。scripts/check.sh 和签名模拟器构建通过。146 项常规测试通过，12 项按需测试默认跳过，另行执行 localReadPosition 通过。Xcode 启动时有模拟器服务连接提示，自动化用例及附件导出成功。交付包解压验签、二进制比对、arm64 和 x86_64 架构、安装启动均已核对，见 avatars-read-final.png。临时测试标记在测试程序检出两项，交付程序为零。AgentTeamsMobile-simulator.zip 的 SHA-256 为 cd72d2797531c2d842a09dadfa621e34f275fd01f7802c105040ff627f9595b7。

### F29、F49 识别语言与权限恢复

- 对照 Dashboard 89eda67 的 docs/voice-input.md、chat-composer.tsx 第 633–642 行、speech-transcript.ts 和 voice-input.tsx。识别默认中文，长按话筒或在首次提示中选择 English、中文或系统语言。原生 Speech 按单一语言工作，系统语言跟随设备，未实现自动检测或百炼识别。仅对中文识别的新文字用系统繁简转换，原文和用户编辑不转换。原草稿末尾没有空白时追加一个空格。按房间和话题隔离，编辑和发送时禁用话筒。
- 本机转写在权限申请后不可用时停止，不能悄悄转为网络识别。录音中断或输入设备移除时保留部分结果，过期回调不能改写编辑内容。已覆盖多段追加、中断和繁简转换。ATCore 与协议未变。
- iPhone 17 Pro iOS 26.3.1 连接本机服务，AT_IOS_VOICE_DRAFT=1 验证首次显示本机转写、英文提示可能发送至 Apple、切回中文、取消保留原文、长按选择，未点录音或发送。浅色 large 用时 21.095 秒、深色 XXXL 用时 20.721 秒。对照手机稿和原型缩短提示面板，图见 ios/build/current 下 live- 和 dark- 开头的 voiceLanguage、voiceEnglish、voiceCancelled、voiceMenu 四组 PNG。已还原模拟器浅色 large。
- 独立测试应用使用同一 VoiceButton，单独拒绝该应用的麦克风权限。首次截图发现提示过高，缩小后复测通过，9.780 秒。live-micDenied.png、live-micReturn.png 显示设置入口和取消后续写成功。已卸载测试应用。未改变正式客户端权限，未采集音频。真机授权、收音与计时、系统识别和实际来电中断仍待验。
- Xcode 26.3、Swift 6.2.4、Simulator SDK 26.2，scripts/check.sh 通过，149 项常规测试通过，12 项按需跳过。Xcode 在诊断收集时报告无法定位 simctl，模拟器测试结果通过，附件可导出。签名模拟器包构建、解压验签、调试库比对、arm64 和 x86_64 架构、安装启动已核对，见 avatars-voice-final.png。该版 SHA-256 为 a21736022be31ce1003000d3a4712892509124edbc5686bca9700cc8326405e0。

### F05、F13 团队成员头像

- Dashboard 89eda67 的 ChatSection.tsx 第 367 行、MembersSidebar.tsx 第 39 行和 MessageBubble.tsx 第 559 行按完整 Matrix ID 查找账号，再由 AccountAvatar 加载头像。核对 AgentTeams 2676de169 的 agentteams-controller/api/v1beta1/types.go 中 TeamMemberSpec，以及 internal/server/types.go 的 humanMembers。沿用现有团队数据的 admin.matrixUserId 和 humanMembers[].matrixUserId，不增加成员管理或目录请求。优先使用 Matrix 成员头像，无 mxc 时对已确认的身份读取 Dashboard 头像，缺少 ID 时保留本地预设。ATCore、请求和模型不变。
- 本机两个团队共两次引用同一个真人账号。本人与 Agent 的 Dashboard 头像读取通过，localDashboardFilesAndAvatars 用时 0.519 秒。第二位真人自定义头像还需不同测试账号。成员同名跨域、管理员、本人、Agent、缺少 ID 及移除团队的身份匹配已通过单测。
- iPhone 17 Pro iOS 26.3.1 连接本机服务，testAssistantContextAndEdgeBack 和 testInboxAcrossTabs 合计 33.298 秒通过。对照手机稿检查分组、本人靠右、Agent 靠左、标题与成员列表头像，团队群聊显示四人组合。见 ios/build/current/team-avatar- 开头的 assistants、conversation、context、inboxTeams、inboxTeamRooms、inboxBoard 六张 PNG。未发送消息或保存提醒。
- Xcode 26.3、Swift 6.2.4、Simulator SDK 26.2。scripts/check.sh 构建通过，150 项常规测试通过，12 项按需跳过，上述真实接口用例另跑。Xcode 有模拟器服务连接提示，两个界面用例均成功并导出附件。签名模拟器包已解压验签、比对调试库、核对 arm64 及 x86_64、安装并启动，见 avatars-team-final.png。AgentTeamsMobile-simulator.zip 的 SHA-256 为 d15c6b7b8cb1a7c342333128bed19dcaa2a77dcc70b273e58d017118fd0c27be。

### F07、F11、F15、F49 键盘打开时的流式更新

- 对照 Dashboard 89eda67 的 ScrollPanel.tsx 第 166–197、271–273 行和 use-matrix.ts 第 914–927、1088–1139 行，核对 AgentTeams 2676de169 的 plugins/agentteams-matrix-channel/agentteams_matrix/channel.py 第 3550–3574 行。编辑用 m.replace 指向原事件，m.new_content 提供完整快照。仅修改 ATUI 和测试，ATCore 与协议不变。
- 修复前，iPhone 17 Pro 打开软键盘，消息列表高度 1794 pt，visibleRect.maxY 为 1943 pt，底部遮挡 391.33 pt。读者距底部 242.33 pt，旧逻辑仍跟随，并向服务端提交了未看到的编辑。单测在修复前复现键盘及仅输入栏两种误判。现在按实际可见底边判断，保留 28 pt 跟随阈值。
- 深色 XXXL 首次复测时，屏外长气泡增长和列表高度变化同时发生，模拟器出现卡顿，主线程采样持续命中 SwiftUI 懒加载布局。调整默认滚动锚点没有解决。改为用底部安全区显示实时到达的「新消息」，显式定位的「回到最新」仍单独占一行。正常工程 testResolvedCodexApproval 31.281 秒通过，工具参数、结果和全文可读，复制和回到最新互不遮挡。见 stream-externalTool.png、stream-expandedTool.png。
- 本机 127.0.0.1:18080 新建无邀请私有房间，校验仅本人加入。临时测试工程仅额外直达此房间并补齐 19 条可见历史，ChatView 与交付版逐字节一致。独立会话发送实际 Matrix 测试消息、连续编辑及后台期间的过渡版和终稿。每次按界面反馈继续，未调度客户端等待。独立查询 m.fully_read 确认首段和第二版已读，上翻后连续编辑及继续打字不推进，点击「新消息」后推进，回前台后跟进终稿。全程原时间标签 ID 保持，草稿 Draft F15 可直接续写，终稿只有一条且输出提示消失。已退出该测试房间，加入列表恢复 19 间，未给其他用户或 Agent 发消息。
- iOS 26.3.1，f15scroll10 深色 XXXL 22.775 秒，锚点 318.33 → 318.33 pt。f15scroll11 浅色 large 22.310 秒，235.83 → 235.83 pt。此前有一次仅剩三条首批可见历史的结果未计入。对照 streaming-reply.png，键盘上方入口和输入焦点保持，消息随同一气泡扩展。自测发送人是本人，气泡靠右。图片在 ios/build/current，以 stream-dark- 和 stream- 开头，分别为 firstFrame、secondFrame、readingHistory、arrived、editedDraft、followingAgain、finalFrame。此次未覆盖 Agent 实际推理中物理断网、多人交错及 iOS 17 的回退路径。
- Xcode 26.3、Swift 6.2.4、Simulator SDK 26.2。scripts/check.sh 通过，151 项常规通过、12 项按需跳过。另行运行 AT_IOS_LOCAL_SELF=1 的 localMatrixEditsAndReceipts 通过，0.341 秒，覆盖引用下方继续编辑原文、终稿回执和撤回后恢复上一版本，并退出该用例自己的房间。Xcode 有模拟器诊断连接提示，最终自动化结果通过且可导出截图。临时工程已清理，测试房间标记只在测试程序中检出。已恢复浅色 large，交付包解压验签、调试库比对、arm64 与 x86_64 架构、重新安装与启动通过，见 avatars-f15-final.png。AgentTeamsMobile-simulator.zip 的 SHA-256 为 dcf3fae9b14160a15f790b761e82d63d26054a895ee678194fef614e87b7986e。

### F08、F24、F30、F48 Matrix 发送结果与草稿

- 本机 127.0.0.1:18080，无邀请的私有房间，确认仅本人加入。iPhone 17 Pro，iOS 26.3.1。临时工程直达测试房间，预填工程图标，限制只向该房间发送测试内容。只在测试工程中断或延迟请求，上传、消息、同步和独立登录查询均走真实服务。不是物理断网。未给 Agent 或其他成员发消息。
- 第一轮 41.994 秒，发现同步先到时气泡已显示已发送，输入框仍在等待原请求。第二轮 38.059 秒，模拟 HTTP 响应延迟 15 秒，发送后 3 秒内已捕获输入框恢复且原请求取消。测试覆盖同步确认后时间线重置，保留同房间发送串行和账号隔离。群控失败项确认、发送者跨域、事件类型、错误房间、仅正文含事务字段和重放已做单测。未在运行中的 Agent 上发起群控。
- 两轮分别查询到四条消息。图片在上传完成后、写消息请求发出前注入网络错误。重试沿用同一事务及媒体地址，每轮只有一次上传。下载图片均为 7,955 字节，与工程图标逐字节相同。服务端接收后丢弃响应并将同步延迟 6 秒，未修改的失败草稿自动清除，已续写的文本保留。对照手机稿核对本人头像靠右、键盘上方输入区和重试提示。见 ios/build/current/ 的 delivery-imageFailed.png、delivery-imageConfirmed.png、delivery-awaitEcho.png、delivery-lateConfirmed.png、delivery-before.png、delivery-earlyConfirmed.png、delivery-keepChange.png。
- 第三轮 19.754 秒，上传完成后延迟 8 秒交回媒体地址，模拟器显示「等待服务器确认…」，保留键盘和配文编辑，禁用重复发送与移除。编辑配文后恢复可发送，手动提交仅上传一次。独立查询只见带新配文的一条图片消息，下载与原件相同。见 delivery-uploadPending.png、delivery-uploadEditing.png、delivery-uploadReady.png、delivery-uploadSent.png。退出测试房间后仍加入原 19 间。
- Xcode 26.3、Swift 6.2.4、iOS Simulator SDK 26.2，scripts/check.sh 构建通过，155 项常规测试通过，12 项按需跳过。另行运行 localMatrixEditsAndReceipts 通过，0.387 秒。Xcode 提示模拟器诊断连接异常，三轮自动化均成功并已导出附件。已核对临时房间标记仅在测试程序中，移除临时工程及设备上的测试日志。正常工程构建的模拟器包已解压验签、比对动态库、核查 arm64 和 x86_64 架构、安装启动。见 avatars-delivery-final.png。AgentTeamsMobile-simulator.zip 的 SHA-256 为 aae106c57f2a2fc3392f1f85ce4284473c1323d9ea2afa87b325f4847c890a68。

### F04、F05、F33、F34、F39、F40、F49 大字布局和触控热区

- 对照设计规范第 123、144–148、163 行和 lime-mobile.png。首轮 axScan1 发现「个人文件」菜单外框高 44 pt，但实际交互区域只有 14.33 pt。另有测试误找仅进入项目后才出现的「全部产物」，已改为等候「刷新产物」。axLarge1 的探索检查显示，最大辅助字号下产物筛选只剩「全…」，任务标题与状态、团队名与负责人相互挤压。两轮均仅作修复前的诊断。截图见 ios/build/current/ 下的 ax-default-before- 和 ax-large-before- 系列。
- 文件区菜单的最小尺寸与点击范围移入标签。看板和文件搜索共用 44 pt 热区，辅助字号使用短提示，保留完整读屏名称。会话分组加标题特性，未读数标明单位，团队成员姓名与角色合并朗读。辅助字号下会话时间、任务状态、项目和负责人分行，产物筛选分两行，长路径可横向滚动。限制了狭窄热区中装饰图标的放大范围，正文继续按系统字号缩放。
- iPhone 17 Pro，iOS 26.3.1，使用 127.0.0.1:18080 已登录账号。MobileUITests/AssistantNavigationTests/testNavigationAccessibility 需要 TEST_RUNNER_AT_IOS_LIVE_UI=1、TEST_RUNNER_AT_IOS_TEAM=dev-team 和模拟器软键盘。可将 TEST_RUNNER_AT_IOS_AX_SIZE 设为 UICTContentSizeCategoryAccessibilityXXXL。XCTest 对助手、团队列表、团队详情、任务看板、产物、我的文件检查 hitRegion、sufficientElementDescription 和 trait。实际点击两个搜索框和文件区菜单中心下方 20 pt，分别核对键盘、焦点和团队选项。未选择团队写入或发送消息。
- axNormal3 五项共 122.854 秒通过。覆盖上述六页、团队返回、状态和项目搜索切换、产物三级目录及 HTML 预览、图片侧滑返回。axDeepLarge1 最大辅助字号下进入 dev-team 独立任务，查看 7 个文档中的 index.html，侧滑、跨页恢复筛选、逐级返回通过，30.218 秒。axNarrowLarge1 在同一模拟器用临时入口将 RootView 限制为左对齐 320 pt 并指定深色，最大辅助字号下六页通过，28.521 秒。右侧黑色区域为剩余的模拟器宽度。ATUI 与正常工程逐文件比对一致，已清理临时工程。截图前缀 ax-default-、ax-deep-、ax-narrow-。
- 初查另有系统文字裁切和对比度提示，含压缩摘要、单行预览、列表视口边界及截图中显示完整的文字。六页检查不含这两类全屏自动判定。对照实际截图检查布局，并用 StyleTests 分别解析浅深色的前景和背景，正文、辅助色、进行中与等待中在三种底色上均达到 4.5，黄绿主按钮配深色字约为 12.08。仍需实际 VoiceOver 焦点顺序、朗读、全页面对比度和小屏真机核验。
- Xcode 26.3、Swift 6.2.4、Simulator SDK 26.2。scripts/check.sh 通过，156 项常规测试通过，12 项按需联调默认跳过。另行执行 localDashboardFilesAndAvatars、localTaskProgress、localArtifactCatalog，三项共 0.792 秒通过。4 个主任务进度一致，24 份产物 SHA-256 全部匹配，其中 20 份归属节点。仅改 ATUI、测试和验收记录，ATCore、公共模型和协议无变化。
- 正常工程 axLarge3 最大辅助字号六页回归 28.441 秒通过，截图前缀 ax-large-。Xcode 有模拟器诊断连接提示，最终测试均成功并导出附件。正常包已解压验签、比对动态库，核查 arm64 和 x86_64 架构，重新安装启动，见 avatars-ax-final.png。AgentTeamsMobile-simulator.zip 的 SHA-256 为 758bd87ca38e4aba17e2892a3ec5cf736a51585f156008267a619eff0111d23f。

### F10、F14、F16、F17、F49 历史搜索与执行过程

- 对照 app-client-prototype.html 第 114–118、249–256 行和设计规范第 81–83、145–148 行。执行摘要采用动作、次数两行，右侧状态和展开按钮，最小高度 46 pt。长名称可换行，大字时信息纵向排列。整轮状态和单次结果分开，等待提示按发送者、线程和启动事件关联。耗时缺失时按协议记录中的条件估算，不显示虚构的精确值。
- 历史搜索曾命中审批后留在最新消息，见 f17-before-afterSearch.png 和 f17-debug3.png。复用原消息定位，先停止跟随最新，再查找编辑或折叠后的展示行。XCUITest 要求「已批准」在可触达区域，检查不再提供审批选项、参数可收起、摘要的高度和展开状态、复制入口不与回到最新重叠。见 process-processSummary.png、process-approvalDetails.png、process-externalTool.png、process-expandedTool.png。截图中的工具记录来自本机既有历史，未执行该工具。
- toolsProof3 临时副本在工具区域强制走减少动态效果分支，用独立命名的 iOS 剪贴板验证两个复制按钮。参数 595 字节 6 行、结果 242 字节 10 行，回读与完整显示字符串逐字节相同，均显示「已复制」。见 tool-parametersCopied.png、tool-resultCopied.png、tool-expandedTool.png。未写通用剪贴板，未更改系统设置。测试副本、独立剪贴板和临时计数均已清理。
- scripts/check.sh 工程检查及通用模拟器编译通过，常规 162 项通过，另 12 项按需跳过。首轮并行查询时一次登录返回 429，单独再测通过。最终按两组重跑四项真实历史契约，通过 9 对助手执行状态、8 页消息合并和 3 个原事件恢复、1 对停止记录、2 对审批记录。未发送消息或创建新任务。实时待审批、Ask User 与跨端处理仍待验证。
- Xcode 26.3、Swift 6.2.4、iOS Simulator SDK 26.2，iPhone 17 Pro、iOS 26.3.1。常规工程 toolsNorm2 和 toolsNorm3 连续通过同一路径，分别 34.245 秒、31.602 秒。Xcode 报模拟器诊断连接异常，恢复挂起的测试进程后取得完整结果和截图。常规工程重新构建，arm64 与 x86_64 包解压验签、动态库比对、安装和启动通过。见 ios/build/current/avatars-tool-final.png。AgentTeamsMobile-simulator.zip 的 SHA-256 为 ccd5c15286e88203ac40510738c50e194066586ec06b060b0efaf457978758b1。

### F41、F42、F49 文件下载失败与返回

- 对照设计规范第 45、102、156 行及交付表 F42。标题保留文件名，来源、大小和错误操作留在一屏。403 显示「返回上一页」，404 避免泄露对象是否存在。未收到完整原件时隐藏分享与保存。常规工程中不添加测试路由或固定文件名。
- 旧实现的两条回归断言分别复现将 HTTP 206、204 当作完整原件。修复后验证分段、无内容、连接中断、重新下载、有效空文件及团队身份失效。团队文件读取与保存分别处理 Dashboard 重新验证，没有自动重放写入。
- iPhone 17 Pro 模拟器、iOS 26.3.1，搜索本人已有 PNG。临时测试工程仅针对该个人文件替换单次请求，其他页面连接本机服务。独立回环端点未收到 Cookie 或 Authorization，分别返回 403 和在声明 4096 字节后只发送 3 字节并断开。客户端提示无权访问或连接中断。403 不提供重试，返回后选中原搜索结果。测试未修改成员权限、文件或全机网络。此项不作为其他角色的真实 403 验收。
- 本机 Controller 同一账号个人目录的不存在路径返回 404，同一原件请求 bytes=0-1023 返回 206 和 Content-Range bytes 0-1023/29553，均未出现分享。断连后点重试收到完整的 HTTP 200、29553 字节，原图可见，侧滑返回搜索词及原行保留。默认字号和最大辅助字号两轮分别 22.331、21.949 秒。见 ios/build/current/recovery-denied.png、recovery-deniedBack.png、recovery-missing.png、recovery-partial.png、recovery-interrupted.png、recovery-workImage.png、recovery-workBack.png 和 recovery-large-*.png。临时工程、回环进程和状态计数已清理。
- localDashboardFilesAndAvatars 核对真人和助手头像、团队小文件的字节及大小。localArtifactCatalog 核对 4 个主任务 24 个文件，其中 20 个来自节点，24 个 SHA-256 全部匹配。
- 常规工程 fileNorm1 和 fileNormLarge 分别 13.073、13.261 秒。下载或分享可点击且高度至少 44 pt，侧滑后原行可点击，搜索词完整保留。最大字号时搜索框随插入点滚动显示末尾，文件名在列表中间截断，预览导航栏显示完整文件名。见 f42-normal-workImage.png、f42-large-workImage.png、f42-large-workBack.png。
- Xcode 26.3、Swift 6.2.4、iOS Simulator SDK 26.2。scripts/check.sh 通过，165 项常规测试通过，12 项按需跳过，其中两项真实服务测试另行通过。Xcode 提示模拟器诊断连接异常，恢复测试进程后取得四次测试结果和截图。常规工程 arm64、x86_64 模拟器包已解压验签、比对动态库、安装并启动，见 avatars-file-final.png。AgentTeamsMobile-simulator.zip 的 SHA-256 为 759aad1715dd425b8d1739216816e6c9598fa649ea4b3437a345e6c250c93ca9。

### F35、F37、F49 任务事件、缺失节点和 Trace 重试

- 对照设计第 42、97 行任务页签及任务事件规范。实测本机 #1854 五节点主任务。AT_IOS_EVENT_TASK 选择唯一标题，localTaskEventHistory 核对并发读取及每个节点的独立请求，5/5 份元信息一致，合并 29 条、时间倒序、标识唯一。首轮并发读取 23 ms，包含登录、独立请求和退出在内用时 0.309 秒，单次观测不作为性能基线。
- 模拟器常规工程 eventNormal2 用时 22.160 秒。首次检查 44 pt 触控高度返回 43.99999999999997，断言容许 0.001 pt 浮点误差。Trace 和重试均返回 503，时间线依然可读，打开验收交付节点并返回。首次检测到的旧截图见 event-before-timeline.png。
- eventPartial1 临时副本对首个子节点的第一次 GET 使用不存在的随机节点名。四个有效节点和主任务仍显示 24 条，出现 1 个节点暂无可读事件记录提示。重试后恢复 29 条。按节点统计请求次数由 1,1,1,1,1 变成 1,1,1,1,2，打开该节点详情另读一次。总用时 24.033 秒。见 ios/build/current/event-retry-missingHistory.png 和 event-retry-timeline.png。仅使用已有任务，未创建或修改任务，临时工程和请求计数已清理。
- 本机返回的配置缺失提示对应 Controller observability_config.go 第 333 行。另经容器状态及日志核实 main-dev-tracing-collector-1 重启，打开 /var/lib/otelcol/exporter_otlphttp_langfuse_traces 时权限不足。两者是独立现象，未修改部署。成功查询、有真实长输出的步骤、项目任务 Trace 及服务端慢响应仍待验证。
- 最大辅助字号下，eventLarge1 原固定标题只显示到「Issue #18…」。现将全标题和状态移入可滚动内容，三页签保持可见。时间和事件名称分行，负责人可用整行。普通字号保持原固定标题。eventLarge2 的测试滑动越过了已可见的按钮，改为仅在目标不在可点击区域时滚动。eventLarge3 通过，24.250 秒。见 event-large-before-timeline.png、event-large-timeline.png、event-large-traceRetry.png、event-large-eventLink.png、event-large-eventNode.png。
- eventNormal3 常规默认字号回归 23.013 秒，见 event-final-timeline.png、event-final-traceRetry.png、event-final-eventLink.png、event-final-eventNode.png。Xcode 26.3、Swift 6.2.4、iOS Simulator SDK 26.2，iPhone 17 Pro、iOS 26.3.1。scripts/check.sh 通过，168 项常规测试通过，13 项按需跳过，另行运行上述真实任务测试。Xcode 报模拟器诊断连接异常，恢复挂起的测试进程后取得结果与截图。常规模拟器包含 arm64、x86_64，已解压验签、比对动态库、安装并启动，见 avatars-event-final.png。AgentTeamsMobile-simulator.zip 的 SHA-256 为 1adafa1baae97c779d41e38199ebc0a59a01c3ee23bfe538af94a52065865ab9。

### F09、F12、F23、F24、F49 提及与收件人

- 本机 127.0.0.1:18080 只读核对 19 间房，按房间计 36 条候选记录。24 条带 m.mentions 的消息里有 5 条正文未匹配全部提及标记。气泡补充显示缺少的账号。历史执行回放核对 9 组运行和完成事件，其中直接控制 3 组，群聊控制 6 组。未向任何房间发送消息。
- iPhone 17 Pro、iOS 26.3.1 的已读团队助手会话，正常字号 mentionCursor1 用时 28.614 秒，最大辅助字号 mentionLarge3 用时 24.360 秒。点击 @、关闭、无匹配、键入过滤、选择、删除、邮箱不触发、移动光标在句中提及后继续输入均通过，清空草稿后发送禁用。见 build/current/mention-normal-mentionList.png、mention-normal-mentionMatch.png、mention-normal-mentionCursor.png，以及 mention-large-final- 下的同名后缀截图。
- 对照手机会话稿，保留紧凑工具栏、头像与正文对齐、发送键和 44 pt 点按区域。最大字号首轮候选区未完整显示头像和账号，见 mention-large-mentionList.png。修正后将大字输入拆为两行布局，候选区账号换行并可滚动，候选行字号上限为第一级辅助字号。输入正文仍按系统字号变化。句中插入依赖 iOS 18 的原生选择范围，iOS 17 仅在末尾识别和插入，未做 iOS 17 真机走查。
- 同名跨域、退出房间、引用自己、撤回占位、编辑的新旧接收人、不同能力下的群控请求和多目标停止拦截均已测试。跨账号实际通知、运行中的多 Agent 补充与排队自动送达待验。回复与群控协议详见 ProtocolChanges.md。
- Xcode 26.3、Swift 6.2.4、iOS Simulator SDK 26.2。scripts/check.sh 通过，175 项常规测试通过，14 项按需跳过，其中 localMentionDirectory 与 localAssistantExecutionHistory 另行实测通过。模拟器诊断服务连接异常时恢复挂起的测试进程，保留 xcresult。常规 arm64 和 x86_64 模拟器包解压、验签、动态库比对、安装及启动通过，见 avatars-mention-final.png。AgentTeamsMobile-simulator.zip 的 SHA-256 为 7325dc1df0f3c291a0b25d739d2e0e8c3348eddd5714311cffa9e5ee906b6b5f。

### F07、F10、F11、F49 房间历史检索和定位

- 使用本机 127.0.0.1:18080 的已读 agentteams-team 助手会话，按原型的顶栏放大镜进入。使用键盘输入，查看名称、日期、时间及突出关键词的两行摘要，选择结果后收起检索区并回到会话。单个字符和归档会话仅搜索已加载内容，两个及以上字符检索服务端。服务不可用时保留本地命中，允许重试和手动加载历史。搜索面板不主动标已读，搜索响应不会写入房间时间线或更新历史游标。
- 开启 AT_IOS_ROOM_SEARCH 后独立登录执行 localRoomSearch。1853 在初始同步命中 6 条，服务端首批 50 个原始事件中有 19 个编辑，合并后显示 21 条。第二页合并后 40 条。另按群控类型补查得到 1 条，合计 41 条，与独立读取的 8 页历史逐条核对正文及完整发送者，全部一致。未发消息、确认审批或改变任务。索引分词随服务端变化，不能从这次记录推断任意关键字都能穷尽所有历史。
- 第一轮按原始事件 ID 比对只找回 40/50，缺少的 10 个均为已折叠编辑。原消息和发送人校验覆盖 50/50。按每页 2 条独立验证游标无重复。协议测试覆盖房间过滤、跨房间结果、重复游标、401、403、404、405、503、无权限和加密房间，未在本机停用索引。
- roomSearch1 使用了 XCTest 不提供的等待方法，已改为谓词。roomSearch2 滚过首个命中后仍查找原按钮，改为在可视区中选择。最大辅助字号首轮无法看全计数，第二轮收键盘时相同文字重新触发查询，41 条退回 22 条。调整搜索区布局、对重复输入去重，加入滚动前后条数相同的断言。roomSearchLarge3 通过，27.747 秒。长消息定位到开头，已能看到 Issue 编号。截图见 build/current/search-ax-searchPage.png、search-ax-searchComplete.png、search-ax-searchEarlier.png、search-ax-searchJump.png 和 search-ax-searchBack.png。
- iPhone 17 Pro、iOS 26.3.1 常规字号 roomSearch4 通过。跨页结果滚动后仍有 41 条，历史原消息高亮及回到最新通过，25.648 秒。另在同一房间定位已处理的 Codex 工具审批、展开参数，确认无重复决策按钮，19.096 秒。对照手机会话稿保留紧凑搜索框、命中时间、原会话左右头像和折叠工具。截图见 build/current/search-final-searchComplete.png、search-final-searchEarlier.png、search-final-searchJump.png、search-final-searchBack.png、search-final-approval.png 和 search-final-approvalDetails.png。
- Xcode 26.3、Swift 6.2.4、模拟器 SDK 26.2。scripts/check.sh 通过，182 项常规测试通过，15 项按需跳过，localRoomSearch 另行实测通过。诊断服务连接异常时恢复挂起的测试进程，保留 xcresult。常规模拟器包 arm64 及 x86_64 已解压、验签、比对、安装并启动。见 avatars-search-final.png。AgentTeamsMobile-simulator.zip 的 SHA-256 为 d4ba0461486e72202b97e11866b9dd0ea329c19f813d112b5dc3e6b231df08aa。

### F05、F11、F32、F50 平台助手提醒复核

- iPhone 17 Pro、iOS 26.3.1，127.0.0.1:18080，L1。安装常规包时看到 07:03 的平台提醒。使用 AT_IOS_READ_DIGEST=AgentTeams助手 和 AT_IOS_BEFORE_DIGEST=1 运行 localDigestReceipt，独立登录确认该房间仅有一条未读，收件人是当前完整 Matrix 账号，最新事件即此提醒。记录更新时间用于走查后比对。
- platformDigest1.xcresult 的 testInboxAcrossTabs 通过，27.669 秒。助手和工作台各展示同一条平台提醒，我的团队未混入平台助手私聊，dev-team 详情头像与角色正常。打开提醒定位到 07:03 原消息，高亮后点击回到最新，侧滑返回，待处理入口和角标消失。旧用例原先超过 128 字符的标签定位问题此次已回归通过。未向 Agent 发送消息或调整提醒配置。
- 再次独立登录，指定 AT_IOS_DIGEST_TIMESTAMP 固定到刚才记录的那条提醒。确认 m.fully_read 已覆盖该事件，提醒不在未读列表内，房间未读数为 0。之后重新安装并启动上一节同一份模拟器包，角标未再出现。此项证明同账号独立会话已读同步，仍需前台即时到达和其他平台联测。
- 对照手机稿核查助手头像、两行摘要、待处理数字、工具折叠和返回位置。见 build/current/platform-final-inboxAssistants.png、platform-final-inboxTeams.png、platform-final-inboxTeamRooms.png、platform-final-inboxBoard.png、platform-final-digestTarget.png、platform-final-digestRead.png 及 avatars-digest-final.png。scripts/check.sh 复跑通过，182 项常规测试通过，15 项默认跳过，另行执行上述两次真实提醒契约检查。

### F29、F49 输入栏与设备端转写

- 对照原型第 289–290、452–464 行及 Dashboard 89eda67 的 docs/voice-input.md 和 voice-input.tsx。已授权且设备支持本地识别时，点击话筒即可录音，再点完成。录音、计时、取消、转写和失败反馈位于输入栏上方。完整结果追加到当前房间和话题的原稿，光标移至末尾，可编辑后手动发送。识别期间拦截发送、编辑历史消息和排队。中断保留的片段须明确选择采用，取消、离开或迟到的回调不能写入其他草稿。保持 ATCore 和服务端协议不变。
- 临时模拟器应用单独获得语音识别权限，无麦克风权限描述，直接编译正式 SpeechInput、VoiceStatus 和 VoiceButton。用 Tingting 本机合成 7.15 秒中文，16 kHz 单声道。仅在 zh-CN 支持设备端识别时，每 100 ms 输入 1600 帧，设置 requiresOnDeviceRecognition = true。未使用麦克风、未上传音频、未发送消息，未更改正式 App 的语音或录音权限。实际识别出“客户支持团队”和“明天下午3:00召开会议”，断句和标点与原稿有差异。
- 临时应用走查 speechBuffer3.xcresult 用时 23.991 秒。点击 44 pt 取消按钮下缘后仅有“原有草稿”。模拟中断后原稿保持不变，点击采用片段才写入，再次输入整段后显示追加 2 次，键盘输入 OK 后提示消失。见 build/current/voice-buffer-live.png、voice-buffer-final.png、voice-buffer-cancelled.png、voice-buffer-partial.png、voice-buffer-adopted.png、voice-buffer-appended.png、voice-buffer-edited.png。中断由测试应用显式触发，真机采音、耳机断开、来电、60 秒边界及真机权限恢复仍待验。
- 初测最大的辅助字号下，录音提示和中断原因被截断。改为简短状态，保留读屏完整标签，中断原因与操作分行。深色最大辅助字号复测 speechBufferAX2.xcresult 通过，10.906 秒。完成按钮可提前结束，第二段中断后点取消，首段和原稿均保留。见 build/current/voice-large-recording.png、voice-large-stopped.png、voice-large-interrupted.png、voice-large-discarded.png。临时应用已卸载，合成音频与临时用例不随客户端交付。
- 正式客户端在本机服务 127.0.0.1:18080 使用 L1 账号走查。首次面板取消按钮高度曾实测仅 42.25 pt。面板内采用 48 pt 热区后，voiceInline3.xcresult 的 testVoiceDraftCancellation 通过，22.586 秒。中英文切换、宽高至少 44 pt、下缘点击、保留 Draft 29、键盘避让及长按菜单均通过。未点击开始录音。见 build/current/voice-inline-voiceLanguage.png、voice-inline-voiceEnglish.png、voice-inline-voiceCancelled.png、voice-inline-voiceMenu.png。Xcode 结束后收集模拟器诊断时提示子进程找不到 simctl，测试结果与截图已成功导出。
- Xcode 26.3、Swift 6.2.4、Simulator SDK 26.2，iPhone 17 Pro 模拟器 iOS 26.3.1。scripts/check.sh 通过，185 项常规测试通过，另 15 项按需跳过。新增原房间与话题仅一次追加、片段需确认、空终稿保护。arm64 和 x86_64 模拟器包签名及解压后程序比对通过，安装并启动见 build/current/avatars-voice-inline-final.png。AgentTeamsMobile-simulator.zip 的 SHA-256 为 3680e83c35ca084f1dc0f808b85bf0d32022ac5fdd6b6a4cac822b19a046cd63。未连接真机。

### F07、F12、F16、F49 会话读屏与减少动态效果

- 对照 app-client-design.md 第 148、163 行和手机会话稿。先在平台助手用系统最大辅助字号检查。原时间标签仅有时分，04:09 曾折成两行，占 96 pt。标题现包含名称和角色，标记为标题。日期分隔和未读起点也支持标题导航。发送人、原事件的本地日期时间和发送、已读或流式状态合并为一条读屏标签，执行摘要仍独立展开，正文、回复和文件保留各自入口。辅助字号时发送人、状态和时间分行。保留原时间标签的事件标识，未更改已读判定、同步或 ATCore 协议。
- 在此 iPhone 17 Pro 模拟器的系统设置中确认「减弱动态效果」原为关闭，临时开启后启动客户端，搜索 READQA0403，定位原消息，展开并收起真实命令执行摘要，回到最新。临时 testSimulatorMotion 用时 29.535 秒通过，结束时读回开关为关闭。见 build/current/chat-access-motionEnabled.png、chat-access-motionLocated.png、chat-access-motionExpanded.png、chat-access-motionLatest.png、chat-access-motionRestored.png。chatMotion1.xcresult 中同批标题测试发现系统查询还包含子文本，整批失败，后续单独复测。测试未操作 Mac 的辅助功能设置，也没有修改正式客户端权限。
- 平台助手消息顶部原先只有 16 pt 高的原生多行编辑区被系统识别，外围点按可唤起键盘，系统热区审计仍报错。将原生编辑器合成一项会丢失文本框标识，已放弃该方案。用独立应用对比原生布局后，普通字号从两行起，默认内部高度约 30 pt，外围保留 44 pt，辅助字号从一行起。字号增大时三个装饰图标限制到 xxxLarge，正文和发送仍随系统缩放。引用预览保留两行并标记引用和跳转操作。输入框测试应用已卸载，未使用麦克风或授予权限。
- chatAXLarge7.xcresult 在 UICTContentSizeCategoryAccessibilityXXXL 下用时 28.802 秒。testChatAccessibility 完成热区、控件说明、特性、文字截断四项系统审计。确认标题整句、发送人与日期标签、本人已读标签、附件/提及/话筒各至少 44 × 44 pt。长按本人历史消息，菜单里有引用回复与打开话题，上滑后可见编辑、撤回并检查撤回按钮能点按。未执行编辑、撤回或发送。见 build/current/chat-max-chatAX.png、chat-max-chatMeta.png、chat-max-ownHeader.png、chat-max-ownActions.png、chat-max-moreActions.png。
- chatAXNormal7.xcresult 默认字号，testAssistantContextAndEdgeBack 17.726 秒，testChatAccessibility 15.984 秒。四项审计通过，键盘弹出后输入区未被覆盖，侧滑返回正常。分别按紧凑输入栏中心向上下偏移 21 pt 点击，上缘可唤起键盘并保留两行文字，下缘可唤起键盘。chatAXNormal6.xcresult 的语音语言切换与取消保留 Draft 29 复测 22.044 秒。对照会话稿核对头像、折叠工具、引用和键盘位置。见 build/current/chat-access-conversation.png、chat-access-keyboard.png、chat-access-chatEdit.png、chat-access-back.png 和 chat-access-voiceCancelled.png。
- 标题用名称文本承载包含角色的辅助功能标签，视觉副标题显式对读屏隐藏。UI 测试核对标题标签，自动化树可能仍列出隐藏的视觉子项。系统审计、按钮命中和截图不等同于 VoiceOver 真实朗读及焦点顺序，后者仍待真机验证。chatAXNormal6 的 Xcode 诊断收集子进程曾提示找不到 simctl，两组最终走查均未再报，截图和安装启动单独核验。
- Xcode 26.3、Swift 6.2.4、Simulator SDK 26.2、iOS 26.3.1、本机 127.0.0.1:18080。scripts/check.sh 及双架构模拟器构建成功，常规 187 项通过，按需 15 项跳过。新增两项检查覆盖原事件时间、发送人、回执、流式状态、停止与工具摘要。arm64 与 x86_64 包解压验签及二进制比对通过，重装、启动并恢复账号和既有未读，见 build/current/avatars-chat-access-final.png。AgentTeamsMobile-simulator.zip 的 SHA-256 为 eb4936b5d1a6f5dc1eede1267f737c8920037e30e49bfa76c10787490fdb5390。

### F08、F09、F12 编辑与未发送草稿

- 对照 Dashboard 89eda67 的 chat/views/MessageBubble.tsx 第 365、477–491、614 行和 ChatRoom.tsx 第 854 行，编辑使用独立状态。iOS 原先直接覆盖了现有文字，取消只清编辑标记。iPhone 17 Pro、iOS 26.3.1、main-dev 平台助手，cancelEditRed2.xcresult 复现取消后输入框残留旧指令，原稿 Keep 812 丢失。
- 进入编辑前按房间、话题保留文字、精确提及及引用。取消或提交成功后恢复，原稿为空则清空。附件、文件引用、发送失败和正在编辑时阻止再开始编辑。编辑时不将当前内容改成引用回复。无改动涉及 ATCore 或提交协议。
- 同一会话 cancelEditGreen1.xcresult 23.607 秒通过。修改前后对照 build/current/edit-original-cancelledEdit.png、draft-edit-beforeEdit.png、draft-edit-duringEdit.png、draft-edit-cancelledEdit.png。只测试编辑入口和取消，未提交内容。Swift 单测覆盖选择歧义提及、引用还原、失败草稿、附件、重复编辑和丢失 HTTP 响应后的重复 Matrix 回执。编辑成功后恢复原稿仅有逻辑和回执测试。
- scripts/check.sh 通过，190 项通过，另 15 项默认跳过。Xcode 26.3、Swift 6.2.4、SDK 26.2，模拟器构建、验签、安装、恢复账号通过。见 avatars-edit-draft.png。

## F08、F10、F11、F23、F50 群聊文件补充和阅读状态

- 12 月 13 日，main-dev 本机 18080，Controller 镜像 ID 98d433d68ffd，Dashboard local-20261213011936，dev-team-tester Harness 为 agentteams-harness-codex local-20261213011012。iPhone 17 Pro 模拟器 iOS 26.3.1，当前管理员在两个团队都是 Team Admin。未给群聊发消息、创建账号或变更权限。
- 07:28 Android 发送的 android-check.txt 为群聊执行期间的历史补充。早先 iOS 没有解析 accepted，且把 received 当成已读。首次只读测试下载 15 字节后命中关联回复，但读者断言失败。修正后 localFileSupplementHistory 在初始同步后翻一页，随后新消息进入，复测翻四页。均核对唯一请求、媒体原文、m.in_reply_to 和 org.agentteams.run.supplement_event_id 双重引用，确认回复含文件标记且原配文没有标记。回执的 Agent 和执行 ID 对应同一目标。此前已读，未读数 0。测试以 AT_IOS_STEER_FILE 和 AT_IOS_TEAM 指定文件及团队，使用独立登录并退出。
- 对照 Android 工作区 captures/20261213/tests/file-steer/cross 的 admin-android.txt 和 admin-mac.txt，当前 iOS 重新拉取的账号、补充、文件、回复、接受回执五项摘要逐字节相同，见 build/current/cross-ios.txt，SHA-256 为 320e97092ed5457c01f6cdc986a93c2d4c7e932db7feb05917be47c4eaf093b2。
- 再用当前 iOS 的 ATCore 登录，21 条任务按团队 ID、任务 ID、状态排序后计算摘要。两团队、两个管理员身份、1 个 Manager、8 个 Worker，以及个人区与 dev-team 聊天附件中的 Paste-avatar.png 均与 Android、macOS 既有管理员结果一致。两文件同为 29,553 字节，SHA-256 为 8a086201e7bb454d462ef90bc8e063728c00a5772c1453db549f9e6749665fc7。build/current/cross-roles-ios.txt 与 tests/roles 下管理员两份结果逐字节一致。只读临时对照测试已移除。
- 另复核 Android 会话 07:07–07:09 留存的 tests/roles/member 三份证据，SHA-256 均为 67a61f5f8f49c168a4917259648345a65ea9d6b8e99ac781d4bbcadccee9c3f8。普通成员仅可见 dev-team、6 条任务、4 个 Worker，Manager 为 0。那次使用 Android API 35 设备和两端 Swift 核心库，临时账号已清理。当前 iOS 没有用该账号登录。仍需普通成员实机或模拟器界面验证和三平台六组完整流程。
- 对照 streaming-reply.png、lime-mobile.png 和原型第 441 行。本人消息靠右，其他成员与工具靠左。成员列表、群聊合成头像、消息和阅读状态列表复用同一套头像。长按本人消息打开阅读状态。单目标群聊补充只在对应执行接受后显示「已补充到当前轮」，普通会话 read 不触发此文案。多目标只统计已有证据的读者，不把一人的接受当成全部执行接受。已覆盖发送时加入名单、同名不同域、旧客户端、错误执行、撤回、话题和编辑的契约，当前 iOS 发送成员快照尚未做对端 UI 确认。
- testGroupFileReceipt 首次 27.146 秒通过。其后同一补充位于四页之前，receiptUX2.xcresult 复现跳过目标落到下一条回复，见 build/current/receipt-debug2.png。滚动事务结束时仅在目标仍高亮且顶部不可见时再对齐一次。receiptUX3.xcresult 26.075 秒通过，receiptLarge4.xcresult 常规字号群聊复测 26.698 秒通过，助手最大辅助字号搜索与返回最新 28.077 秒通过。见 receipt-deep- 和 receipt-ax- 截图。大字命中工具时定位到折叠行，不能据此认定折叠内容可直接看到。
- 最终单目标文案及回执优先级通过 receiptUX5.xcresult，26.535 秒。见 build/current/receipt-final-members.png、receipt-final-history.png、receipt-final-located.png、receipt-final-readers.png 和 receipt-final-attachment.png。receipt-final-located 的单目标已补充文案与阅读状态内 dev-team-tester 的已读采用同一个接受事件。最终只读测试翻 4 页，cross-ios-final.txt 与首轮摘要完全一致。
- scripts/check.sh 通过。199 项测试执行通过，16 项环境可选测试默认跳过，另单独执行上述历史测试。Xcode 26.3、Swift 6.2.4、iOS Simulator SDK 26.2。arm64 与 x86_64 模拟器包已解压验签，比对调试动态库，安装启动后恢复助手列表与头像，见 avatars-receipt-final.png。此版 AgentTeamsMobile-simulator.zip 的 SHA-256 为 f6f43bbd8c5c37276195e543283316a9dca87a6056f23007d10d00c3340bf5da。

## F09、F24、F42、F44、F50 文件引用和会话恢复

- 12 月 13 日，iPhone 17 Pro 模拟器 iOS 26.3.1，main-dev 本机 18080，dev-team 管理员。对照 lime-mobile.png、streaming-reply.png 和原型。在草稿区保留一行团队名及文件名，点文件名预览，独立移除热区 44 pt。群聊原消息显示右侧文件行、配文和本人头像，Agent 在左侧。团队引用仍按链接传递，个人文件仍作附件。未发新消息、修改团队文件或调整团队权限。
- 首次打开团队文件遇到真实 Dashboard 401。teamRefRed 的文件选择器同时声称已连接和登录失效，要求退出。现仅提示验证 Dashboard，清除过期列表，保留 Matrix 会话及草稿。teamRefRenew 在同一模拟器临时构建中通过一次性本地管道填入安全输入框，点击正式重新验证按钮，显示团队目录并选入 Paste-avatar.png。此时旧版草稿只有移除入口，后续预览断言失败。临时代码和管道已移除，未将密码写入源码或测试配置。见 team-ref-red-chooser.png 和 ref-before-renew、choose、draft 三张图。
- 原队列在团队从权限列表消失后仍尝试发送。queuedReferencesCannotOutliveTeamAccess 先观察到自动放行与提前发送各发出一次拦截请求。修正后两种路径在无权限或目录变化时均无请求并保留待重试项。恢复相同团队与目录后手动重试一次成功。仅使用 URLProtocol 测试，没有撤销真实权限。
- teamRefGreen1 与 teamRef3 在清空草稿时未通过，录屏显示键盘操作仅删去首字符。teamRefGreen2 在侧滑返回时键盘重新弹出且遮挡草稿，见 teamRefGreen2-end.png。打开引用前先结束输入焦点后，teamRef3 回到可直接操作的原稿。对照 team-ref3-returned.png。testTeamFileReply 从 07:55 的 Agent 回复点「原消息尚未加载」，定位到 07:54 的团队文件，打开并返回原高亮位置，用时 18.837 秒。
- localTeamFileReply 用 AT_IOS_TEAM 和 AT_IOS_REFERENCE_FILE 指定已有引用，独立登录，校验无媒体 URL、唯一引用、重新编码与原正文相同、实际大小与原始文件摘要，以及提及对象的回复引用原消息并带有文件哈希前 12 位。配文不含该值。0.567 秒通过。build/current/cross-reference-ios.txt 与 Android 工作区 captures/20261213/tests/file-references/cross 下 admin-android.txt 及 admin-mac.txt 逐字节相同，报告 SHA-256 为 d578478280ca7fb0bf5c197a6e032f2534b83acab446940551e03374643bb14f。原图 29,553 字节，摘要前缀 8a086201e7bb。macOS 的证据是核心库读取，未核对其界面。旧版纯文本引用仅做契约测试。
- 最终 teamRef4.xcresult 两项均通过。testTeamFileDraft 49.368 秒，从「我的团队」进入 dev-team，输入提及及配文，选择「我的文件 → dev-team → 聊天附件」，预览 PNG 并侧滑返回，移除按钮可点击，退出群聊再进入仍是相同提及、配文、文件。移除文件后配文不变，移至行尾并清空后发送禁用。testTeamFileReply 18.124 秒，补载原文、打开文件、侧滑返回通过。十张截图在 build/current/team-reference- 下，文件名后缀为 choose、draft、preview、returned、restored、cleared、reply、original、originalPreview、originalBack，均为 PNG。
- scripts/check.sh 通过，202 项执行通过，17 项按环境跳过，另单独执行 localTeamFileReply。Xcode 26.3、Swift 6.2.4 和 Simulator SDK 26.2。arm64 与 x86_64 模拟器包已验签，ZIP 解压后动态库与原构建相同，源码和构建产物均无临时验证入口，复装启动恢复头像与账号。见 avatars-reference-final.png。AgentTeamsMobile-simulator.zip 的 SHA-256 为 817ec9ab38bab5fa090c95507d0de25cc1b3d980f3138ec3a3769f41b942f4cc。

### F21、F35、F37、F38 历史执行与验收意见

- 2026-12-13 本机 127.0.0.1:18080 只读核对。主任务 #1854 当前五节点，另有两次被替换的执行，各五条事件，原先 29 条补全至 39 条。#1853 当前六节点，另有一次被替换的执行，合计 41 条。localTaskEventHistory 分别比对七个节点的单独响应和并发结果，全量时间倒序，事件 ID 唯一。三份旧执行验收均为 fail，状态 blocked，产物接口分别返回 0、4、9 个文件。没有真实 revision 状态样本。
- 对照 lime-mobile.png 中间任务详情和设计中概要、拓扑、事件三页签，历史执行沿用节点详情层级，入口默认折叠。保持当前进度和拓扑仅按快照统计。新增 testPriorAttempts 核查两个历史入口、返回、节点产物数量、切回概要后的计数。环境变量 AT_IOS_ATTEMPT_TASK、AT_IOS_ATTEMPT_FILES、AT_IOS_ACTIVE_COUNT 对应 1854、0,4、5 或 1853、9、6。事件测试 AT_IOS_EVENT_COUNT 对应 39 或 41。
- 首次真服务 UI 走查 attemptUX1 时，OrbStack 磁盘写入失败停止，两个测试都未能打开看板任务。服务恢复后的复测结果见下文。Swift 单测和模拟器构建可离线执行，未用预览数据代替验收。

### F02、F48、F49 首次连接失败与重试

- 2026-12-13 08:20 本机容器运行环境报告磁盘写满后停止。模拟器连接 18080 失败，原界面同时显示两条错误和加载动画，见 build/current/attempt-offline.png。释放 iOS 构建缓存后，OrbStack 从外部恢复运行，本次没有启动或修改容器。
- 首次连接统一显示连接问题，账号入口和底部导航可用。重试只重启报错的同步，同时刷新未取得的账号与资源。保留已有游标、草稿和有效会话，不绕过 429。初次连接完成后仍保留原有分项错误和会话内重试。
- 临时工程首次 /sync 和 /me 调用前分别抛出一次连接失败，延迟同步自动重试到 30 秒，随后全部请求使用真实服务。coldUX1 的 testColdConnectionRetry 通过，耗时 7.490 秒。检查单个重试入口、至少 44 pt 热区和点按后恢复助手与头像，见 build/current/attempt-coldOffline.png 和 attempt-coldRecovered.png。测试工程移出工作区，交付源码无故障注入。未模拟整机断网。

### F21、F35、F37、F38、F41、F49 历史执行回归

- 本机恢复后，重复两次独立登录，localTaskEventHistory 校验 #1854 和 #1853 的事件总数、三个历史执行及文件归属，通过时间分别为 0.237 和 0.274 秒。attemptUX2 的 Trace 返回 503，点击重试后 39 条时间线和当前节点仍可打开。返回历史列表曾导致展开状态丢失，改为沿用节点半屏弹层，长验收意见折叠至五行，保留展开操作。当前节点专属分支、事件行直接打开旧执行见后续复测。意见展开后的真实读屏顺序待验。
- iPhone 17 Pro 模拟器 26.3.1，attemptUX4 浅色 35.559 秒，#1854 连续打开两条不同执行，分别 0 和 4 个文件。从旧执行预览 17 KB development-report.md 并返回，概要仍为 5/5。attemptUX5 深色 20.581 秒，#1853 有 41 个事件、1 个旧执行、9 个历史产物，概要仍为 6/6。已还原浅色。对照 lime-mobile.png 与 lime-dark.png 核对页签、标题、右侧状态、时间、文件行和返回位置。截图在 build/current/ 下，浅色为 attempt-previous.png、attempt-prior0.png、attempt-prior1.png、attempt-priorFile.png、attempt-active.png、attempt-traceRetry.png，深色为 night-attempt-previous.png、night-attempt-prior0.png、night-attempt-active.png。
- scripts/check.sh 通过，常规测试 208 项通过，17 项按环境跳过，真实服务结果单列。Xcode 26.3、Swift 6.2.4、iOS Simulator SDK 26.2，arm64 及 x86_64 模拟器包二次解压、验签、动态库比对、确认没有中断注入标记。重新安装启动后真实账号和头像见 avatars-attempt-final.png。AgentTeamsMobile-simulator.zip 的 SHA-256 为 3538ac42ab68079876c4fa4d99bc3046b468fbff8e8642f2c39dcb42fa239e7d。

### F35 至 F39、F41、F42、F49 从产物返回所属执行

- 对照 lime-mobile.png 中间任务详情、右侧文件预览，以及设计第 96、101 和 160 行。复用预览顶部的来源行，保留文件大小、系统返回和底部保存操作。主任务文件进入概要，节点文件进入拓扑并展开当前执行。关闭后高亮对应节点。没有对聊天附件、个人文件或团队文件猜测来源。
- 2026-12-13，本机 127.0.0.1:18080。localArtifactCatalog 只读复核 4 个主任务、24 个文件、20 个节点产物，各节点执行 ID 在所属任务快照内唯一，24 份实际下载大小和 SHA-256 全部相符。更新快照校验后复测用时 0.436 秒。对照的是现有独立任务，真实项目仍未覆盖。
- iPhone 17 Pro 26.3.1。originUX1 的 draft-pr-body.md 往返通过，53.936 秒。补触控尺寸断言后，originUX2 在节点说明上测得 22.33 pt，改为原生折叠标签最小高度 44 pt。originUX3 用 development-report.md 复测 69.348 秒通过。预览来源、节点说明、执行结果、原执行结果、执行事件和验收意见均达到 44 pt 高度。验证打开开发节点、展开并收起验收全文、展开五条旧执行事件、关闭后拓扑高亮、时间线入口与当前节点历史入口指向同一完整执行 ID。
- 在 26 KB Markdown 中先切到源码并上滑，进入节点，再从任务页侧滑两次，回到原源码位置和文档筛选。时间线链接及文件行位置偏差均在 2 pt 内。排除顶部 185 px 后前后截图 SSIM 为 0.999397 和 1.000000，前者有滚动条差异。随后 result.md 打开主任务 5/5 概要，未打开节点。原始截图在 build/current/，文件名前缀为 scope-，扩展名为 png，后缀为 catalog、fileOrigin、currentNode、fullReview、nodeHistory、focused、eventOrigin、sameAttempt、returnPreview、returnCatalog、rootOrigin、rootOverview。
- originAX1 在深色最大辅助字号实测 dev-team 的 index.html 时，来源标题被截断。改为辅助字号可见「所属节点」或「所属任务」，读屏标签保留完整名称。普通字号的主任务入口显示任务名。originAX2 在 UICTContentSizeCategoryAccessibilityXXXL 下 31.259 秒通过，来源热区至少 44 pt，辅助功能树返回节点名。切换工作台子页、文档和按名称筛选、HTML 预览、侧滑及面包屑逐层返回通过。对照 build/current/scope-dark-artifactHTML.png、scope-large-artifactHTML.png。未验证 VoiceOver 实际朗读。已还原浅色。
- 最终 originUX4 复测通过，69.618 秒。主任务标题和 8 KB 文件大小同时可见，节点预览与返回画面 SSIM 为 0.999412，目录 1.000000。截图在 build/current/，文件名前缀为 origin-final-。testArtifactExecutionOrigin 以 AT_IOS_NODE_FILE=development-report.md、AT_IOS_ATTEMPT_TASK=1854、AT_IOS_ARTIFACT_TEAM=agentteams-team、AT_IOS_ATTEMPT_COUNT=2、AT_IOS_ROOT_FILE=result.md 运行。未发消息、写入任务或保存团队文件。
- Xcode 26.3、Swift 6.2.4、Simulator SDK 26.2。scripts/check.sh 通过，210 项常规测试通过，17 项默认跳过。另执行上述本机目录检查和 UI 测试。模拟器双架构 arm64、x86_64，ZIP 解压后验签，动态库与构建目录、模拟器安装目录逐字节一致。重启恢复账号与头像，见 avatars-origin-final.png。AgentTeamsMobile-simulator.zip 的 SHA-256 为 ace227047ec6cd1ee2b0ec79022a7151af75fb97a5ea877338af261a3cbe9c60。

### F37、F49 任务内 Trace 与步骤详情

- 2026-12-13。对照 lime-mobile.png 中间的任务详情，保留概要、拓扑、事件三个页签。Trace 在事件内打开，按 Agent 切换，执行记录默认折叠。详情显示步骤、状态、时长、输入输出和原始数据。空文本、未采集、采集关闭、采集失败与仅有预览分开显示。模型用量分完整、部分和未上报，工具单独计数。时间跨度按首尾时间计算，避免重叠步骤重复累计。
- 测试先复现 Trace 的 URLRequest 超时仍为 60 秒。只将该请求显式设为 100 秒，保留 Controller 的 90 秒查询窗口。已验证请求契约，未用真实慢查询计时。详见 ProtocolChanges.md。
- 独立预览使用示例数据，不能作为真实 Trace 查询成功的证据。iPhone 17 Pro 浅色 traceExample2 用时 25.478 秒，切换两位 Agent 后分别显示 1001 和 22 Token。合计 1023，完整与部分各一次，跨度 38 秒。深色最大辅助字号第一次测试只滑动六次，未到达全文末尾。扩大滚动范围并检查末行后 traceExampleAX2 用时 48.019 秒。两次均核对工具 HTTP 503 和仅预览提示。截图在 build/current/ 的 trace-example-final- 和 trace-example-large- 系列。已卸载独立应用，临时工程移出工作区，模拟器恢复浅色。
- 正式工程连接 127.0.0.1:18080，iPhone 17 Pro 模拟器 26.3.1。traceReal2 用时 23.237 秒。#1854 首次查询与重试均收到 503，需要管理员在 Controller 配置可观测性。事件页保持 39 条记录，仍可打开节点及查看两份产物的入口。见 build/current/trace-real-final-timeline.png、trace-real-final-traceRetry.png、trace-real-final-eventNode.png。未更改部署，主任务与项目任务的真实成功查询仍待验。Xcode 报告 DTServiceHubClient 连接失败时只恢复了本次模拟器暂停的应用和测试进程。
- Xcode 26.3、Swift 6.2.4、Simulator SDK 26.2。scripts/check.sh 通过，214 项通过，17 项本机按需测试默认跳过。模拟器包包含 arm64 和 x86_64，解压验签通过，动态库与构建目录和安装目录逐字节一致，未含独立预览标识。重启恢复账号、本人和助手头像，见 build/current/avatars-trace-final.png。AgentTeamsMobile-simulator.zip 的 SHA-256 为 f4530d4bf8306e6ffc393b8373d29fd06afa5717284035a80d4109117efe7ecf。

### F16、F22–F25、F49 停止请求和恢复

- 2026-12-13。旧逻辑仅记录本机已发出的停止。先用 URLProtocol 重现同账号另一端已发停止仍可重复操作，以及拒绝后继续等待。补测了已撤回请求与执行摘要未同步的情况。现在按本人、房间、Agent、运行和原请求事件 ID 核对。拒绝后仅解除相应等待。多位 Agent 同时被提及时，仍能单独停止其他可控运行。用例核对请求发往正确的事件类型，拒绝、撤回和等待均不自动发送队列。
- AT_IOS_STOP_HISTORY 和 AT_IOS_EXECUTION_HISTORY 使用本机 127.0.0.1:18080 独立登录。首次核对一组停止请求和 8 组完成回执。助手房间在初次同步后向前读取最多三页，重新核对两组本人群聊控制停止请求和 35 组完成回执，含 11 组直接和 24 组群聊控制。运行和请求回放后保持等待，收到执行终态才标记已停止，完成回执重复消费被拦截。两个用例共 0.708 秒。未发送消息，未实际触发停止或队列投递。
- 使用本机真实历史的四条事件做独立离线 UI 回放。应用外壳、显示名、头像和手动载入按钮只用于预览。第一次截图中输入栏正等待，执行摘要仍为执行中。调整后 stopPlay4 浅色 18.991 秒，stopPlayAX3 深色最大辅助字号 11.559 秒。执行中可见补充、排队和停止，重新启动并载入包含请求的历史后这三个入口消失，摘要和输入栏均显示停止中。载入终态后原文保留。对照 lime-mobile.png 的输入区与 streaming-reply.png，辅助字号下将操作移至执行对象下方。见 build/current/stop-replay-final- 和 stop-replay-ax-final- 系列。已卸载回放应用、清理其工程和临时事件文件，恢复浅色。没有使用真实在线执行验证跨设备并发。
- 正式工程 testStoppedReplyHistory 在 iPhone 17 Pro 模拟器 26.3.1 使用 AT_IOS_LIVE_UI=1、AT_IOS_SEARCH_ROOM=dev-team助手、AT_IOS_STOP_REPLY=60。搜索匹配包含「秒」的回复，绑定结果事件 ID 检查原气泡已停止、无旧停止按钮、回到最新。stopRecall1 用时 18.359 秒，最终 stopRecall2 用时 19.017 秒。见 build/current/stop-real-final-stopSearch.png、stop-real-final-stopReceipt.png、stop-real-final-stopLatest.png。Xcode 报告 DTServiceHubClient 连接失败时只恢复本次模拟器被暂停的测试和应用进程。
- Xcode 26.3、Swift 6.2.4、Simulator SDK 26.2。scripts/check.sh 通过，218 项常规测试通过，17 项按条件跳过。上述两项本机协议测试与界面测试另行执行。模拟器 ZIP 解压验签通过，arm64、x86_64 双架构，已核对安装、解压与原始构建动态库一致。不含独立回放入口。重新启动后恢复头像，见 build/current/avatars-stop-final.png。AgentTeamsMobile-simulator.zip 的 SHA-256 为 b2547f2636fbf0f991b24e418fd81f2790900e3b1ac57d8278230ea5340b1841。

### F11、F23、F49、F50 补充结果和已读状态

- 2026-12-13。本人补充仍在原气泡右侧，单目标区分已补充、待确认和被拒绝。多个目标显示已接受数量及拒绝数。长按打开阅读状态，每个目标显示头像、名称、完整 Matrix ID、补充结果与已有的阅读证据。无接受回执时不据一般已读、普通回复或运行结束推断接受。回执晚到不重发内容，不覆盖后续草稿。
- 新增检查先复现空白正文、重复目标仍会被算作已读的问题。按 Dashboard 和 Harness 的请求条件校验后通过。覆盖回执先到、重复、撤回、错误房间、同名不同域、错误运行、版本、一般阅读事件和非群控消息。既有停止回执和重试用例共同回归。
- 本机 127.0.0.1:18080，AT_IOS_SUPPLEMENT_HISTORY=1 在团队群聊与助手单聊读取初始同步和至多六页历史。localSupplementReceipts 独立比对原始回执，4 条本人请求均为单目标接受。AT_IOS_STEER_FILE=android-check.txt 和 AT_IOS_TEAM=dev-team 单独登录，翻 4 页找到 15 字节原附件，确认接受回执 ID 与文件回复发送者一致。两项共 0.399 秒。build/current/steer-cross-final.txt 与此前三端比对的 cross-ios-final.txt 逐字节一致。没有向任何会话发送指令。
- 对照 lime-mobile.png、streaming-reply.png 的头像方向、消息时间和紧凑操作。旧界面 steerBefore 只有已读，无法找到已接受补充。改后 steerAckUX1 浅色 26.466 秒通过。深色最大辅助字号 steerAckLarge1 找到回执后未滚动到配文下方的附件。测试补充等待面板消失和滚动动作，steerAckLarge2 耗时 33.042 秒，已打开原件，截图见 build/current/steer-dark-final-readers.png、steer-dark-final-fileRow.png、steer-dark-final-attachment.png。
- 独立应用 steerMix2 的三目标示例预览用时 15.692 秒，两个同名不同域的 review 分别接受和拒绝，tester 无回执。已检查摘要 1/3、各账号和本轮已结束原因。见 build/current/steer-example-final-summary.png、steer-example-final-detail.png。已卸载临时应用并清理工程，恢复浅色。多目标与拒绝尚无真实样本。
- iPhone 17 Pro 模拟器 26.3.1 上正式工程最终复测 steerAckUX2 浅色 27.444 秒。搜索、定位、长按、展示头像与完整账号、补充和已读依据、返回、预览复测通过。见 build/current/steer-real-final-history.png、steer-real-final-located.png、steer-real-final-readers.png、steer-real-final-attachment.png。DTServiceHubClient 连接异常时只恢复本次模拟器暂停的测试与应用进程。
- Xcode 26.3、Swift 6.2.4、Simulator SDK 26.2。scripts/check.sh 通过，221 项常规测试通过，18 项按条件跳过。两项本机历史协议测试和上述模拟器 UI 测试另行执行。ZIP 解压验签通过，arm64 和 x86_64 双架构，动态库与原始构建和安装目录逐字节相同，未含独立预览标识。重启后恢复账号与头像，见 build/current/avatars-steer-final.png。AgentTeamsMobile-simulator.zip 的 SHA-256 为 0b46854f26163de482b63c72834dd3918c7160436a4067cf12e6b0a2f440bbcf。

### F40–F42、F49 文件搜索与文档预览

- 复核 Dashboard 89eda67 的 document-preview.tsx、powerpoint-slides.tsx 及 Controller 74de68f38 的 human_files_handler.go。复用 F40–F45 三页验收文档，LibreOffice 将 PPTX 导出为 PowerPoint 97，确认文件头为 d0 cf 11 e0 a1 b1 1a e1。仅通过本机 127.0.0.1:18080 本人个人目录 ios-preview-40381c8c9f8c 上传带 ccce9cac 后缀的 PPT、PPTX 和中文 PDF。三件原件的体积分别为 513536、32104、85890 字节，上传后回读摘要一致。ATCore 和共享协议未改动。
- iPhone 17 Pro，iOS 26.3.1。最大辅助字号和软键盘下，原先长目录把首个文件推到了可见区外。结果改为文件在前、路径紧随其后，点击文件时解除搜索焦点，侧滑返回后保留搜索词及原行，键盘保持收起。预览长路径可横向滚动。按设计第 102、147、163 行检查，画布随主题切换，文档保留原色。内容隔离与只允许本地文件的策略不变。
- 跑 testWorkspaceDocumentPages 需设 AT_IOS_LIVE_UI=1、AT_IOS_DOC_NAME 为个人目录中唯一的三页文档名，最大辅助字号另设 AT_IOS_AX_SIZE=UICTContentSizeCategoryAccessibilityXXXL。验证五个按钮均在屏内且至少 44 × 44 pt、首尾禁用、1→2→3→2、放大、适配、下载入口及返回原搜索结果，另逐张核对显示内容。legacyDoc5 深色最大字号旧版 PPT 22.056 秒。docSmall2 用临时入口把同一模拟器内容区限制在左侧 320 pt，Sources 逐文件相同，深色最大字号 PDF 21.451 秒，页码与缩放分两行，右侧黑色是模拟器剩余区域。slidesLight1 常规工程浅色默认字号 PPTX 21.172 秒。截图在 build/current/ 下，前缀为 legacy-dark-、pdf-narrow- 和 slides-light-。
- docSave3 浅色 PDF 30.821 秒。临时 XCTest 在系统分享面板点“保存到文件”，确认“我的 iPhone 为空”再保存，随后继续翻页并退出预览。保存的 Pagesccce9cac.pdf 在模拟器 File Provider Storage，原始 PDF 与该副本逐字节相同，SHA-256 为 97d102bd02790d5a0cd4b5700c560528087270112561b28ec0a89e9f8be384ac。保留这份模拟器本地文件供复核。没有选择云盘或外部接收方。见 pdf-save-docMenu.png、pdf-save-docPicker.png、pdf-save-docSaved.png。常规测试不操作系统保存，不写个人目录。
- 个人目录的下载契约补测含空格和中文的多级路径。与团队、任务和 Matrix 同名文件并行持有时，各自使用独立目录，释放后全部清理。补齐 PDF、PPT、PPTX 大小写及 50 MiB 上限两侧用例。
- 验收后逐个确认本人账号、固定路径和内容摘要，再将本轮三件原件移至个人回收站。三次均收到 trashId，原路径均返回 404。未清空回收站，未写团队目录。临时上传、回收与系统保存代码均已移除。仍待真机和其他系统版本、不同权限账号、更多复杂版式验收。
- Xcode 26.3、Swift 6.2.4、iOS Simulator SDK 26.2。scripts/check.sh 完成，221 项常规测试通过，18 项按需跳过。模拟器诊断连接异常后恢复了暂停的测试进程，以上各轮以 XCTest 结果与截图为据。常规工程的 arm64 和 x86_64 模拟器包已经解压验签，安装后动态库比对一致，浅色启动恢复个人及三个助手头像，见 avatars-document-final.png。build/current/AgentTeamsMobile-simulator.zip 的 SHA-256 为 52e2ce712033960e920808523a400ab47347efcaa400cec807030cc29d3aa51c。

### F30、F41、F49 在发送前查看附件

- 对照 Dashboard 89eda67 的 draft-attachment.tsx、手机输入器与原型的单附件草稿。原有图片缩略图、文件名、格式和大小保留。增加 PDF 和演示文稿首页缩略图、文本片段和点按全屏预览。临时文件与下载原件使用同一套清理逻辑。正文、HTML 隔离、PDF 和幻灯片沿用文件预览组件。文档超过 50 MiB 或其他文件超过 5 MiB 时显示上限并保留草稿。
- testDocumentDraft 使用 AT_IOS_LIVE_UI=1 和 AT_IOS_LOCAL_PDF=Pagesccce9cac，从“我的 iPhone”选择上轮保存的三页中文 PDF。原“移除”文字仅 24 pt 宽可点击，改为标签内部至少 44 × 44 pt。浅色 draftProof1 用时 26.269 秒，核对系统文件选择器、首页缩略图、输入配文、第二页、侧滑返回、点击按钮左边缘移除、配文保留。见 build/current/unsent-draftFiles.png、unsent-draftCaption.png、unsent-draftPage.png、unsent-draftBack.png。
- testPhotoDraft 使用 AT_IOS_PHOTO_DRAFT=1。首次仅等到标题时截图为空，改为等待系统图片且验证宽高。浅色 draftProof1 用时 45.549 秒，2.8 MB HEIC 花朵原图显示，回到输入器再选图取消，退出会话重新进入，草稿不丢，移除后文字仍在。见 unsent-photoCaption.png、unsent-photoPreview.png、unsent-photoRestored.png。两项仅使用本机服务已登录的助手会话，不点击发送。
- 深色、最大辅助字号 draftDark2，testDocumentDraft 24.936 秒。输入器上方保留缩略图、文件名、类型、大小及移除入口，长文件名在中间省略。预览期间直接比较模拟器应用临时文件与原件，逐字节一致，SHA-256 为 97d102bd02790d5a0cd4b5700c560528087270112561b28ec0a89e9f8be384ac，返回后临时副本消失。“我的 iPhone”内主动保存的原件仍在。testArtifactHierarchy 31.592 秒，dev-team 的 index.html 18 KB 正常渲染，所属节点、筛选、排序与原列表返回通过。见 unsent-dark-draftCaption.png、unsent-dark-draftPage.png、unsent-dark-draftBack.png、unsent-dark-artifactHTML.png、unsent-dark-artifactBack.png。
- 本轮未发送消息。PPT 和 PPTX 的翻页仅在个人文件入口走查，发送前的首屏缩略图待验。文本摘要的 UTF-8 边界、二进制排除、同名文件隔离、非法路径拒绝及释放清理通过测试。跨 App 拖入、粘贴和真实弱网暂未实测。
- Xcode 26.3、Swift 6.2.4、iOS Simulator SDK 26.2，iPhone 17 Pro iOS 26.3.1。scripts/check.sh 通过，223 项常规测试成功，18 项按需跳过。模拟器诊断连接异常后恢复了暂停的测试进程并核对最终 XCTest 及截图。已解压、验签、安装、比对动态库，arm64 和 x86_64 双架构模拟器包 SHA-256 为 c37e2d646da833c28becb99c794b417d7c9e14389aa0070c7110bd582e8d2da3。浅色启动后个人和三位助手头像均可见，见 build/current/avatars-draft-final.png。

### F24、F48、F49 完成回执与消息排队

- 对照 Dashboard 89eda67 的 docs/chat-message-queue.md、src/lib/chat-message-queue.ts、QueuedMessagesRunner.tsx 和 MessageQueuePanel.tsx，及 AgentTeams 74de68f38 的 shared/lib/group_matrix.py。继续以核实的 completed 回执为准，一轮最多放行一条。HTTP 成功、停止、失败、重复回执均不会释放下一条。未修改 ATCore、请求格式或共享协议。
- 先通过 URLProtocol 测出七个断言失败。发送占用房间时恰逢下一轮结束，原实现跳过检查，只能等待下次同步。现在按房间记下重查需求，返回后重新核对会话、队首、最新执行及可用回执。移除失败队首后也会重新检查。消息发送前复核房间发言权限。失败消息继续阻塞自动发送，不跨目标重发。普通发送并发、排队发送并发、503 后移除、权限变化四个新用例通过，团队引用失权及运行目标变化也已验证错误归属。
- 本机 127.0.0.1:18080，只读 localAssistantExecutionHistory 用时 0.332 秒。助手机器人双人房共 36 对开始与完成事件，含 11 对直接控制、25 对群组控制。按房间和执行核对释放、重复回执拒绝及终态。没有在线发送、补充、停止或新建任务。
- 隔离应用取其中一组真实开始和完成回执，替换房间标识，三条队列文案、手动载入按钮和 503 响应用于离线预览，全部请求由本地 URLProtocol 拦截。和原型的排队区、手机浅色和深色稿对照，常规字号在输入区上方原位展开，辅助字号单独打开可滚动列表。确认顺序、点按全文、失败计数和原因、重试时不再显示旧失败、发送过程中操作禁用、逐条移除后收起。首行重试及移除热区至少 44 × 44 pt，操作读屏标签包含序号。queueUX3 浅色 16.270 秒，queueAX3 深色最大辅助字号 20.206 秒。截图见 build/current/queue-light- 和 queue-large- 前缀的 running、order、collapsed、failed、pending、removed。隔离应用和测试运行器已卸载。真实 iOS 主动发送、自动出队及弱网仍待验。
- Xcode 26.3、Swift 6.2.4、iOS Simulator SDK 26.2、iPhone 17 Pro iOS 26.3.1。恢复模拟器诊断连接异常时暂停的测试进程后，检查 XCTest 与截图。scripts/check.sh 通过，227 项常规测试通过，18 项按需跳过。常规工程双架构模拟器包已解压验签、安装、比对动态库，SHA-256 为 6a8b66d29d35175a0191ced5102b14892c613cd8d30d25da92846d24fe16faeb。浅色启动恢复本人及助手头像，见 build/current/avatars-queue-final.png。

### F03、F08–F09、F12、F22–F28、F30、F49 会话写入权限

- 先复现问题。模拟传输层在默认门槛提高后仍收到 5 次请求，覆盖普通消息、编辑、补充、停止和上传。另有审批及提问仍可操作、旧 /state 覆盖实时权限的问题。修复后上述 5 次请求均被拦截，提问和审批保留原卡状态，权限恢复后重新展示待办。上传开始后离开房间的测试只观察到上传，没有发出消息。补充受限时不会改发普通消息。权限变化时重新读取一次房间状态，避免过期响应冲掉 /sync 更新。
- 本机 127.0.0.1:18080 只读检查 localRoomPowerLevels，登录独立会话且结束后退出。19 个加入房间均有本人成员状态，消息、群控和本人撤回共 57 项本地判定与服务端返回的原始权限字段计算结果相符。当前账号在这些房间都有发言权限，未改任何房间的权限，未发消息、执行控制或审批。真实失权与另一角色仍待验。
- 独立离线预览使用不同应用标识、合成执行事件和权限变化。iPhone 17 Pro 浅色和深色最大辅助字号分别运行 powerUX3、powerUX4。检查正常、禁止全部写入、仅禁群控、恢复四种状态，草稿保持，权限恢复后补充和停止可用。对照 lime-mobile.png 左侧会话，停止改用红色方框和文字，排队仍为描边按钮，触控高度至少 44pt。深色大字号下锁定提示换行，未覆盖输入。截图在 ios/build/current/power-light-* 和 power-ax-*。预览应用已卸载，不作为真实权限切换验收。
- Xcode 26.3、Swift 6.2.4、模拟器 SDK 26.2、iOS 26.3.1。scripts/check.sh 完成 plist 检查及通用模拟器构建。27 个套件，231 项通过，19 项按需测试默认跳过，另行启用上述本机测试通过。
- 正式客户端连接同一服务，powerRealUX1.xcresult 三项 UI 测试通过。testCancelEditPreservesDraft 24.818 秒，编辑本人历史消息并取消后原草稿恢复。testDocumentDraft 26.797 秒，选择本机三页 PDF，查看第二页并边缘返回，移除文件后保留配文。testResolvedCodexApproval 19.647 秒，定位真实已批准请求，展开工具参数，未出现再次提交按钮。测试结束后 Xcode 自动收集诊断日志时未找到 simctl，三项断言与截图导出均已成功，指定完整 Xcode 路径可直接调用 simctl。
- 实际截图在 ios/build/current/power-real-*。对照手机稿，编辑与附件仍在键盘上方，工具参数默认折叠，历史审批隐藏决策按钮。定位时增加绿色轮廓以标出命中消息。附件草稿通过全屏预览翻页，底栏提供上一页和下一页，未发送前不展示保存操作。真实待审批、Ask User 提交及多端同时作答仍需联测。
- 本轮生成 ios/build/current/AgentTeamsMobile-simulator.zip，arm64 和 x86_64，解压后验签并比对构建产物及模拟器已安装的动态库一致。恢复浅色后启动，头像见 avatars-permission-final.png。SHA-256 为 17830444795b94f3724ef42897d8ed0c88accae1e7b16cc7f11ae84a5c3a4fd0。

### F36、F38、F39、F49 子任务概要与节点产物

- 对照产品范围第 45 行、交互原型拓扑选中节点及 lime-mobile.png 的任务详情与文件预览。节点详情默认显示子任务概要，保留 Worker、执行 ID、说明、结果、历史执行及上下游。节点产物页初始限定当前执行，可点“查看全部”或在菜单选定某个执行。全部按任务和计划顺序分组，文件名、格式和大小沿用文件预览入口。分组标题不在每个文件行重复。点文件仍可查看所属执行，侧滑返回保留范围与滚动位置。
- 同一节点详情内缓存成功目录，按执行 ID、状态和标题区分，状态变化会重新读取。切换到全部时并发最多 4 个，失败节点独立提示，重试保留成功目录。已测同名不同版本、跨执行错配、旧响应省略 ID、未开始的 404、拒绝读取、只重试未成功范围、过滤 input。真实部署本轮没有输入文件或目录拒绝的样本。
- 本机只读 localNodeOutputScopes 两次检查。以独立请求的原始 taskId、files 逐个核对客户端按团队和执行 ID 展示的文件名、产物 ID 和版本。24 个目录、108 个文件，8 个目录有多个文件。#1854 当前任务与五个执行各 1、1、4、2、1、1 个文件。文件总数按所属执行计算。没有触发 Agent 或修改任何任务与文件。
- nodeUX1 从 Markdown 预览返回后，测试工具误选了菜单背后的同名拓扑按钮。菜单项改用执行 ID 标识。nodeUX2、nodeUX3 分别用浅色和最大辅助字号走通。随后固定选择栏标题限制两行，全名保留在菜单与概要中。nodeUX4 在同一真实部署复测，testNodeOutputScopes 36.282 秒，testArtifactExecutionOrigin 65.711 秒。通过侧滑恢复全部范围与文件行位置，误差不超过 2pt。从全局产物进入开发节点，再由历史执行定位相同的事件，返回时源码页与文档筛选保持。截图见 ios/build/current/node-scope-{summary,single,all,preview,back,returnGraph,currentNode,focused,returnPreview,returnCatalog}.png。
- Xcode 26.3、Swift 6.2.4、iOS Simulator SDK 26.2，iPhone 17 Pro iOS 26.3.1。首次完整检查中，新增输入样本令旧测试按位置读取了错误的文件。按执行 ID 选定样本后，scripts/check.sh 通过，233 项通过，20 项按需测试默认跳过，另行启用上述本机只读测试通过。真实宽拓扑、跨账号拒绝和 VoiceOver 仍待验证。
- nodeUX5 深色 UICTContentSizeCategoryAccessibilityXXXL，testNodeOutputScopes 35.392 秒通过。任务概要堆叠负责人，范围栏标题两行，全部节点列表可以纵向滚动。返回保持原文件行位置，图中仍有选中描边。对应截图为 ios/build/current/node-ax-*。两次 UI 测试结束后 Xcode 自动附加诊断日志时找不到 simctl，XCTest 断言、结果包和实际截图均已核对。直接调用完整 Xcode 下的 simctl 可用。
- 已验证 arm64 与 x86_64 模拟器包，解压验签、安装与动态库比对通过，恢复浅色。ios/build/current/AgentTeamsMobile-simulator.zip 的 SHA-256 为 ce3dff7951b8ceab2ded3510c1925c27c4c0e0682304128cb1a886a6582aac24。

### F09、F11、F32、F48 · 引用主动提醒与已读重试

- 在本机 127.0.0.1:18080 启用 AT_IOS_VERIFY_DIGEST，localReminderReplyContext 单独登录和退出，两次从初始同步读取 7 条带标记提醒，使用 Matrix 单事件接口核对原文，命中 2 条未读。历史没有可对照的带纯文本引用回复。只读测试没有发消息，也没有制造新的任务或审批。
- 协议契约覆盖普通消息、补充、不同收件人、撤回、错房间、404、请求期间失权、普通引用和附件不查提醒。已读写入失败保持原提醒，重试期间到达的新提醒不会被旧回执清除。具体字段见 ProtocolChanges.md。没有对真实运行时进行提醒回复实发验证。
- readFailUX1、readFailUX2 为隔离预览。模拟读标记首次 503，点击重试后 200，重试按钮高度不小于 44 pt，草稿保持不变，引用与正文分别显示。浅色默认字号与深色最大辅助字号分别用时 7.560、7.327 秒。使用独立应用标识，已卸载。模拟结果只作为失败恢复证据。
- testUnreadReminderDraft 进入提醒、定位原文、引用、输入、取消、侧滑返回，全程保留两条未读。reminderDraft2 的可见性断言复现键盘遮挡原文，修复后 reminderDraft3 通过。最大字号下，长消息的懒加载高度估算把目标标题放在可视区域下方，reminderDraft4 和 5 复现。复用历史定位的实测偏移修正，reminderDraft6 最大辅助字号通过。键盘显示时只定位此前可见的引用。最大字号下可见作者和原文开头，完整消息仍需滚动。

### F16–F18、F49 · iOS 视觉与交互复核

以 docs/previews/lime-mobile.png、lime-dark.png 和 app-client-design.md 为基准。参考 [Apple 的可访问性建议](https://developer.apple.com/design/human-interface-guidelines/accessibility)、[GitHub Primer 语义配色](https://primer.style/product/getting-started/foundations/color-usage/)、[VS Code Chat 紧凑工具组](https://code.visualstudio.com/docs/chat/chat-overview)及 [Slack 对消息密度和头像的取舍](https://slack.com/help/articles/213893898-Change-how-messages-are-displayed)。第三方资料来自公开说明。Slack 的紧凑选项适用于桌面端，iOS 保留当前头像与系统字号。

1. 助手、团队、成员。当前账号有三个助手和两个团队。保留 28 pt 会话头像和消息左右对齐。列表下方留白主要来自内容量。大字号长名称仍会截断，聊天顶栏保留完整的辅助功能名称。
2. 工作台。任务看板首屏展示四条已完成主任务。任务行状态点、工具步骤与 Trace 统一使用对应语义色。产物和文件保留紧凑筛选栏，验证了搜索框下沿点按、软键盘收起与文件范围切换。
3. 工具执行。通过未读提醒进入团队助手并检索历史已批准记录，未重新提交。改前 auditToolLight1 和 auditToolDark1 的同一条 GitHub 调用宽 334 pt，高 57.67 pt。改后动作名单独一行，调用数与来源次行，成功有勾，失败红色，等待琥珀色。折叠高 46 pt，减少约 20%。展开后单步骤从 54.67 降为 52 pt。该样本相距 27.33 pt 的两行之间实际有一条思考摘要。步骤间距保留 3 pt，参数与结果内部间距从 6 调整为 3 pt，完整工具名仍可展开查看，辅助功能保留原名。
4. 输入和按钮。正文与辅助字仍为系统默认 12、11 pt，按钮外观默认高 28 pt，主要操作点击区域至少 44 × 44 pt。输入框和会话搜索提示使用 muted。主按钮文字与底色计算为 12.08∶1。StyleTests 校验浅深两种主题在主背景、气泡底和选中底的正文、辅助、运行、等待、成功、失败色对比度至少 4.5∶1。默认按钮、描边和图片未全部纳入此项文字测试。
5. 顺滑度仍待验证。模拟器的 Instruments Animation Hitches 返回 Hitches is not supported on this platform。临时使用 CADisplayLink 在调试构建记录主线程回调间隔，正式交付已移除采集代码。相同的提醒、搜索、历史审批与工具展开流程，auditTiming1 在 30.34 秒内记录 1573 个间隔，最长 399.2 ms。auditTiming3 在 28.32 秒内记录 1500 个间隔，最长 366 ms。长间隔主要出现在进入会话和键盘出现附近。另一次带主线程采样的 auditTiming2 可观察到 SwiftUI 布局测量和文本排版，采样开销明显，未用于速度比较。auditTiming4 尝试初始直接定位到底部，最长 682.5 ms，无稳定收益，已撤回。当前测量受模拟器、自动化、首次加载和调试构建影响，不能推断真机帧率或提速。待真机使用 Release 测冷启动、热启动、连续滚动及输入。

本轮最终回归使用 Xcode 26.3、Swift 6.2.4、iOS Simulator SDK 26.2 和 iPhone 17 Pro iOS 26.3.1，远端 main 仍为 01d3ab8。scripts/check.sh 通过，238 项通过，21 项按需跳过，另行启用上述本机提醒契约通过。

| UI 测试 | visualFinalLight | visualFinalDark |
| --- | --- | --- |
| testNavigationAccessibility | 29.212 秒通过 | 29.448 秒通过 |
| testResolvedCodexApproval | 31.632 秒通过 | 32.771 秒通过 |
| testUnreadReminderDraft | 22.440 秒通过 | 23.563 秒通过 |

- 以上三项使用 AT_IOS_LIVE_UI=1、AT_IOS_TEAM=dev-team、AT_IOS_APPROVAL_ROOM=agentteams-team助手、AT_IOS_HISTORY_TOOL=add_issue_comment、AT_IOS_REMINDER_DRAFT=1。两种主题的六页导航都检查 hitRegion、sufficientElementDescription 和 trait。工具按钮、复制按钮和发送热区有额外尺寸断言。默认字号下复测工具行高一致。工作台浅色选中下划线对比偏弱，保留设计稿色值，配合字重、文字颜色和选中语义。
- Xcode 在两组测试结束时自动收集诊断的子进程未找到 simctl。XCTest 断言与结果包成功，直接使用完整 Xcode 下的 simctl 可用。共导出两组各 17 张真实截图，核对审批、工具、键盘和未读数。ios/build/current/iOS-visual-review.html 收录 26 张截图用于逐页对照，不提交会话截图。已恢复浅色。
- ios/build/current/AgentTeamsMobile-simulator.zip 包含 arm64 和 x86_64，SHA-256 为 d1fbf5af817202e384a00a7db24bc1e73a8a3981e08004d0f855fa30628b9b6b。解压验签、安装启动与动态库比对通过，未包含临时性能测量代码。仍需真机性能、读屏、跨角色与实时执行等验收。

### F07、F10、F19、F49 · 搜索结果与历史定位

- 搜索框仍在会话顶栏下。输入后，结果列表按键盘上方的可见高度布局，保留关闭搜索前的会话。键盘收起后列表随之增高。使用搜索结果时隐藏底层消息的触控和读屏焦点，避免误点回到最新。命中已显示给用户的思考摘要时展开所属执行过程，工具参数和结果依旧按需展开。
- 启用 AT_IOS_ROOM_SEARCH=1 在本机单独登录和退出。搜索 1853，初始命中 5 条，服务端第一页合并到 21 条，翻页与群聊补充合并到 41 条。独立读取 8 页历史，对照 50 条原始索引命中、19 条编辑，核验展示的 41 条消息与历史正文和发送者全部一致。对最早的外部命中重新定位，补入 170 个事件，已读标记和未读计数不变。
- 离线测试覆盖多页与单页合并结果相同、编辑和撤回、忽略历史成员变更、只在定位结束时发布、保留途中同步的新事件、请求失败从进度恢复、重复游标终止、同步重置游标时丢弃在途页。匹配摘要时只展开实际命中的 thinking 块。普通会话和普通文本搜索仍默认折叠。
- 临时调试构建从同一条未读提醒进入搜索。searchMeterBefore 对照 searchMeterExact，点相同远端事件，初始 15 行。改前先显示 29 行，再到 44 行，改后一次到 44 行。定位过程中 CADisplayLink 主线程最长回调间隔在两次采样分别为 230.0 和 179.7 ms。两次单次样本不证明稳定提速。原结果区固定 165 pt，现默认字号在 iPhone 17 Pro 软键盘弹出时实测 323 pt，可见约 6 条，软键盘收起后可见约 13 条。
- 首轮进入提醒后，房间状态请求约 19 ms，整理 15 行约 0.17–1.71 ms，匹配 41 条约 1.0–1.3 ms。另用 searchWarm1 连续打开两次搜索，点击到收到键盘即将显示的通知分别为 234 和 71 ms，期间最长主线程回调间隔 235.3 和 82.5 ms。该轮后续自动滑动越过目标，未作为完整 UI 验收。改用拖动半屏后停住的方式定位。已移除临时测量代码。真机首次键盘延迟与连贯滚动待测。
- iPhone 17 Pro iOS 26.3.1，127.0.0.1:18080。searchReveal1 确认归属 4 次工具调用的思考摘要命中。移除计时后，searchRevealAX 深色最大辅助字号 testRoomSearchAcrossPages 38.368 秒通过，键盘上方结果区 290 pt，命中摘要可见。searchFinalLight 默认字号同一测试 36.504 秒通过，验证关闭再打开、滚动、原事件时间戳可点击、侧滑返回。testResolvedCodexApproval 32.329 秒通过，正常历史工具保持折叠，展开、查看参数和结果、展开全文仍可用。通过 AT_IOS_REMINDER_DRAFT=1 从提醒进入，AT_IOS_SEARCH_EVENT 或 AT_IOS_SEARCH_SUMMARY 可指定被验证的远端事件 ID。两条提醒未读保留，全程未发送消息。
- Xcode 26.3、Swift 6.2.4、iOS Simulator SDK 26.2。scripts/check.sh 通过，243 项通过、21 项按需跳过，另行启用本机 AT_IOS_ROOM_SEARCH=1 通过。独立分支仅修改 ios/。本地 build/current/iOS-visual-review.html 已增加搜索前后对照，合计 34 张截图。build/current/AgentTeamsMobile-simulator.zip 的 SHA-256 为 225cf965fc092b4fa6f4bf333450dbbd651dced74e0042200e01c82510251ca2。arm64 和 x86_64 模拟器包解压、验签、与构建及已安装动态库逐字节比对成功，恢复浅色。

### F16、F17、F49 · 多次调用中的单步失败

- 本机服务已有一组 4 次调用的历史记录。通过单独登录只读核对 Matrix 搜索与历史分页，核对后退出。list_pull_requests 在 result.content 的 text 返回空数组。两次 teamharness.task 的 result 为 preview 和 truncated，arguments 提供 taskId。get_commit 的 status 为 failed，原因在 content 的 text 中，未单独提供 error。整轮状态保持完成，单步失败单独计数。
- 核对 Dashboard 89eda67 的 views/toolcalls/task-tool.ts、tool-call-card.tsx 和 AgentTeams e5b4cc001 的 plugins/teamharness/mcp/server.py。只改 ATUI 展示，不改变 ATCore、共享模型、请求和状态判定。截断的结构化任务预览显示目标，详情保留服务端预览标识和复制入口。没有解读截断数据中的内部字段。失败摘要保留首行，允许换行显示到两行，详情优先显示原因，原始参数和结果可分别复制。
- 单元测试覆盖 taskId 与 task_id、空数组、长错误、明确错误优先、服务端预览、以方括号开头的日志与非空长输出。曾将前 512 个字符裁切后恰好为 [] 的输出误判为空，且误隐藏了 [INFO] 日志，两个回归测试先失败，修复后通过。
- 本机 AT_IOS_ROOM_SEARCH=1 再次通过。8 页历史，41 条展示消息与原文和发送者一致，向前定位增加 170 个事件且保留已读标记。UI 使用 AT_IOS_LIVE_UI=1、AT_IOS_REMINDER_DRAFT=1、AT_IOS_SEARCH_ROOM 指定助手、AT_IOS_SEARCH_SUMMARY 指定含思考摘要和 4 次调用的历史事件、AT_IOS_FAILED_TOOL=get_commit。只通过提醒查看历史、滚动与侧滑返回，未提交消息、复制会话内容或重新执行。
- iPhone 17 Pro iOS 26.3.1，testRoomSearchAcrossPages 在 failureLight3 浅色 45.856 秒、failureDark3 深色 45.682 秒通过。两种模式默认字号下，相邻成功行和失败行均为 52 pt，间距 3 pt。第二行可见 No commit found，文字左对齐。展开后下滑查看参数和结果，复制结果区域至少 44 pt 高且与回到最新不相交，收起前后失败行顶部均在 258 pt。以上为指定样本的位置和 UI 测试总耗时，未测真机帧率。返回后两条提醒仍在，已切回浅色。
- Xcode 26.3、Swift 6.2.4、iOS Simulator SDK 26.2。scripts/check.sh 构建通过，245 项通过，21 项按条件跳过。另行启用本机搜索契约通过。build/current/iOS-visual-review.html 现有 40 张本地真实截图。build/current/AgentTeamsMobile-simulator.zip 的 SHA-256 为 e83a42093119dee4ef7a781eb87ba422bc9aa9b95b7652405402bebe6d40eeb6。已解压验签、安装启动并比对构建、解压和安装的动态库，包含 arm64 和 x86_64。

### F10、F17、F18、F49 · 从工具名定位到指定命令

- Dashboard 89eda67 的 views/toolcalls/index.tsx 及 tool-call-card.tsx 对终端使用 command 或 value。Codex Harness d8e658f 的 src/agentteams_codex/tool_progress.py 将 commandExecution 转为 execute_command，参数为 command、cwd，结果可含 output、exit_code 和 processId。参数及结果可能分别截断。状态取工具自身的 status 和既有失败判定，退出码独立显示，仅接受明确的整数。未修改 ATCore、消息协议或服务。
- 通过本机 Matrix 只读检查，首轮有一条失败命令的输出首行只有一个点，另有一条成功调用只有参数预览。现在优先显示明确错误，带退出码的命令给出目标首行，长命令在中间省略。原始参数、结果、错误及预览标记留在详情。单测覆盖失败备注和截断错误、输出不能代替命令、未知外部工具、非整数退出码和不从截断预览推断结果。
- 搜索保持原文匹配范围，不将工具参数或输出加入索引。选取工具名时按事件与步骤共同定位，避免不同轮次相同调用编号同时展开。只展开所属执行过程，给目标步骤加描边，布局后定位一次。工具的详细参数和输出仍由用户点开。重复显示的命令结果在搜索列表附退出码与命令首行，仅有参数预览时明确标注。
- 本机 AT_IOS_ROOM_SEARCH=1，cmdHistoryVerified 对比搜索返回与按时间读取的历史，execute_command 共 38 个原始及编辑事件。去重后的 19 个结果逐条对应到原调用编号、所归属的执行过程、退出码和状态，含 3 次失败。原有 1853 搜索 41/41 匹配，定位 170 个事件后原有阅读标记保持不变。
- 首次 UI 检查 cmdFail1 中，把自动化标识放在整个折叠控件上导致展开后的按钮边界变成 401 pt。改为只标识标题行，cmdTall2 中系统把多个标题子元素的标识组合到了一起，按标识前缀和操作名称重新定位，并断言展开前后热区高度一致。上述两次失败后的自动诊断子进程另报找不到 simctl。直接用完整 Xcode 的 simctl 可用。
- 在 iPhone 17 Pro iOS 26.3.1 通过提醒进入本机团队助手，用 AT_IOS_LIVE_UI=1、AT_IOS_SEARCH_ROOM、AT_IOS_COMMAND_EVENT 与 AT_IOS_COMMAND_EXIT 指定真实历史样本。cmdFinalDark 在十次调用中定位最后一次，退出码 0，testCommandSearchRevealsExactStep 25.583 秒通过。cmdVerifiedLight 同一测试定位退出码 2 的失败命令，24.183 秒通过。两种主题的命中行均宽 316 pt、高 52 pt，展开与收起热区高度相同。检查参数与结果复制入口，未读取剪贴板或重新执行。浅色 testRoomSearchAcrossPages 46.482 秒通过，复测思考摘要与 get_commit 失败详情，仍为 3 pt 间距，收起前后位置均为 258 pt。返回首页仍有两条提醒。测试时长包含启动、键盘、查找和返回，不代表响应延迟。
- Xcode 26.3、Swift 6.2.4、iOS Simulator SDK 26.2，scripts/check.sh 构建通过，247 项测试通过、21 项按条件跳过，另行启用本机搜索契约通过。模拟器包 build/current/AgentTeamsMobile-simulator.zip 含 arm64 与 x86_64，SHA-256 为 02819a37c57dc92e846cc754ea5bce65b25456f51b61668b7d000aa29b1fc4f2。解压验签和构建、安装、解压动态库比对通过，已恢复浅色。build/current/iOS-visual-review.html 已加入命令搜索和定位前后对照，共 46 张本机截图，不提交会话内容。

### F10、F17、F49 · 最大辅助字号下的工具搜索与折叠

- iPhone 17 Pro iOS 26.3.1，团队助手历史的 execute_command，使用 AT_IOS_LIVE_UI=1、AT_IOS_SEARCH_ROOM、AT_IOS_COMMAND_EVENT、AT_IOS_COMMAND_EXIT=0、AT_IOS_AX_SIZE=UICTContentSizeCategoryAccessibilityXXXL。工具名和命令原来并排显示，最大字号时几乎看不到命令。toolAXProbe1 展开后，系统折叠标题高度从 266.67 缩至 52.67 pt，状态、工具名与参数文字相互覆盖。toolAXProbe2 的垂直固定尺寸试验未能解决。保留录屏帧 build/current/before-cmd-ax-overlap.png。
- 现在大字号下让命令和退出码各占一行或多行，工具标题改为独立按钮，详情在下方布局，展开与折叠状态可由辅助功能获取。命令摘要最多两行，默认字号保持紧凑。toolAXProbe3 初步通过后增加滚动检查，验证参数和结果的复制入口完整落在视口内、热区至少 44 pt，返回标题收起，未改剪贴板。
- toolAXDark4 启动时，首页提醒由两条变为一条，原团队助手提醒入口已消失。另行只读同步确认团队助手 unread=0、m.fully_read 及本账号 m.read 均已到最新，回执在本地 11:21:32，时间与 toolAXProbe3 搜索列表滚动重合。Controller 代理访问日志为空，模拟器统一日志没有可归因的 read_markers 请求记录，无法判断具体写入端。未重置已读位置。保留平台助手提醒。后续用已读团队助手直接进入，不将本次结果当作未读保护通过的证据。
- toolAXDark5 从已读入口复现滚动偏移。系统已经渲染命中的工具，但它在 Y=2494 pt，屏幕显示整组开头。现在先定位所属消息，工具可见后再定位步骤，避免用整组的顶部校正覆盖命中点。工具与思考摘要分开判断。此次只改 ATUI 和 UI 测试，无共享协议改动。
- 最大辅助字号的最终检查从已读会话直接进入。深色 toolAXDark6 为 41.761 秒，浅色 toolAXLight8 为 40.913 秒。两次目标步骤顶部均在 183.67 pt，宽 316 pt，高 314.67 pt，展开前后高度偏差在 1 pt 内，标题下方的工具原名和参数没有重叠。分别滚动到「复制参数」「复制结果」和原标题，确认热区可点击且高度不少于 44 pt，收起时标题位置变化不超过 2 pt。toolAXLight7 在开始测试前退出 137，确认进程退出后另行运行 toolAXLight8。较早失败用例的自动诊断子进程提示找不到 simctl，完整 Xcode 下直接运行 simctl 正常。
- 本轮另行只读复查 F37。尽管本机有跟踪相关服务在运行，任务 #1854 的 taskTraces 仍返回 HTTP 503。未调整 Controller 和其他客户端。
- 默认字号 toolNormal9，testCommandSearchRevealsExactStep 23.862 秒，testRoomSearchAcrossPages 38.423 秒。失败终端调用与普通工具仍为 52 pt，相邻步骤间隔 3 pt，打开历史失败详情并下滑后，收起前后行顶坐标均为 258 pt。两项 UI 测试都通过，计时包括自动化等待，不能代替真机帧率。
- Xcode 26.3、Swift 6.2.4、iOS Simulator SDK 26.2，scripts/check.sh 通过，247 项通过，21 项按条件跳过。build/current/iOS-visual-review.html 收录 52 张本地画面。build/current/AgentTeamsMobile-simulator.zip 的 SHA-256 为 a5ab2c64cbc32dfe99b7a6a68743dec713c363b6d691e79ddfd349615f79e8a7。arm64、x86_64 双架构包已解压、验签，构建、解压和安装的动态库逐字节一致。恢复浅色，首页保留平台助手的一条未读提醒。

### F11、F49 · 查看聊天详情时保留未读

- 对照 Dashboard 89eda67 的 ChatRoom.tsx 第 427–468 行，检查了窗口焦点、底部定位与最后事件。iOS 使用既有 POST read_markers 携带 m.fully_read、m.read。本次只调整 ATUI 的发送时机，ATCore 和服务协议无变化。
- 在独立的 org.agentteams.readcheck 模拟器应用中，使用同一 ChatView、AppStore 和附件按钮。预览房间起始 21 条消息，依次注入新事件。URLProtocol 拦截全部请求，记录是否请求 read_markers。未接触真实账号。改前 isolatedReader3 中阅读状态和我的文件提前发送，会话上下文关闭时漏发，搜索正常。
- 现在搜索、阅读状态、会话上下文、附件选择、撤回确认和大字号队列面板打开时暂缓已读。关闭后检查是否仍在前台、位于最新消息且没有待定位目标。附件选择共用一个展示状态，旧选择器的关闭回调不会清掉新选择器。SessionTests 覆盖三种选择器切换。
- isolatedReader5 在 iPhone 17 Pro 上运行 39.707 秒。阅读状态、上下文、我的文件、搜索和上翻历史五种场景分别等待 1.4 秒，均未提前发出请求。前四项关闭后及最后一项点「↓ 新消息」后均在 2 秒内观察到请求。这些时间是测试观察窗口。临时应用已卸载，复测工程留在未跟踪的 build/ReadCheck 下。系统文件、照片、撤回及辅助字号队列面板收到新事件的场景尚未逐个实机验证。
- 连接本机 127.0.0.1:18080，只读核对团队助手，未读与高亮均为 0，两个读取位置指向最新事件。AT_IOS_ROOM_SEARCH=1 查询的 41 条合并结果与 8 页历史一致。19 个命令结果命中 19 个步骤，其中 3 次调用失败。定位补入 170 个事件后原有已读标记和未读数未变。本轮无法归因上一轮 11:21:32 的回执，搜索对照组未复现提前已读。
- readerRealFinal 在已读团队助手上运行。testCommandSearchRevealsExactStep 用时 24.075 秒，testRoomSearchAcrossPages 用时 36.339 秒，两项均通过。工具高 52 pt、相邻步骤间隔 3 pt，失败详情收起前后位置为 258 pt。截图位于本机 build/current/read-final-*.png。未发送消息，平台助手仍保留一条未读。
- Xcode 26.3、Swift 6.2.4、iOS Simulator SDK 26.2、iPhone 17 Pro iOS 26.3.1。scripts/check.sh 通过，248 项通过，21 项按条件跳过。隔离测试结束后的自动诊断子进程提示找不到 simctl，直接调用可正常安装、启动及截图。build/current/AgentTeamsMobile-simulator.zip 的 SHA-256 为 3036746ca742b405f0a2770be62ed7ebd2ea3137ee81341444dea4d205cc372a。arm64、x86_64 双架构包已解压和验签，安装、构建与解压动态库一致。

### F07、F15、F49 · 长会话中编辑草稿

- 本机 127.0.0.1:18080 的已读团队助手。iPhone 17 Pro iOS 26.3.1，使用默认字号，搜索已失败的 execute_command，定位、展开、收起，输入 20 位数字并逐字清空，未发送。historyTypingBefore1 和 historyTypingAfter1 都加载 208 个事件、显示 66 行。临时计时从获取会话分组开始到读取最新事件 ID 结束，只记录事件数、行数、输入字节数和耗时。
- 仅对输入字节数大于 0 的记录比较。优化前 34 次，耗时中位数 1026.5 微秒、最大 1143 微秒。优化后 37 次，耗时中位数 33 微秒、最大 53 微秒。SwiftUI 会合并输入变化，因此两次取样数不同。该结果只表示这段计算的开销，不包含键盘、渲染和网络时间。首次进入会话、键盘和滚动流畅度仍需真机验证。
- ATUI 只保留一份最近使用的会话分组。HistoryAnchorTests 覆盖已读标记、跨页、编辑、撤回、同一房间的不同副本、直接修改事件、Thread 和 Agent 集合变化、房间重建。包内变更见 ProtocolChanges.md。已移除临时测量代码。
- projectionLive 使用 AT_IOS_ROOM_SEARCH=1 在本机另行登录及登出。八页历史与 41 条搜索结果匹配，命令命中 19 次，含 3 项失败。定位补入 170 个事件，从 15 行更新为 66 行。首次读取行事件集合、复用时的最新事件 ID 与正文，分别和独立计算结果逐行核对，未读计数和已读标记保持不变。
- 移除计时后运行 projectionFinal。开启 AT_IOS_HISTORY_DRAFT=1 和原先的已读命令查询用例。testCommandSearchRevealsExactStep 27.452 秒，键盘打开、草稿输入与清空后，命中步骤在原位置 2 pt 以内，保持折叠，发送按钮按预期启用与禁用。testRoomSearchAcrossPages 34.909 秒，失败行高 52 pt、相邻间距 3 pt，下滑后收起前后行顶均约 380 pt。两项通过。截图见本地 build/current/projection-*.png，iOS-visual-review.html 现有 54 张图。
- Xcode 26.3、Swift 6.2.4、iOS Simulator SDK 26.2，scripts/check.sh 通过，250 项通过、21 项按需跳过。build/current/AgentTeamsMobile-simulator.zip 的 SHA-256 为 9aa8bf1c9185a80eadf54c8510e3526d9e4004e41fc780f28ee84133f139dbe8。arm64、x86_64 模拟器构建已解压、验签，安装和解压的动态库分别与交付及构建目录一致。首页仍保留平台助手的一条未读。

### F10、F17、F18 · 文件和外部搜索工具的操作目标

- 设计依据为 app-client-design.md 的工具行与执行过程、交付表 F17–F18。对照 Dashboard 89eda67 的 views/toolcalls/tool-call-card.tsx 第 198–249 行，原生读写、列出目录和网页搜索在折叠时展示路径或查询。未知工具仍优先使用原有结果摘要。失败原因优先于操作目标，原始参数和结果保留展开与复制入口。
- Codex Harness d8e658f 的 tool_progress.py 第 46–104 行保留 server.tool、arguments 和 result。AgentTeams e5b4cc001 的 shared/lib/run_progress.py 第 7–14 行标记超长预览。只使用已收到的字段，不从截断的 JSON 推断完整结果。本轮限 ATUI 与测试，不修改 ATCore 或线上的查询接口，不触发工具调用。
- 本机 127.0.0.1:18080，已加入且未加密房间各读取至多 10 页，检查调用名与字段。此次历史中有 GitHub MCP 文件读取、代码搜索、PR 查询及 Issue 读取。外部文件操作保留网络工具图标，原生 read_file、write_file、list_directory、web_search 和未知原生调用本次未发现，仍需在对应运行时验收。
- 在已读团队助手运行 AT_IOS_ROOM_SEARCH=1。extLive2 逐条比对搜索命中与八页历史，核对 1 次 get_file_contents、6 次 search_pull_requests、6 次 issue_read 的文件路径、查询条件、完整结果计数或 Issue 编号，原始结果一致。4 次只有预览。标题仅在 Issue 编号匹配时使用，评论页空数组仅表示当前页为空。列表只在工具名命中时增加提示，不把参数和值新增到全文检索范围中。
- mcpSearchBefore 的 6 条 PR 查询只有相同的工具名和状态。折叠行里有 5 条显示原始 JSON。现仅在成功、完整并明确返回非负整数 total_count、items 且 incomplete_results 为 false 时展示数量。样本中 4 条为 0、1 条为 1、1 条预览不展示数量。默认字号下键盘上方可见这 6 条查询。文件路径中间省略，能看到文件名。仅查看已有记录，未发送消息或提交审批。
- UI 回归使用 AT_IOS_LIVE_UI=1、AT_IOS_EXTERNAL_SEARCH=1、AT_IOS_SEARCH_ROOM 指定已读团队助手，testExternalToolSearch 依次搜索 search_pull_requests、get_file_contents、issue_read，检查目标与跳转后的工具文字一致，工具整体位于导航栏和返回最新按钮之间。展开验证参数及复制结果或复制预览的入口，不改剪贴板。
- iPhone 17 Pro iOS 26.3.1 深色 UICTContentSizeCategoryAccessibilityXXXL。extDarkMax 通过点击测试，但截图中间省略隐藏了查询编号和部分文件名。extDarkMax2 允许操作目标最多 5 行后，发现其中一个操作名在折叠时被压为一行。extDarkStable 增加高度断言，测得展开前 457 pt、展开后 458.67 pt，超过 1 pt 误差。将辅助字号的固有高度应用到整行按钮并保持箭头宽度，extDarkStable2 通过，36.209 秒。三项工具分别高 458.67、458.67、263.67 pt，前后高度差不超过 1 pt，展开前后行顶偏差不超过 2 pt。截图逐项复核，文件路径、查询条件和评论提示在定位后可见。最大字号键盘弹出时，长条目仍需滚动查看下半段。
- 浅色默认字号 extLightStable 的 testCommandSearchRevealsExactStep 23.355 秒、testExternalToolSearch 37.113 秒，均通过。三个外部工具行高均为 52 pt，展开前后的高度和位置检查通过。build/current/iOS-visual-review.html 在本地保留 66 张实测画面，包含浅色和深色改前改后对照，未提交真实会话截图。
- Xcode 26.3、Swift 6.2.4、iOS Simulator SDK 26.2。scripts/check.sh 通过，253 项通过、21 项按条件跳过。build/current/AgentTeamsMobile-simulator.zip 的 SHA-256 为 d686da2b17c73892b0105e6142102441ab0f2c22778a444852fa042f7e0d8917。双架构 arm64 和 x86_64 解压验签、安装启动和动态库比对通过。已恢复模拟器浅色，首页仍有一条平台助手未读。

### F37 · Trace 刷新、收起与失效

- 对照设计中任务事件与断网保留要求、Dashboard 89eda67 的 task-trace-panel.tsx。沿用 ATCore 的 taskTraces 和项目范围校验。AgentTeams 74de68f38 的 agentteams-controller/internal/server/task_tracing.go 第 358–376 行在访问 Langfuse 前检查配置，observability_config.go 第 327–348 行缺少配置时返回 configure observability using the Controller API。本机 127.0.0.1:18080 查询返回这一 503。采集器另有写目录权限错误，未改部署，真实成功查询仍待验。
- iPhone 17 Pro iOS 26.3.1 模拟器，任务 #1854。testTaskEventsWithUnavailableTrace 在浅色原版 traceStatusNow 22.975 秒、新版 traceRetryNow 24.882 秒和深色最大辅助字号 traceRetryDark 27.719 秒通过。默认字号下原两行橙底提示压缩为带图标的一行，重试与收起有独立热区，最大辅助字号改纵排。重试、收起、进入节点和返回后仍有 39 条事件。build/current/iOS-visual-review.html 中 70 张为真实服务运行画面。
- 独立示例 traceRecovery1 15.974 秒通过。刷新遇到连接中断保留上次结果并标注，重试后保留已选 Agent。403 清除结果，收起后迟到的请求不会重新打开。仅此组使用隔离预览，未计入真实环境验收。临时应用已卸载。新增状态测试覆盖访问受限、失效、错误及重试，未修改共享协议。
- Xcode 26.3、Swift 6.2.4、iOS Simulator SDK 26.2。scripts/check.sh 通过，255 项通过，21 项按条件跳过。双架构模拟器包解压验签、安装、启动与动态库比对通过，SHA-256 为 3b5c2b7e9ceecede380cbe7fb29e6c01375547d17a8a5494137fefb93af70b3a。

### F04、F49 · 工作台选中标签

- 浅色原线条在白底对比为 1.27∶1，StyleTests 对三个浅色底的 3∶1 检查均失败。仅把浅色标签指示线调整为 #798B2B，白底达 3.79∶1。深色指示线、两种主题的主按钮仍为 #DAEE7B。原分隔线移至下层。
- iPhone 17 Pro 模拟器的 testNavigationAccessibility 在 tabsLight 29.722 秒、tabsDark 29.030 秒通过。检查助手、团队、团队详情、看板、产物、文件的热区和说明。读取三张工作台原图，选中线都覆盖完整 6 个像素行，即 2 pt。两轮测试后 Xcode 采集附加诊断提示找不到 simctl，显式使用完整 Xcode 可用，截图已从结果包导出。build/current/iOS-visual-review.html 累计 76 张实测画面。
- scripts/check.sh 通过，255 项通过、21 项按条件跳过，模拟器签名构建通过。只改 iOS 的 ATUI 与测试，未改 ATCore。

### F08、F10、F49 · 放大聊天正文与输入

- 按本轮要求，聊天气泡和输入器从默认 12 pt 改为 13 pt 系统 footnote，仍随 Dynamic Type 缩放。时间、回执保持 11 pt，工具、代码块及其他页面字号保持不变。
- 已读团队助手 testChatReadingAndMultilineDraft，iPhone 17 Pro 模拟器，改前 11.746 秒，改后浅色 12.366 秒、深色最大辅助字号 10.671 秒。输入测试文字后清空，未发送。浅色两行输入文字高度从 32 到 36 pt，发送热区 44 × 44 pt。最大辅助字号输入文字区域 105 pt，位于软键盘上方。testExternalToolSearch 37.174 秒，三项工具均为 52 pt，展开与收起的位置校验通过。
- scripts/check.sh 通过。build/current/iOS-visual-review.html 保留 82 张运行截图，含同一会话放大前后和最大字号输入。

### F13、F30、F44 · 会话多图

- 按本轮参考图，消息内采用 16∶9 圆角预览、横向缩略图和下方配文。大图保持比例，缩略图居中裁成 46 pt，52 pt 热区，选中有描边与系统选中语义。点大图进入原件，复用下载或分享、保存和侧滑返回。未在预览图上直接发起分享。
- Dashboard 89eda67 的 useFileUpload.ts 第 68 行与 markdown-message.tsx 第 247 行使用单个 m.image。send/route.ts 第 145 行与 MessageBubble.tsx 第 768 行另有 com.agentteams.file_refs。继续使用 ATCore 已验证的团队路径、兼容旧版引用和当前账号权限。支持同条消息的多份图片引用，或一张 Matrix 图片与图片引用组合。保留单图、文档、SVG 和标明超过 5 MB 的团队文件的原入口。没有新增批量发图接口。独立消息保持各自的时间、配文、引用及撤回。会话文件按已加载历史聚合不同 mxc 的图片，并保留文件名列表。
- 本机 127.0.0.1:18080，19 个未加密房间各取至多 10 页，读取 6 个 m.image 和 1 个团队引用，无单条多图样本。两个有图片的房间分别有三张。仅进入已读的 dev-team 群，通过历史搜索补载后打开会话上下文。保留平台助手的一条未读。测试没有发送消息或分享文件。
- galleryLive1 29.147 秒，最终浅色 26.955 秒、深色 galleryLiveDark 28.628 秒。三张图来自不同媒体地址，画面均为同一头像。实测第二项选中、原图标题变化、下载或分享入口、侧滑返回仍选中，截图在 build/current/iOS-visual-review.html。真实单条多图和真实多图跨账号权限变化仍待验。
- 独立示例使用仓库视觉稿和头像，通过仅监听回环的临时服务加载一张 Matrix 图片和七份团队引用。gallerySample2 浅色 12.686 秒、gallerySampleDark 深色 11.667 秒。初次预览发现首图重复请求，调整为大图与缩略图共用解码结果，服务日志确认首图从两次降为一次。验证点选第二张、打开、返回、横滑选中第八张，见 build/current/iOS-gallery-preview.html。临时应用已卸载，示例未写入正式程序或真实服务。
- 仅更改 iOS 界面及测试，未调整 ATCore 协议。PreviewTests 覆盖不同路径同名文件、原顺序、重复项、单图、混合文档和不可见团队。Xcode 26.3、Swift 6.2.4、iOS Simulator SDK 26.2，scripts/check.sh 通过，256 项通过、21 项按条件跳过。iPhone 17 Pro iOS 26.3.1 模拟器包 SHA-256 为 24787d3bb773aba10c44b0225b4abd896c97d5654c8c7b89dc09c7d64b2d91ff，arm64 和 x86_64 解压验签、动态库比对与安装启动通过。

### F03、F13、F42、F43、F49 · 团队文件预览与保存期间的权限变化

- 服务端依据为 AgentTeams 74de68f38 的 agentteams-controller/internal/server/resource_handler.go 第 917–947 行，GET /api/v1/teams 按调用方范围过滤。Dashboard 89eda67 的 src/app/api/agentteams/collaboration-files/route.ts 第 31–49 行按 team 名称和当前 teamName 解析根目录，缺团队返回 404。第 95–128 行的文件响应禁止缓存，第 129–153 行对保存目录另做成员校验。平台管理员可读的目录不一定能保存。未修改共享协议、真实团队或真实权限。
- 隔离测试用与应用相同的 SwiftUI 文件页和图集，独立模拟器应用及本地回环服务。最初测试的应用对象未稳定持有，后改用持久的测试状态，先核验当前可见团队数确实从 1 变为 0。96f0dc6 的 galleryAccessBaseline 仍在撤权后显示原图与下载按钮，第 16 行断言失败。现在团队移出或同标识换根都会移除预览、分享按钮和临时下载，原目录恢复后重新读取。延迟四秒返回的原件无法覆盖无权提示。
- galleryAccess4 用时 31.822 秒。图集第三张的缩略图请求成功，打开原件收到 403，返回时大图和该缩略图均隐藏，选中项保留。权限恢复后手动打开成功，直接用原件恢复预览，服务端记录同路径前 3 次 GET 为 200、403、200。旧流程恢复时会重复请求一次。401 和 404 复用清理分支，未逐一模拟这两种状态下的图集回退。
- 确认窗口打开后改为只读，浅色 writeGuard1 21.284 秒，深色 writeGuardFinal 22.422 秒通过。确认时按最新团队名称、根目录和成员资格校验，未发起上传，菜单仅余个人文件。以上场景只用于验证客户端收到权限变化后的处理，真实跨账号撤权及团队写入仍待验。测试应用已卸载，临时服务已停止。部分 Xcode 测试后附加诊断报告找不到 simctl，完整 Xcode 路径下的应用操作、结果包与附件导出均成功。
- 真实服务验证 使用 127.0.0.1:18080。accessLive 中 testRoomPhotoGallery 29.288 秒通过，已读 dev-team 群切换第二张、打开原件、侧滑返回保留选择。testWorkspaceImageEdgeBack 首次因 Dashboard 登录过期失败，Matrix 会话保持正常。accessRenew1 的安全输入未完成，accessRenew2 通过一次性本机管道辅助填写安全框，点击正式验证按钮、恢复目录并从团队文件打开历史图片，21.247 秒通过。管道、临时逻辑及该构建产品已清理。正式代码 teamAccessFinal 用 AT_IOS_TEAM=dev-team 和 AT_IOS_TEAM_IMAGE=Paste-avatar.png 搜索文件，17.757 秒通过。30 KB 原件来自团队聊天附件，下载按钮可用，返回后搜索词与结果保留。真实服务及隔离截图分组见本地 build/current/iOS-file-access.html（18 张）。
- Xcode 26.3、Swift 6.2.4、模拟器 SDK 26.2、iPhone 17 Pro iOS 26.3.1。scripts/check.sh 通过，257 项通过、21 项按条件跳过。新增测试覆盖同名不同目录、同目录不同团队、可读但不可写和撤权。仅改 ATUI、测试和验收记录。模拟器双架构包解压验签、安装启动和动态库比对均通过，SHA-256 为 5440eeacc423fbc880567a9b6977aff0d083b37a8611fd1fc480418c71d479ae。

### F13、F30、F44 · 图集直接分享选中原件

- 主图右下角改为 34 pt 分享图标、44 pt 热区，主图其他位置仍可打开原件。分享时重新请求当前文件并复用预览的权限校验，系统面板关闭后释放临时原件。没有把缩略图作为原件分享。未修改 ATCore 和服务端。
- iPhone 17 Pro、iOS 26.3.1，真实 127.0.0.1:18080 已读 dev-team 群。shareLive1 30.598 秒，发现列表箭头挤占预览区，隐藏了图集行的多余箭头。shareLive2 量得 43.999999999999886 pt，断言与其他按钮统一允许 0.01 pt 浮点误差。shareLive3 用时 33.467 秒，切到第二个媒体地址，系统面板显示对应 30 KB PNG，取消后保留选择，点主图和侧滑返回通过。未向任何人分享。见 build/current/share-live-switched.png、share-live-shareSheet.png 和 share-live-photoBack.png。
- 单消息八图仅为本机回环服务的独立样例。旧版 inlineShareRed 找不到入口，inlineShare1 浅色 17.366 秒、inlineShareDark 深色 18.448 秒，分享面板对应第二张 lime-mac-dark.png，返回后横滑选到第八张。shareGuards1 23.196 秒，延迟四秒期间切到第一张，未误弹第二张的分享面板。第二张再次分享返回 403，撤下主图、缩略图和分享入口，重新查看成功后恢复。见 share-example-share.png、share-dark-selected.png 和 share-guard-locked.png。真实单条多图、多人权限变化与外部分享投递未验。checkInlineShare 的 Swift 测试 257 通过、21 条件跳过，模拟器构建通过。

### F08、F10、F16–F18、F49 · 聊天阅读密度与失败提示

- 对照 [Signal iOS 的 textMessageFont](https://github.com/signalapp/Signal-iOS/blob/main/Signal/ConversationView/Components/CVComponentBodyText.swift#L322-L344)、[Telegram iOS 的 resolveFontSize](https://github.com/TelegramMessenger/Telegram-iOS/blob/master/submodules/TelegramPresentationData/Sources/PresentationData.swift#L864-L876) 和 [Apple 排版指南](https://developer.apple.com/design/human-interface-guidelines/typography)。参考它们的动态正文缩放方式。考虑工具与长回复的密度，本客户端选择 14 pt 系统字，按 body 缩放，输入同步。时间 11 pt、工具 12 pt 不变，气泡水平与垂直边距 8 和 5 pt，正文额外行距 1 pt，消息间 7 pt。
- 本机已读团队助手，iPhone 17 Pro iOS 26.3.1，同一屏末尾两条完整回复。以截图气泡底色连续区域的像素高度除以屏幕倍率 3 估算。原 13 pt 约 423 pt。dense15 的 15 pt 约 545 pt，dense14 的 14 pt 约 474 pt。14 pt 比 15 pt 多留约 71 pt 显示较早的消息，比 13 pt 多占约 51 pt。两行英文草稿分别为 36、40、34 pt，发送按钮均 44 × 44 pt。历史截图见 build/current/font-light-chatReading.png、dense15-chatReading.png 与 dense14-chatReading.png。
- 折叠时移除失败详情、命令文本与失败退出码，保留工具名、红色感叹号和耗时。辅助功能仍标注失败、退出码或失败次数，搜索仍可定位。展开可查看原因、命令参数、退出码与返回内容。只改显示，不改 Matrix、ATCore、错误判定、搜索协议或执行行为。
- Swift 回归用例先在旧逻辑产生 14 处预期失败。新增上层成功但内含 isError 的用例。实际 127.0.0.1:18080 浅色 dense14 的聊天与草稿 13.898 秒、失败命令搜索 27.803 秒、跨页定位含 get_commit 的四条调用 36.563 秒。失败命令退出码 2，定位后为 44 pt，展开后验证退出码及复制入口。连续四项默认行从 52 pt 降为 44 pt，行间 3 pt，合计减少 32 pt。展开失败原因并滚动，收起时行顶保持在 362.67 pt。未发送草稿、重新执行命令或修改任务。
- 深色最大辅助字号 UICTContentSizeCategoryAccessibilityXXXL。denseAX 跨页定位思考摘要时偏到前一段长消息，改为用实际命中的摘要定位。命令失败标记移到操作名旁边，行高从 162.33 降至 110.33 pt。denseSearchAX2 的草稿 12.356 秒、命令展开和收起 53.939 秒，均通过。另一条 get_commit 展开后，原因和结果复制入口相距约 1,500 pt，原先的同屏检查不适用。改为按实际位置逐项滚动后，denseSearchAX3 滚到结果附近时列表跳到 00:23 的另一条消息。辅助字号下改用独立失败详情，成功调用与常规字号继续原位展开。没有更改系统字体设置。
- 最终深色最大辅助字号 sheetAX，失败命令及退出码 38.711 秒、思考摘要定位和失败详情 53.802 秒。get_commit 行高 110.33 pt，滚至复制结果后点完成，返回前后行顶均为 285.67 pt。最终浅色 compactFinalLight，草稿 11.361 秒、命令 26.829 秒、跨页定位 37.235 秒。点击、滚动、折叠及位置断言通过。并排截图见 build/current/iOS-chat-density.html，含真实会话和单列标记的独立图集示例。仅用自动化检查辅助功能标签，未在真机实际听读 VoiceOver。
- Xcode 26.3、Swift 6.2.4、iOS Simulator SDK 26.2，scripts/check.sh 通过，279 项中 258 通过、21 按条件跳过。部分 XCTest 结束后收集附加诊断时提示找不到 simctl，完整 Xcode 下的测试、截图导出、安装和启动均成功。build/current/AgentTeamsMobile-simulator.zip 含 arm64 和 x86_64，解压验签、安装后动态库与本次构建比对通过。SHA-256 为 b1eea00e058bf92221be63aa9cdcc4830c4f04fdc64a3d8cfa69f620d92823e4。

### F37、F49 · Trace 步骤层级与并行耗时

- Dashboard 89eda67 的 src/lib/tracing-types.ts 第 106–129 行按起点、父级深度排序，task-trace-panel.tsx 第 96–111 行用同一执行的起止时间定位各条 Trace。AgentTeams 74de68f38 的 task_tracing.go 第 129–151 行按 Trace 读取 observations，trace_browse_view.go 第 259 行使用 parentObservationId。只修改 ATUI 展示和测试，不改协议。
- iOS 在同一 Trace 内计算层级，同一执行的不同 Trace 共享时间刻度。与 lime-mobile.png 的紧凑进度条和状态色对照，时间条放在步骤行右侧，触控高度至少 44 pt。失败行用红色叹号，详情内看原因。辅助字号下省去图条和缩进，保留时间与耗时。新增测试覆盖同刻父子、跨 Trace 同名步骤、循环引用和缺失或倒序时间。
- iPhone 17 Pro、iOS 26.3.1，独立示例 axisBefore 12.175 秒、axisNew 12.189 秒、深色最大辅助字号 axisLarge 20.424 秒。原来同刻的子步骤排在父步骤前，新版顺序和缩进正确，8 秒内两条 Trace 的重叠区间对齐，点击失败步骤看到 HTTP 503 与输入输出，关闭后可查看下一条。见 build/current/axis-before-steps.png、axis-light-steps.png、axis-light-details.png、axis-dark-steps.png 和 axis-dark-details.png。临时应用已卸载。
- 真实本机服务 axisService 26.385 秒。#1854 保留 39 条事件，查看、重试、收起 Trace 和节点详情往返通过。见 build/current/axis-live-traceRetry.png 和 axis-live-eventNode.png。Controller 仍提示需配置可观测性，采集器日志另报无法写入 /var/lib/otelcol/exporter_otlphttp_langfuse_traces。未修改部署，成功读取真实 Trace 待验。
- Xcode 26.3、Swift 6.2.4、iOS Simulator SDK 26.2。scripts/check.sh 通过，281 项中 260 通过、21 按条件跳过。build/current/AgentTeamsMobile-simulator.zip 含 arm64 和 x86_64，解压验签、安装、动态库比对和启动通过，SHA-256 为 dddf9a184263a968f7aac607e68abc0d0f6c7c0a5798c6ea175cbc16444d8869。

### F13、F30、F31、F44、F49 · 单消息双图与会话文件

- 复核 Dashboard 89eda67 的 send/route.ts 和 MessageBubble.tsx。会话文件使用与消息相同的团队引用解析和权限校验，按消息顺序列出附件及引用。图集优先显示最近消息，同条保留原顺序，按媒体地址或团队文件路径去重。SVG、文档和超过预览限制的团队图仍可从文件行打开。交付图片进入图集后仍保留所属任务入口，尚未收到含交付和多图的真实 Agent 消息。没有修改 ATCore 或服务。
- 本机 127.0.0.1:18080，临时测试应用仅增加自测房间入口和临时会话注入，ChatView、Files 和 ChatImageGallery 与交付源码逐字节比对一致。新建无邀请私有房间，客户端与独立读取均确认仅本人。模拟器通过「我的文件」先后选取 dev-team 的 Paste-avatar.png 和 Android-Avatar-1212.png，附配文发送。独立同步确认为同一消息，配文和引用顺序相符。两个文件都是 29,553 字节，画面为同一头像，选中状态和原图名可区分。没有向其他成员或 Agent 发消息，没有写入团队文件。测试后尝试撤回自测消息，确认离开，已加入房间数恢复 19，退出独立会话并卸载临时应用。
- selfGalleryCheck 侧滑返回时键盘覆盖缩略图，selfGallery1 在离开页面时取消焦点仍失败。改在点图集时收键盘。iPhone 17 Pro、iOS 26.3.1，selfGallery2 66.226 秒通过。第二张原图、侧滑返回、进入会话文件、两项引用和回到聊天保留选择均通过。截图 build/current/self-gallery-{sent,selected,original,back,context,returned}.png。真实用户间收发、不同图片内容的多图消息和跨账号撤权仍待验。
- Xcode 26.3、Swift 6.2.4、iOS 与模拟器 SDK 26.2。scripts/check.sh 通过，261 项通过、21 项按条件跳过。XCTest 结束后收集诊断的子进程提示找不到 simctl，截图已从结果包导出。双架构模拟器包解压验签、安装、动态库比对、启动通过，SHA-256 为 ec46263f8bdc55ad8e2d1a8fc9c55699af9a85e615dd06915369ead3028cb41a。真机 arm64 Debug 无签名编译通过，尚未签名或安装。按用户要求未开放局域网访问。

### F01、F02、F49 · 登录连接错误与大字号定位

- 按 app-client-design.md「连接与登录」和 integration.md 的部署前缀要求，在出错字段下显示修正方向。真机连接回环地址失败时提示该地址指向手机，模拟器提示检查 Mac 本机服务。局域网地址连接失败或超时时提醒检查 Wi-Fi、本地网络权限与服务端口，不把连接失败直接判为权限拒绝。公网超时、账号拒绝及 Controller 授权错误保持原有处理。只调整 ATUI，不改 ATCore 或接口。
- SessionTests 新增地址和字段归属检查，覆盖 Matrix 与 Controller 分别无法连接、IPv4、IPv6、localhost、.local、部署前缀与认证拒绝，20 项通过。模拟器专用 testLoginConnectionError 以 TEST_RUNNER_AT_IOS_LOGIN_UI=1 启用，需已退出账号、回环 1 端口无服务。仅用占位账号密码。
- iPhone 17 Pro、iOS 26.3.1，独立 Bundle ID 与钥匙串，登录页与交付版逐字节一致。最大辅助字号 phoneLoginBefore 只能看到笼统的连接提示。phoneLoginAX 11.498 秒通过，错误定位到地址，修改地址后提示消失，保留账号。phoneLoginLAN 12.002 秒，通过本机未监听的 Wi-Fi 地址复测局域网错误，端口仍只监听回环。对照截图 build/current/phone-login-before-connection.png、phone-login-ax-connection.png、phone-login-lan-connection.png、phone-login-lan-correcting.png。独立应用已卸载，正式模拟器包启动后恢复原助手列表，见 phone-login-installed.png。
- Xcode 26.3、Swift 6.2.4、iOS 与模拟器 SDK 26.2。scripts/check.sh 通过，262 项通过、21 项按条件跳过。模拟器双架构包解压验签、安装、启动与动态库比对通过，SHA-256 为 1c0d62b195b5b8567181c140510ff243196dbc1ecedd64abc02b6be01f897ea4。真机 arm64 Debug 未签名编译通过。iPhone 已配对，开发者模式未启用，Mac 无有效代码签名身份。未在手机安装或验证成功登录，未开放局域网。

### F30 跨应用粘贴图片

- 对照 Dashboard 89eda67 的 chat-composer.tsx 第 318–323 行。iOS 附件菜单使用系统 PasteButton 筛选图片。遇到同一项目首选图片编码损坏或读取失败，顺序尝试其余图片编码，拒绝把配文或链接作为图片。ATCore、上传协议和其他客户端未改动。
- iPhone 17 Pro 模拟器 iOS 26.3.1 的独立应用使用真实本机会话，另一个应用复制自带头像。旧逻辑触发粘贴授权对话框，见 build/current/paste-before.png。新菜单、键盘上方的 38pt 缩略图、预览和返回移除见 paste0-menu.png、paste0-draft.png、paste0-preview.png、paste0-removed.png。pasteMenu 35.807 秒完成两次粘贴并保留配文，未发消息。
- 复测 pasteVerified 首次 PNG 正常，第二次读到剪贴板已变为 TIFF，未通过 PNG 断言。只在隔离测试设备使用预先复制的一张测试 PNG，自动化测试改为一次读取，不再重复读取可能已变化的跨应用剪贴板。未上传或发送。复测的独立会话退出成功，临时模拟器已删除。修改后需用新版 Xcode 复测。
- Xcode 26.3 命令行、Swift 6.2.4、SDK 26.2，scripts/check.sh 264 项通过、21 项跳过。双架构模拟器包验签安装成功，启动见 paste-installed.png，SHA-256 b1cc5163d5ec11f4eb779d6c3237adca856e2c236f1b50b5a9e76ecc4184bdf6。真机 arm64 未签名构建通过。macOS 27.2.1 拒绝打开旧版 Xcode 图形界面（-10664），真机安装仍待签名。

### F08、F14、F16–F19 聊天正文与执行过程

- 对照用户提供的 Dashboard 截图和 agentteams-dashboard 89eda67 的 run-process-disclosure.tsx 第 157–190、207–282 行。手机保留左右头像，自己的时间与已读状态移至气泡下，助手正文去掉灰底，行内代码用淡灰底，14pt 正文随系统字号缩放。
- 视觉高度 30pt、点击高度至少 44pt 的执行摘要默认收起。完成后列步数和工具次数，运行时显示当前动作或等待状态。可见摘要独立占一步，回执按原调用去重。成功命令显示首行，失败只标红色感叹号，点开仍有参数、返回内容、退出码和已提供的错误详情。保留大字号失败详情页、搜索命中展开与原服务端数据。没有改变协议。
- Swift 6.4.2 命令行工具配套 macOS 27.2 SDK 缺 SwiftUIMacros。改用已安装的 macOS 26.5 SDK 和 SwiftPM native 构建，27 个套件共 287 项，266 项通过、21 项跳过。工具展示测试包含同一调用的开始与失败回执、失败不披露命令及结果、成功展示命令首行、空思考摘要。辅助功能 UI 测试同步更新，尚未跑 iOS。
- build/current/preview-native-folded.png 和 preview-native-open.png 为 334pt 宽的 SwiftUI 组件示例，使用本机 macOS 渲染检查折叠、展开、行内代码和时间线。未使用真机或 iOS 模拟器，未验收完整会话、键盘、动态字号、深色和搜索回跳。旧版模拟器包不包含本次界面改动。Xcode 27.2 的 App Store 安装被 Apple 账户认证超时阻塞。未变更网络配置，未开放端口。

### F16–F19 执行步骤间距

- 按 Dashboard 89eda67 的 run-process-disclosure.tsx 第 89–101 行核对说明与调用的顺序。原先说明和命令各占 44pt，短文本间隙过大。现在紧邻调用的可见说明与该工具合用整行按钮，两行各至少 22pt，点任一行可看完整说明和详情。不同工具仍分别可点。保留原始两步的计数、失败标识、单独的进行中步骤及搜索命中摘要的独立定位。
- 对照 build/current/spacing-before.png 与 spacing-after-open.png，同宽组件示例从 616px 降到 528px（2 倍图），少占 44pt。spacing-after-folded.png 为折叠版。仅为 macOS SwiftUI 组件预览，未据此通过 iPhone 验收。
- SwiftPM 使用本机 macOS 26.5 SDK，267 项通过，21 项跳过。新增覆盖合并范围、相邻工具不合并、末尾说明独立、搜索命中原摘要。iOS SDK 暂不可用，App Store 本次下载请求已取消，待用户完成 Apple 登录。

### F14、F16 回复耗时

- 按 Dashboard 89eda67 的 chat-ir/assemble.ts 第 823–838 行，用同发送者、同话题、同一轮首条可见执行步骤到最终回复修订的时间差。缺少证据时不显示估算耗时。
- 本机 127.0.0.1:18080 同步已有「现在有哪些团队」会话，2 步和 1 次工具调用合为 1 个可展开入口。工具耗时 3 毫秒，回复耗时 23 秒（23568 毫秒）。未发送消息。SwiftPM 268 项通过，21 项跳过，含流式修订、撤回、跨发送者和话题隔离。iPhone 显示待复测。

### F29、F49 输入栏录音波形

- 对照用户截图和 Dashboard a65a367 的 voice-input.tsx 第 16–53、259–271 行。录音时输入栏原位显示取消、计时、40 段音量波形和圆底方形停止按钮。复用识别的音频缓冲区，按约 50 毫秒汇总音量，安静时收为小点。仅更新波形，不存储录音。原稿和临时识别内容分开展示，结束后可编辑，转写中仍可取消。未改变 ATCore、权限范围或识别通道。
- Xcode 27.2 (27B52)、Swift 6.4.2、iOS SDK 27.2。SwiftPM 271 项通过、21 项跳过。新增有效帧、静音、响应范围、历史滚动及阶段覆盖。模拟器包通过签名和解压校验，见 build/current/AgentTeamsMobile-simulator-Xcode27.zip。真机无签名编译通过，初次签名构建缺少开发团队。
- iPhone 17 Pro 模拟器 iOS 26.3。正式客户端 testVoiceDraftCancellation 通过，20.161 秒，检查首次面板、语言、取消保留草稿和长按菜单。临时应用直接编译正式语音组件，只使用先前的本机合成中文和设备端识别，未开启麦克风、未改正式客户端授权。常规和深色最大辅助字号两组走查分别用时 30.154、13.589 秒。验证 44pt 热区、禁止发送、取消、停止、处理部分转写、追加和编辑。临时应用已卸载。见 build/current/wave-playing.png、wave-cancelled.png、wave-recording.png、wave-stopped.png。真机收音及系统中断待验。

### F16、F17、F19 工具展开与跟随最新消息

- iOS 26.3 模拟器用正式客户端在本机平台助手「现在有哪些团队」原会话复测。Timeline27a 复现长结果展开时自动滚到底部，参数行和操作按钮移出屏幕。用户展开执行过程或工具时暂停自动跟随，返回底部后恢复。保留原先历史与搜索的定位。
- Timeline27d 通过，用时 14.837 秒。分别点击说明和命令位置可打开和收起同一段详情，验证摘要与步骤无额外行距，合并按钮高 44pt，详情展开前后操作行位置差不超过 2pt。build/current/Timeline27d-turnFolded.png、Timeline27d-turnOpen.png、Timeline27d-turnDetail.png 分别为折叠、展开和详情。SwiftPM 271 项通过，21 项跳过。
- Xcode 27.2 已签名并在配对的 iPhone 17 上安装和启动 0.1.0 (1)，该次安装在本次滚动修复之前。个人团队和签名配置仅保存在本机。

### F09、F14、F16–F19 主动引用和团队执行过程

- 核对本机 agentteams-team 在 14:27:46、14:27:59、14:28:17 发起的三轮问答。Matrix 房间历史含文本预览、原位修订和终稿，三轮均没有 tool_call、thinking 或独立执行步骤。实际 Codex 容器 agentteams_codex/bridge.py 第 1890–1892 行为终稿添加触发事件关系，tool_progress.py 第 378–385 行单独发布工具及更新。Dashboard 89eda67 的 use-matrix.ts 第 861–872 行解析话题回退关系，chat-ir/assemble.ts 第 296–300 行识别 matrix-reply:。
- 仅在 ATUI 判断是否显示引用卡。Agent 的普通轮次关联没有显式引用正文时隐藏，仍保留底层 replyID。手动回复、带引用正文的回复仍可点回原文，话题回退不显示。未更改 ATCore、发送载荷、审批或回执。
- Xcode 27.2，SwiftPM 272 项通过、21 项跳过。iPhone 17 Pro 模拟器的 TeamQuote27a 通过。真实群聊 8.922 秒，平台助手 15.813 秒。见 build/current/TeamQuote27a-turnTeam.png、TeamQuote27a-turnFolded.png、TeamQuote27a-turnOpen.png、TeamQuote27a-turnDetail.png。后一条真实执行有 2 步、1 次工具调用，分别点击说明及命令可展开和收起参数与结果。
- iPhone 17 真机已签名覆盖安装并由 devicectl 确认启动成功，未读取手机屏幕。截图来自模拟器。按用户要求临时开放 Mac 当前 Wi-Fi 网段至本地服务，同一地址验证 Matrix 登录、Controller 账号、房间同步和退出成功，未修改路由器和原服务配置。

### F35 任务详情顶部进入协作房间

- 入口从概要底部移至导航栏右侧，有关联房间且非只读时显示。辅助字号使用对话图标，VoiceOver 读作「进入协作房间」。来源消息定位仍在概要内。
- 本机 #1854 长结果，原版顶部按钮断言失败。Xcode 27.2 在 iPhone 17 Pro 模拟器验证概要滚动、拓扑和事件切换、点击进房和侧滑返回事件页。默认字号及最大辅助字号走查通过，复查默认字号调整为深字黄绿底。见 build/current/TaskRoom27b-turnTaskTop.png、TaskRoom27b-turnRoom.png、TaskRoom27b-turnTaskReturn.png。

### F29 录音期间一次发送

- 输入框正文和按钮垂直居中，录音与转写复用输入行，声波最多 64 pt。点发送结束采集，等待成功的最终识别再沿原路径发送一次。方块只结束录音，叉号取消。转写失败、超时、进入后台、会话或发送目标已变化时不自动发送。
- SwiftPM 274 项通过，21 项跳过。临时模拟器应用用本地合成语音与设备端识别跑通取消、停止后保留草稿、再录制后直接发送。3 次启动录音后按钮和上一条消息位置偏差均不超过 1 pt。Replay27voice2 用例 38.225 秒，发送由本机拦截并回放 #1854 历史，没有录音、上传音频或发到真实房间。正式应用真机采集及发送待验。

### F14–F19 助手消息与执行操作

- 对照 Dashboard 89eda67 的 MessageBubble.tsx 和 assemble.ts。助手回答省去重复的头像与发送者，时间移至正文末尾，耗时从真实过程或预览首条计算。团队多人聊天保留身份。排队与停止跟随当前选定的执行消息，话题和多目标选择保留独立控制。运行中使用系统进度指示器。
- SwiftPM 275 项通过、21 项跳过。RunCompact27a 真实助手房间实测展开工具、查看参数与结果再折叠，截图含 14:44 发起的 2 步、1 次工具调用和 26 秒耗时。Manager27a 用隔离应用回放同一轮 Matrix 历史，检测到系统进度指示器、可点的停止、排队及结束后移除操作，没有实际停止或排队。

### F07、F14、F15、F29、F49 消息更新与滚动

- 对照 Dashboard 89eda67 的 use-matrix.ts、MessageBubble.tsx、use-progressive-chat-text.ts 和 ScrollPanel.tsx。首个实时预览直接显示，同一消息的增长部分按 24 ms 节奏补齐，重写文本直接替换。预览和终稿挤在一次同步里时，最新回答按约 40 段显示。已看到原生流的回合、首次加载的历史和减少动态效果模式不重播终稿。
- 短会话顶部对齐。iOS 18 及以上用实测滚动边界跟随长列表，去掉发送完成、事件更新和懒加载高度估算同时要求滚到底部的冲突。上滑阅读、定位和展开工具时暂停跟随。iOS 17 的兼容路径待真机复测。
- iPhone 17 Pro 模拟器 26.3，隔离应用回放本机 Nacos 任务的 Matrix 历史，最初 4 个事件后继续注入工具与修订事件。Nacos27a 通过，连续 12 次采样首条正文均为 162.67 pt，过程入口可点。见 build/current/Nacos27a-turnNacosBefore.png、Nacos27a-turnNacosAfter.png。仅用历史发言人重建房间，成员数和操作权限以正式应用为准。
- #1854 实际 14:38:31.961 发问，36.951 预览 134 字，37.768 原位修订至 245 字，39.007 终稿。Replay27final 在隔离应用拦截发送后按此相对时序回放，键盘下拉、发送和回复期间未见白屏，原始真机白屏未复现。RunCompact27c 在正式应用连本机服务展开和收起过程、参数与结果通过。修正了同一房间两个同名过程时测试点到导航栏背后旧按钮的问题。
- Xcode 27.2、Swift 6.4.2、模拟器 SDK 27.2，SwiftPM 276 项通过、21 项跳过。模拟器包 build/current/AgentTeamsMobile-simulator-taskroom27.zip 已解压核签。iPhone 17 已验证签名、覆盖安装、启动和进程，未查看手机屏幕。真机语音发出、连续新消息与长记录滚动需进一步验证。

### F07、F15、F19 任务房间首次打开只有工具事件

- 正式应用在 Nacos 任务房间的 NacosLive27 走查中，最近一页只够显示工具过程，未包含本轮启动事件。14:56 查询的原始历史中，启动事件在从新往旧第 200 个位置。仅打开任务会话且当前数据全部为执行通知、步骤或无可见消息时，复用每页 50 个事件的 /messages，最多再向前 8 页，遇正文、历史末尾或重复游标停止。分页结果一次合并，失败时保留手动加载，显式跳转仍走原定位路径。无新增协议或 ATCore 修改。
- SwiftPM 277 项通过，21 项跳过。正式模拟器应用连接本机服务的 NacosLive27b 通过，任务详情进入 5 人房间后可见上轮说明、当前过程、停止和发送补充。未点击停止。截图 build/current/NacosLive27b-turnLiveTask.png 和 NacosLive27b-turnLiveRoom.png。模拟器包 build/current/AgentTeamsMobile-simulator-context27.zip 已解压验签。iPhone 17 已签名覆盖安装，本次更新时手机锁屏，未再次启动。

### F35、F38、F45–F47 任务详情与桌面入口

- 对照 lime-mobile.png 的进度区与 Dashboard 89eda67 的 task-detail-page.tsx。任务详情三个页签共用导航栏的协作、来源和更多操作。取消仍要求填写原因，归档、恢复和永久删除沿用权限与二次确认。负责人和团队合并展示，完整账号和任务 ID 在任务说明或任务信息内可选取。未改 ATCore。
- iPhone 17 Pro 模拟器 26.3 连接本机服务。ToolbarBase27 在旧版找不到顶部来源按钮。Toolbar27a 在 Nacos 任务完成前打开取消、归档确认后返回，空原因不可提交。Toolbar27dark 完成后菜单仅提供归档。两次都从拓扑打开来源会话并侧滑返回。未提交任何任务变更，归档后的恢复及删除入口待重新走查。Toolbar27ax 在最大辅助字号下验证 #1854 长结果滚动、切页、进入协作房间及返回。截图见 build/current/Toolbar27a-turnOverview.png、Toolbar27a-turnActions.png、Toolbar27dark-turnOverview.png 和 Toolbar27ax-turnTaskTop.png。
- 旧包缺少 CFBundleIcons。复用官网 public/logo.svg 导出浅色和深色图标，Debug 和 Release 均使用 AgentTeams 名称。模拟器主屏幕见 build/current/Brand27-home.png。真机签名包检查 Assets.car 含深色资源，iPhone 17 覆盖安装及应用清单名称已核实，未直接查看真机主屏。未提交本机签名设置。
- Xcode 27.2、Swift 6.4.2，SwiftPM 277 项通过、21 项跳过。Debug 模拟器、真机和未签名 Release 构建通过，后两者仍提示 iPad 方向支持警告。模拟器包 build/current/AgentTeamsMobile-simulator-toolbar27.zip 已解压核签。

### F41、F42 生成的 PPTX 在网页可读，iOS 只显示文件名

- Dashboard 89eda67 的 powerpoint-slides.tsx 使用 ReactPptxViewer。真机反馈的 nacos-introduction.pptx 在原版模拟器仅显示 33 KB 的文件信息。21 个幻灯片 XML 都有重复的命名空间声明，文字节点命名空间不正确，单一空白版式直接关联主题，缺少母版。独立副本只修 XML 仍无法加载，补全母版后可以显示。
- ATUI 引入 ZIPFoundation 0.9.21。仅在系统导入失败后，识别这类单一空白版式、缺母版、只含 XML 的 PPTX。内存中按条目校验路径、类型、校验和及解压大小，最多 512 项、16 MiB。预览副本随视图退出清理。其他文件继续使用原有系统路径，下载、保存、分享始终指向原件。没有改动任务交付文件或协议。
- SwiftPM 278 项通过、21 项跳过。iPhone 17 Pro 模拟器从本机服务的任务详情、产物和助手消息打开实际文件，识别 21 页，验证前进、缩放、适配、返回。对照网页第 3 页「什么是 Nacos」。见 build/current/Deck27base-turnDeckFirst.png、Deck27live-turnDeckFirst.png、Deck27chat-turnDeckThird.png 和 Deck27artifacts-turnDeckThird.png。未逐页验收全部内容。

### F16–F19、F24、F25 执行栏与连续工具

- 正在执行的过程按转圈、执行中、停止、当前工具显示，已结束的过程仍保留标题和计数。执行行不再常驻排队按钮。支持排队的会话输入内容后从「＋」进入「排队发送」，默认发送补充。未修改后端能力判断、队列或停止协议。
- 默认字号的连续工具行最小高度由 44 pt 收到 26 pt，思考与首个工具共用 44 pt，辅助字号保留更高的操作区。iPhone 17 Pro 模拟器独立预览 Active27b 使用本地测试事件，已检查三个工具展开、连续两行中心距不超过 27 pt、失败详情开合、停止可点和输入后菜单出现。未发送控制指令。见 build/current/Active27b-turnSteps.png、Active27b-turnMenu.png。真实执行中的停止、排队仍需在获准的任务上复验。
- 同一版本的正式应用从本机助手聊天打开 Nacos 附件，复查第 3 页白色画布、缩放和侧滑返回通过。见 build/current/Deck27final-turnDeckThird.png。SwiftPM 278 项通过、21 项跳过。真机 Debug 构建签名通过，已覆盖安装至 iPhone 17 并核实应用名。真机屏幕未直接查看。模拟器包 build/current/AgentTeamsMobile-simulator-preview27.zip 已解压核签。

### F13、F20、F21、F31 助手会话的任务和文件

- 平台和团队助手右侧默认显示可上下移动的小灯泡，点按展开会话任务、会话文件，点右箭头收起。使用覆盖层，收展不占用消息布局。任务卡保留已完成任务，隐藏已归档房间，优先排列未结束任务。
- 对照 Dashboard 89eda67 的 assistant-task-notes.ts，按任务索引中的主任务来源、项目或任务的 source_room_id、Matrix 回复路由关联，区分团队和项目。首次完整刷新建立基准。前台沿用原有约 15 秒的任务刷新，新任务、主任务或子任务状态变化在灯泡或任务图标提示。只在打开相应会话任务时清除，退出账号或进程后重置。
- 对照 room-files-panel.tsx，展示当前会话中的附件、已发到会话的任务交付件和有权查看的文件引用。同名不同来源保留，标注来源和时间。文件面板沿用 Matrix 每页 50 事件，在聊天副本上按需补至约 200 事件，可继续加载历史。未发到会话的中间产物仍从任务详情查看。未改动共享协议。
- SwiftPM 281 项通过，21 项跳过。新增来源隔离、归档、进展提醒、部分刷新、撤回文件与同名文件用例。iPhone 17 Pro 模拟器连接本地真实服务，浅色 Side27e 和深色 Side27dark 各通过一轮收展、任务详情往返、文件列表和 21 页 PPT 的第 1 页至第 2 页。灯泡收展时中心纵坐标误差小于 1 pt。见 build/current/Side27e-turnCollapsed.png、Side27e-turnShelf.png、Side27e-turnTasks.png、Side27e-turnFiles.png、Side27e-turnFilePreview.png。进展红点的出现和清除由单测覆盖，尚未观察真实状态切换。未发消息或下发任务。
- 真机 Debug 构建通过，已核签并覆盖安装至连接的 iPhone 17，应用名 AgentTeams。未直接查看真机屏幕。仍有 iPad 屏幕方向构建警告。
- 模拟器包 build/current/AgentTeamsMobile-simulator-shelf27.zip 解压核签通过。

### F13、F21、F48 会话任务与看板的刷新一致性

- 复现项目工作流返回 503 时看板保留任务、助手丢失任务卡。仅对看板决定保留的同团队同项目任务沿用上次工作流来源。任务索引来源仍按最新返回值重新关联。403、退出和同名项目隔离已用 URLProtocol 验证，未修改 ATCore。
- 已复现同一会话的任务 B 有新进展，B 归档后因任务 A 仍在而红点未清。现在按会话和任务分别记录，失去可见范围即不再提示，完整刷新移除已归档记录。SwiftPM 282 项通过，21 项按需跳过。该处为协议和状态测试，非真实权限变更。
- 新增 testLiveConversationProgress。需设置 AT_IOS_LIVE_PROGRESS=1、AT_IOS_RUNNING_TITLE 和可选的 AT_IOS_RUNNING_CHAT。没有写入任务或发送消息。Progress27a 等待红点 180 秒超时，补充变更前后对照后，Progress27b 再观察 180 秒，真实 PPT 修复任务一直是 1/2、desktop_validation 进行中，未出现红点。测试跳过，不能据此认定出现与清除通过。见 build/current/Progress27b-turnBeforeProgress.png、Progress27b-turnProgressRecheck.png。
- 修复后 Shelf27fresh 在模拟器上用真实服务复测灯泡收展、进入任务、侧滑返回、文件来源和 21 页 PPT 翻页。约 15:50 再打开已显示 2/2 完成，变更发生在两次独立启动之间，不能作为同一进程红点验收。见 build/current/Shelf27fresh-turnTasks.png、Shelf27fresh-turnFiles.png 和 Shelf27fresh-turnFilePreview.png。背景会话另有「暂时找不到上次阅读位置」提示，需要排查。

### F10、F17、F19、F49 搜索命中的执行步骤

- 对照 Dashboard 89eda67 的 thinking-card.tsx，点击思考摘要原位切换单行和全文，去掉展开后重复的预览。普通连续工具步骤仍用紧凑布局。搜索命中摘要的执行组、读屏模式和辅助字号的单个步骤至少 44 pt。
- Thought27a 在搜索后工具行只有 26 pt 时失败。Thought27c 和 Thought27ax 使用本机服务真实历史，分别在浅色默认字号和深色最大辅助字号通过。检查展开、折叠、再次展开、失败详情、结果和回到最新，实测相邻步骤间隔为 0 pt。见 build/current/Thought27c-searchJump.png、Thought27c-failureDetail.png、Thought27ax-searchJump.png。SwiftPM 282 项通过，21 项按需跳过。未改动共享协议。

### F07、F11 流式编辑后的阅读位置

- 真实助手出现过「暂时找不到上次阅读位置」。复查时已产生新消息，原提示没有再次出现。仅记录行号和数量的临时诊断显示，已读标记是一次编辑，之后 4 条更新归入同一行，另有新的可见消息。诊断代码已移除。
- 契约测试复现标记后只有同一气泡更新时错误返回不可定位。现有正常分隔线优先，无独立新行但有可见更新时定位到该行，不插入虚假的未读分隔线，不推进已读。标记缺失且历史耗尽仍保留重试。修复前用例失败，修复后 SwiftPM 283 项通过、21 项跳过。尚未在真机复现同一批事件，不能认定提示只有这一种原因。未修改 ATCore。

### F13、F41、F42 助手聊天区的修订版 PPTX

- Fixed27a 从真实聊天卡片打开 nacos-introduction-fixed.pptx，只看到系统文件信息，未出现 1 / 21。此件已有母版，但空白版式仍指向主题。Fixed27c 只修正母版关联、顺序和文字节点仍然失败。与原 33 KB 版本相比，修订版还缺全部 21 个页面到版式的关系文件。
- 保留已有母版、关系 ID 与内容类型，在本地临时预览中把母版声明移至页列表之前，重连空白版式，补齐缺失的页关系。保留已有页面关系。仅在系统导入失败且符合单一空白版式特征时尝试。共用预览组件，未改下载、分享、服务端或 ATCore。
- PreviewTests 先复现已有母版时没有生成副本，再覆盖有无母版、既有关系保留、原件不变、不重复处理、路径限制。SwiftPM 283 项通过、21 项跳过。Fixed27d 和 Fixed27final 在真实聊天卡片上均验证 1 至 3 页、放大、适配、前翻与返回。Shelf27fixed 通过任务详情侧滑返回、会话文件打开和翻到第 2 页。比较两次下载的原件，27,115 字节完全相同，兼容副本 33,266 字节，21 页共 232 个文字节点内容与顺序一致。此项不代表逐页目视验收或外部软件兼容。
- 模拟器截图见 build/current/Fixed27a-turnDeckFirst.png、Fixed27final-turnDeckFirst.png、Fixed27final-turnDeckSecond.png、Fixed27final-turnDeckThird.png、Fixed27final-turnDeckZoom.png、Shelf27fixed-turnFiles.png、Shelf27fixed-turnFilePreview.png。
- Shelf27return 在任务详情侧滑返回时卡在转场，超时后结束了该次模拟器进程。采样显示主线程在反复布局。相同版本随后 Shelf27fixed 和 Shelf27again 连续两次返回通过，后者复测同一任务及旧版 33 KB PPTX 在文件列表中的打开和翻页。该卡顿偶发，根因待确认。
- Xcode 真机 Debug 构建、核签、安装至 iPhone 17 及安装列表回读均通过。未直接查看真机显示。保留 iPad 方向警告。模拟器包 build/current/AgentTeamsMobile-simulator-fixed27.zip 已解压验证签名、比对应用动态库。

### F13、F16、F22、F49 任务详情返回和执行状态查询

- Shelf27return 卡住时的主线程采样可见 SwiftUI 布局中重复调用 RunView、stopping 和 latestExecutions。现仅在房间、消息修订、登录用户、成员 ID 集合与助手 ID 集合均一致时复用上一次执行列表。每次查询仍重新检查房间可见性、只读和加密状态，停止回执独立读取，账号重置时清除。没有修改共享协议。
- QueueTests 新增同一批消息下换成员、移除助手、只读、加密、失权、终态、回放和直接改事件的检查。SwiftPM 284 项通过、21 项按需跳过。临时 Debug 测量使用 501 条事件含一次运行，连续查询 1,000 次由 113.35 ms 降至 2.33 ms。两次都返回 1,000 次运行结果。已移除测时代码，不代表实际转场耗时。
- testConversationShelf 增加 AT_IOS_REPEAT_TASK_RETURN=1。在本机真实平台助手打开同一个制作 PPT 任务并侧滑返回 5 次，然后从文件列表预览 PPT。iPhone 17 Pro 模拟器 iOS 26.3，Repeat27base 为 3.02 至 3.09 秒，Repeat27after 为 3.03 至 3.10 秒，计时包括自动化手势及可点击等待。改动前后均未再次卡住，未证明已解决原先的偶发卡顿。截图见 build/current/Repeat27after-turnReturned.png、Repeat27after-turnFilePreview.png。

### 12 月 13 日 · F13、F21、F35、F38、F41、F45–F47、F49 操作移至标签栏与会话大字模式

- 以此次布局覆盖此前导航栏方案。协作房间、来源和更多按顺序固定在概要、拓扑、事件右侧，窄屏或大字放不下时靠右另起一行。取消、归档、恢复和删除沿用原有条件和确认。未修改 ATCore 或服务接口。
- iPhone 17 Pro 模拟器 iOS 26.3 连接本机服务。Tabs27before 记录旧布局，Tabs27a 在修复 Nacos PPT 任务上验证图标与标签中心对齐、44 pt 点击区、长内容滚动、房间返回事件、来源返回拓扑、归档确认后退出。最大辅助字号初次未找到屏外目标，Tabs27ax2 改选当前首项 #1854，深色两项测试均通过。没有提交归档、删除或取消。新位置的恢复及删除仍待实测。
- ShelfAX27a 复现拖动灯泡意外展开，改为优先处理全局坐标拖动。Shelf27plain 浅色半屏通过。ShelfAX27c 文件名已经换行，但来源在半屏下沿。辅助字号默认用全高，ShelfAX27d 深色最大字号通过拖动不展开、收展不换位置、任务详情返回和 27 KB PPTX 翻至第 2 页。截图在 build/current，文件名前缀为上述测试名，后缀有 turnOverview、turnActions、turnFiles、turnFilePreview。
- Xcode 27.2，SwiftPM 284 项通过，21 项跳过。签名构建覆盖安装到 iPhone 17，已回读 AgentTeams，未直接查看手机屏幕。模拟器包 build/current/AgentTeamsMobile-simulator-tabs27.zip 已解压核签和比对动态库。iPad 方向警告仍在。进展红点和曾经的偶发返回卡顿仍待真实变更和长期验证。

### F13、F30、F41、F42、F49 · 12 月 13 日会话演示文稿复测

- iPhone 17 Pro 模拟器连本机 Matrix，在会话文件打开 Nacos 修订版 27 KB（Shape27final，浅色）与原版 33 KB（Shape27ax，深色最大辅助字号），各翻 21 页，检查第 13 页“查看本页文字”及返回列表。实图可在本地 build/current/AgentTeams-iOS-PPTX-Review.html 按页对照。
- 两份文稿存在重复形状编号，部分文本框编号溢出。临时预览副本只处理符合条件且没有动画和编号引用的页面。修复后第 4 页橙色不再残留到第 5、10、11、13 页。第 13 页原稿 5 个文本框位置重叠，原布局保留，另可展开读到 api、naming、config、core 等文字。分享和保存继续使用原件。最大字号下从个位到两位页码时翻页按钮保持原位。
- 早先服务器测试样本已清理，另用模拟器文件选择器从草稿打开本地 PDF、PPT、PPTX（LocalPDF27a、LocalPPT27a、LocalPPTX27a），翻页、缩放、还原、返回和保留配文通过，未发送。Xcode 27.2，SwiftPM 284 项通过，21 项跳过。上述结果不代表全部 Office 版式或真机验收。

### F07、F10、F15 · 12 月 13 日房间历史自动翻页

- 上翻到聊天顶部并结束滚动时自动加载上一页。首屏、搜索跳转和新消息到达不主动翻页。请求进行中显示「加载中…」，失败时在原地重试。复用现有 Matrix 分页游标和并发保护，没有修改 ATCore 和服务端接口。
- AutoHist27b 首次自动加载后跳到了新页开头。改为在插入前取回弹后的位置，优先选择可见正文。AutoHist27d 复现长表格因惰性布局的高度估算而移出屏幕。增加一次定位修正，布局期间短暂保留可见画面。AutoHist27h 慢放发现透明背景造成重影，改用会话底色。
- AutoHist27i 在 iOS 26.3 的 iPhone 17 Pro 模拟器连接本机真实 agentteams-team助手，连续上翻四页，显示行数 16 → 28 → 43 → 49 → 65。没有点击翻页。录屏核对第 4 页的表格位置，工具摘要从 11 步合并为 16 步，正文仍留在原位。各页检查旧按钮消失、未跳到更早页首以及加载后可见标记位置稳定。HistSearch27h 另验证跨页搜索 1853、定位和回到最新。
- 录屏 build/current/AgentTeams-auto-history.mp4，截帧 AutoHist27i-loading.png 和实图 AutoHist27i-historyAfter1.png 至 AutoHist27i-historyAfter4.png。Android 对齐文档第 5 页同步补充规则。
- Xcode 27.2，SwiftPM 286 项通过、21 项跳过。模拟器包 build/current/AgentTeamsMobile-simulator-history27.zip 已验证解包及签名。真机 Debug 签名构建通过，已覆盖安装至连接的 iPhone，未代用户操作真机。保留既有 iPad 方向警告。iOS 17 兼容路径、断网重试和真机手势仍待验证。

### F07、F48、F49 · 历史分页失败与原位重试

- 12 月 13 日，iOS 26.3 的 iPhone 17 Pro 模拟器。测试工程用 URLProtocol 仅让首次 Matrix 历史消息请求返回 notConnectedToInternet，登录态、首屏和重试结果来自本机真实服务。ATUI 与交付代码逐文件比对一致。测试注入没有进入正式工程，没有切断设备网络。
- HistRetry27a 发现重试按钮仅文字区域可点，高度 13.33 pt。将 44 pt 最小高度移到按钮标签内并设置矩形触控区。HistRetry27b 重试后加载到更早的工具步骤，原时间标签新增耗时。复测保留原事件 ID、姓名时间和坐标断言，允许正常补全耗时。
- HistRetry27c 在按钮高度 10% 处点按，按钮实测高 44 pt。失败时保留 16 行，恢复后显示 28 行，原消息时间位置从 253.67 pt 变为 253.75 pt。实图见 build/current/HistRetry27c-historyOffline.png 和 HistRetry27c-historyRecovered.png。
- 新增 503 重试契约测试，验证沿用失败游标、保留当前消息、历史到底不再发请求。SwiftPM 共 287 项通过、21 项跳过。未覆盖整机断网及 iOS 17 真机。

### F07、F48、F49 · 12 月 13 日连续翻过没有可见消息的页面

- Dashboard 的 ScrollPanel.tsx 在 startReached 时按还有上一页且无在途请求的条件加载。iOS 上翻时按当前会话或话题的首条可见消息判断进展。整页表情反应、编辑等事件没有带来更早消息时，沿用任务上下文的 8 页上限继续取，合并后一次刷新。失败保留已取的事件和新游标，从中断处重试。ATCore、Matrix 请求及搜索定位逻辑不变。
- 新测试在旧代码上复现只取到表情页。修复后连续读取表情、编辑和原消息，显示编辑后的正文。另一测试验证 8 页停止、下次继续及中途 503 后的重试游标。SwiftPM 共 289 项通过、21 项按需跳过。
- iPhone 17 Pro 模拟器，iOS 26.3，本机真实 agentteams-team助手。HistAX27a 用深色最大辅助字号验证原有翻页行为。修改后 HistRows27a 浅色常规字号复测，连续四页均从 16 行增至 28、43、49、65 行，每页加载后的两次测量中可见标记位置一致。截图位于 build/current/HistRows27a-historyAfter1.png 至 historyAfter4.png。
- HistPartial27a 独立测试工程注入一页表情和随后一次网络失败，首屏与重试数据来自本机服务。失败仍有 16 行，点按 44 pt 重试按钮上沿后为 28 行，原时间标签从 253.67 pt 到 253.75 pt。见 build/current/HistPartial27a-historyOffline.png 和 HistPartial27a-historyRecovered.png。未断开整机网络。
- Xcode 27.2、Swift 6.4.2、模拟器 SDK 27.2。build/current/AgentTeamsMobile-simulator-rows27.zip 解压验签通过，模拟器已恢复常规构建。真机 Debug 构建及签名检查通过，未覆盖安装。iOS 17 手势和真机上翻待测。

### F10、F17、F18、F49 · 12 月 13 日产物和消息工具

- 17:37 重新连接本机 18080。29 个已加入房间、无邀请、51 条任务记录。localTaskProgress 核对 9 个主任务和独立详情的节点数，localAssistantExecutionHistory 核对 45 组执行，localApprovalHistory 核对 2 个请求和 2 个回执。首个主任务 traces 请求仍返回 503。此次只读检查未触发新任务、发送消息或提交审批。
- 对照 Dashboard 96881f2 的 views/toolcalls/tool-call-card.tsx 与手机稿。工具行显示动作和目标，保留详情中的工具原名、参数和结果。iOS 依用户要求用感叹号标记失败，原因收在详情。原逻辑将调用层 succeeded 误作消息或产物操作成功。新增契约测试先复现，再覆盖 ok 为 false、第三方工具隔离、试运行、缺事件 ID、任务不匹配及文件路径。协议依据见 ProtocolChanges.md。
- 初始同步后各房间最多再查 5 页，独立检查程序将选定的 31 条历史工具块送入本次 ATCore 和 ATUI。8 条列表、5 条读取、2 条下载、1 条发布显示文件数或名称，1 条消息有发送确认。另 13 条读取、1 条发送仅有截断预览，不推测目标或发送确认。按事件中的块计数，未按调用 ID 合并。失败及试运行只有契约测试，缺真实同类回执。
- iPhone 17 Pro 模拟器 iOS 26.3，真实平台助手搜索 teamharness.artifact，按文件名命中修订版 PPTX，定位并展开对应发布步骤。截图 build/current/Published27c-publishedSearch.png、Published27c-publishedStep.png、Published27c-publishedDetails.png，深色最大辅助字号前缀 Published27b。常规版的下载与发布分别标出原文件和修订版，大字号下修订版文件名分行可见。
- Xcode 27.2、Swift 6.4.2、模拟器 SDK 27.2。SwiftPM 默认通过 292 项、按需跳过 21 项，另行通过上述 3 项本机测试。按 macos/build.sh 相同包名重新生成 ATCore，在 iOS 构建目录完成 macOS 调用方类型检查。模拟器包 build/current/AgentTeamsMobile-simulator-receipt27.zip 解包验签通过。真机 Debug 签名构建通过，仍有 iPad 方向警告，未安装至真机。

### F03、F48、F50 · 12 月 13 日按账号权限加载助手

- Controller e5b4cc001 的 internal/server/http.go 和 internal/auth/authorizer.go 仅对平台管理员开放 GET /api/v1/managers。Dashboard 96881f2 的 src/lib/static-identity.ts 和 src/hooks/use-agentteams-managers.ts 将服务端权限级别 1 映射为前端最高级后启用请求。iOS 直接判断服务端级别。其他账号仍取团队与 Worker 列表。未改 ATCore 或共享协议。
- 在同一账号和部署内保留已知助手房间 ID，防止目录撤权后通过 Matrix 普通房间入口重新进入。团队或 Manager 目录返回 403 时撤下对应入口，关闭受影响的会话并清理草稿。服务暂不可用时保留已有目录和错误提示。过期重登保留房间分类，退出或更换身份和地址时清空。客户端只识别本次登录期间已见过的助手房间，最终授权仍由服务端负责。
- 新增 4 个会话测试。先复现越权请求与旧私聊重新开放，再复现登录过期、同账号降权重登后仍保留私聊草稿。覆盖团队管理员、成员、团队移除、403、503 和多次刷新。SwiftPM 常规通过 296 项，按需跳过 21 项。另开启 3 项本机只读测试，核对 9 个主任务、45 组执行与 2 组审批请求和回执。
- 三个主页使用 testAssistantRoleScope 复测。环境变量 AT_IOS_LIVE_UI=1、AT_IOS_TEAM=dev-team，AT_IOS_SCOPE_ROLE 根据已登录账号选 platform 或 member。member 用例面向没有助手私聊的普通成员。对照手机稿的标题、头像、摘要和选中指示，三页保留相同导航位置。普通成员预览在独立应用和本机回环服务中运行，两轮团队刷新均未请求 Manager 目录，三个页面未见误报。见 build/current/RoleMember27c-roleAssistants.png、roleTeams.png、roleBoard.png（后两张同前缀）。没有新增真实成员或改动权限。

- iPhone 17 Pro 模拟器 iOS 26.3 直连本机 18080，管理员可见 1 个平台助手、3 个团队助手、3 个团队和 9 个已完成主任务。两套测试同时操作同一模拟器时管理员工作台断言失败，分别运行 RoleMember27c 与 RoleAdmin27c 均通过。管理员截图同目录前缀 RoleAdmin27c。隔离预览已移除。
- Xcode 27.2、Swift 6.4.2、模拟器 SDK 27.2。build/current/AgentTeamsMobile-simulator-role27.zip 解包验签与二进制比对通过。真机 Debug 构建及验签通过，仍有 iPad 方向警告，未装至真机。

### F50 · 12 月 13 日同部署跨端记录复核

以下为 Android 工作区 captures/20261213/tests 的历史记录，使用 main-dev 和独立的 iOS 工程。macOS 5fa75dc 使用实际数据与离屏视图，未覆盖鼠标操作。各组分别记录当时版本，仍需当前三端联合走查。

|验收组|已核对的历史证据|剩余问题|
|---|---|---|
|1 角色|role-ui，iOS 90bc9d6、Android 3985ee1 的普通成员仅加入 dev-team，无助手私聊。原 iOS 截图确认 Manager 403 导致误报|修复后用普通账号真实登录并验证文件权限|
|2 补充与排队|assistant-flow，iOS fd4ad24 的独立对话补充、排队及重开测试通过，三端记录均有对应回执与终稿|当时任务总数不变，仍需覆盖助手实际建任务的场景|
|3 团队消息|group，iOS 763645e。三端图片与配文事件、原图 29553 字节及摘要一致，iOS 可定位 Android 图片|收到的是普通回复，待验证结构化请求与答复关联|
|4 拓扑与事件|role-ui，iOS 90bc9d6 的 #1853 节点有 36 个文件，三端回到同一房间。旧版 iOS 事件 36 条，含旧执行的 Android 为 41 条|后续 iOS 已独立核对 41 条，三端同版复查待做|
|5 文件|file-ui，iOS 90bc9d6。Markdown、HTML、PDF、PPTX、PNG 的五份原件与 Controller 及其他两端摘要一致|当前版 iOS 主动保存到团队后的跨端核对待做|
|6 任务生命周期|task-lifecycle 记录了 iOS 90bc9d6 回看和恢复。ios-cycle 的 37471f8 记录从取消到永久删除，含 7 字节 life.md 预览。复核 ix-ios-confirm-room、ix-ios-result、ix-ios-empty、verification.txt 和 end.log，主任务和两个节点的 meta 与 files 均为 404，原 21 条不变|首次回看遇到限流与拓扑点按失败，重试通过。当前版本和普通成员授权边界待验|

### F36、F38、F49 · 12 月 13 日拓扑缩放与节点点按

- 对照交互原型的节点按钮和 Dashboard 96881f2 的 task-detail-sheet.tsx、project-dag-svg.tsx，保留整块点按、选中反馈和依赖线。节点回到图中时以描边和辅助功能选中状态标记。小于 100% 时收窄卡片、让标题换行，文字保持原字号。大于 100% 时仍能放大整张图。宽度不足时横滑，另可通过下方列表读取全名和打开节点。
- 本机 iPhone 17 Pro 模拟器 iOS 26.3，真实 #1854。旧版 GraphHitRed27 中心和右侧可以打开详情，缩到 60% 后首节点高 37.3 pt，新增触控尺寸断言失败。未复现早期跨端记录中偶发的点按无反应，不能将两次失败都归因于尺寸。
- 真实部署的 9 个主任务同层最多 2 个节点。GraphScope27 只读测试核对了 51 个目录、128 份产物，10 个目录含多个文件。#1854 主任务和五个执行分别有 1、1、4、2、1、1 份产物。没有修改任务、成员或文件。
- 16 并行节点只用于独立应用预览。GraphWide27 的 31% 全图缩放下字太小，GraphWide27b 调整后最小比例为 60%，实测首节点 85.33 × 44.67 pt。横滑至最后一列，点上沿内侧 2 pt 打开第 16 项，核对执行 ID。截图见 build/current/GraphWide27b-graphWideLeft.png、GraphWide27b-graphWideRight.png 和 GraphWide27b-graphWideNode.png。测试应用已移除，临时回环服务已关闭。
- 最终版 GraphFinal27 真实 #1853，双指放大、缩小均未误开节点，适配后点中心打开，关闭后节点仍为选中状态。缩到 60% 后首节点 85.33 × 60.67 pt，点上沿内侧 2 pt 再次进入子任务概要。截图 build/current/GraphFinal27-graphFit.png、GraphFinal27-graphMinimum.png、GraphFinal27-graphTap.png。GraphFinalDark27 真实 #1854，深色最大辅助字号，从首个节点切到全部 10 份产物，打开 analysis-notes.md 并侧滑返回，原文件行位置误差在 2 pt 内，切回节点后返回拓扑。截图前缀 GraphFinalDark27，模拟器已恢复浅色。
- Xcode 27.2、Swift 6.4.2、模拟器 SDK 27.2。SwiftPM 常规 297 项通过，21 项按需跳过，另行运行 GraphScope27 的 2 项真实测试通过。build/current/AgentTeamsMobile-simulator-graph27.zip 含 arm64 和 x86_64，解包验签和动态库比对通过。真机 Debug 构建和签名检查通过，仍有 iPad 方向警告，未装到真机。真实宽图、真机点按和完整读屏待验。

### F07、F13、F41、F42 · 12 月 13 日从聊天历史直接打开演示文稿

- 在 iOS 26.3 的 iPhone 17 Pro 模拟器连接本机 Matrix，平台助手第三次慢速上翻时主线程在 SwiftUI 布局中持续占用单核。PPTScrollBase27 复现。诊断时第 14 行保持 43.33 pt，列表估算高度在 2309 和 2382 pt 之间反复变化。尚未点开附件。调整表格横向滚动和关闭旧版高度观测均无效，已撤回。诊断日志未进入交付代码。
- iOS 18 及以上对最多 50 条可见消息行使用实际布局，超过时仍按需绘制。50 取自单页 Matrix 事件上限，实际合并后行数通常更少。未改 ATCore、分页游标、服务端或 PPTX 原件。iOS 17 仍依赖底部标记按需出现和消失，保留原路径。
- PPTPagesDeep27 使用 AT_IOS_HISTORY_PAGES=6，上翻自动加载，显示行数 8 → 17 → 30 → 38 → 47 → 57 → 68。六页分别在加载后复查可见标记，位置均未继续漂移。PPTScrollBound27 验证会话搜索定位。PPTDirect27 使用 AT_IOS_SLIDE_SCROLL=1，前四次慢滑、后四次快滑，直接点击 nacos-introduction-fixed.pptx，出现 1 / 21，前进到第 3 页、放大、适配、退回第 1 页和侧滑返回原卡片均通过。实图见 build/current/PPTDirect27-turnDeckList.png、PPTDirect27-turnDeckThird.png 和 PPTPagesDeep27-historyAfter5.png。
- Xcode 27.2 通过模拟器和本地开发签名构建。SwiftPM 297 项通过，21 项按需跳过。build/current/AgentTeams-PPT-scroll-iPhone.zip 和 AgentTeams-PPT-scroll-simulator.zip 均已验证签名及压缩包完整性。未连接真机，未验证 iOS 17、超长图文会话及实时新增跨越 50 行时的展开状态。

### F13、F41、F42、F49 · 12 月 13 日横屏演示文稿

- Dashboard 96881f2 的 powerpoint-slides.tsx 按整页适配。SlideRotateBase27 从聊天打开 Nacos 修订版，横屏目录只显示第一项，点适合页面后第三页仍裁切。iOS 预览改为按可用宽高等比居中，旋转时更新，横屏将翻页和缩放移到右侧。空间不足时兼容说明用短标签，保留完整读屏标签。没有改 ATCore、原始文件或服务端。
- iPhone 17 Pro 模拟器 iOS 26.3 连本机 Matrix。testTaskPresentation 开启 AT_IOS_SLIDE_ROTATE 和 AT_IOS_SLIDE_SHARE。SlideRotateDirect27 通过八次上翻直接打开 27 KB 修订版。SlideRotateAXfit27b 通过会话搜索打开 33 KB 版本，深色最大辅助字号。两次都从第 3 页放大后退回第 2 页，横屏检查第 2、3 页可读文字边界，转回竖屏、打开和关闭系统分享面板，再返回聊天。实图在 build/current 下，文件名后缀为 turnDeckWide、turnDeckWideNext、turnDeckFit 和 turnDeckShare。
- 两个下载原件分别为 27115 和 33036 字节，SHA-256 与此前留存样本相同，兼容副本分别为 33108 和 33782 字节。分享面板显示原件名与原件大小，未对外发送，未写入文件区。此轮未逐页横屏检查全部 21 页。已恢复竖屏浅色。
- Xcode 27.2，SwiftPM 297 项通过、21 项按需跳过。build/current/AgentTeams-PPT-fit-iPhone.zip 和 AgentTeams-PPT-fit-simulator.zip 已验证签名和压缩包完整性。配对 iPhone 17 不在线，未覆盖安装或在真机走查。

### F13、F41、F42、F49 · 12 月 13 日横屏连续翻页

- DeckWide27a 在 Nacos 修订版第 13 页复现翻页按钮纵向偏移 15.33 pt。横屏普通提示与“查看本页文字”现均保留至少 44 pt 高度。竖屏、下载原件和协议保持不变。
- 在 iPhone 17 Pro 模拟器 iOS 26.3 连接本机 Matrix，testTaskPresentation 同时开启 AT_IOS_SLIDE_ROTATE 和 AT_IOS_ALL_SLIDES，从平台助手搜索并点击聊天附件。DeckWide27b 为 27 KB 修订版浅色，DeckWideAX27b 为 33 KB 原版深色最大辅助字号。两次均横屏从第 1 页翻至 21 页，逐页检查下一页按钮中心相对第 1 页的横纵偏移均不超过 1 pt。第 13 页打开文字核对 api、naming、config、core 后返回。末页不能继续前进，回第 20 页转回竖屏仍显示第 20 页，侧滑返回原附件可点。
- build/current/AgentTeams-PPTX-Landscape.html 内含 42 张横屏实图及两张第 13 页文字截图。Chrome 已验证逐页加载、键盘翻页、放大及 390 px 宽度。原稿文本框仍有重叠，可单独查看文字。
- Xcode 27.2 已构建并校验 build/current/AgentTeams-PPT-landscape-iPhone.zip 和 AgentTeams-PPT-landscape-simulator.zip。SwiftPM 297 项通过、21 项条件跳过。工程仍有全屏与支持方向的构建警告，配对 iPhone 17 离线，未真机安装。

### F41、F42 · 12 月 13 日系统保存 PPTX 原件

- iPhone 17 Pro 模拟器从真实助手聊天卡片打开两份 PPTX，翻页、放大、适配后经系统分享面板保存到“我的 iPhone”，返回第一页和聊天。testTaskPresentation 仅在模拟器上同时指定 AT_IOS_SLIDE_SHARE 和 AT_IOS_SLIDE_SAVE_LOCAL 为 1 时执行本地导出，检查系统本地存储提供方标识。需预先保证本地没有同名文件。未写入云端、个人或团队文件区。
- PPTExport27b 修订版 27115 字节，PPTExportOrig27b 原版 33036 字节。退出预览后分别与 build/WaveProbe/verified-fixed.pptx、build/nacos-live.pptx 用 cmp 对比一致，均通过 ZIP 校验且各含 21 张幻灯片。系统保存对话框截图在 build/current 下，后缀为 turnDeckLocal.png。保留两份模拟器本地副本，此项不验证外部应用兼容性。

### F41、F42、F49 · 12 月 13 日横屏圆点选页

- DotsBase27 旧版没有竖排选页入口。横屏 PPT/PPTX 现将 176–260 pt 的操作列改为宽 44 pt 的触控区，普通圆点直径 4 pt，选中 8 pt。点按或沿圆点滑动后松手跳页，提供读屏增减操作。每页不足 10 pt 时改用可滚动圆点列。左上页码菜单可缩放、适配，文字重叠页在旁边显示文字入口。右上角展开文件信息、下载或分享及可用的保存操作。竖屏保留前后页与缩放，PDF 不改。
- iPhone 17 Pro 模拟器 iOS 26.3，平台助手真实会话。Dots27b 浅色 27 KB、DotsAX27b 深色最大辅助字号 33 KB。第 2 页旋转后检查画布和文字边界，直接跳末页、回首页、逐页点到第 21 页。第 13 页打开文字核对内容后返回。两次均从第 20 页转回竖屏后侧滑回到聊天附件。42 张截图逐张检查选中圆点位置一致。同一修订版第 2 页标题蓝条从 913 px 增至 1192 px，宽度增加约 31%。仅对比同一台模拟器同一页。
- build/current/AgentTeams-PPTX-Dots.html 使用实测截图，Chrome 已验证两套圆点、拖选、文字截图和窄屏宽度。build/current/AgentTeams-PPT-dots-iPhone.zip 和 AgentTeams-PPT-dots-simulator.zip 已校验签名和压缩包。Xcode 27.2，SwiftPM 297 项通过、21 项按条件跳过。配对 iPhone 17 不在线，未安装。仍有工程方向警告。更长文稿的滚动列和实际 VoiceOver 操作待验。
- DotsFinal27 在横屏点选第 3 页并拖回第 2 页，展开和收起文件操作，转回竖屏、打开系统分享面板、返回聊天均通过。截图 build/current/DotsFinal27-turnDeckWide.png、DotsFinal27-turnDeckActions.png。

### F30、F41、F49 · 12 月 13 日横屏草稿与长文稿

- iPhone SE 第三代模拟器 iOS 26.3，最大辅助字号。独立测试入口直接打开 DraftPreview，Sources 与客户端逐文件相同。IndexSE27base 的 375 pt 高屏幕只有 243 pt 供预览。“待发送”移到横屏顶栏并保留“待发送附件”读屏标签，竖屏和其他文件不变。IndexSE27c 可用高度 295 pt。真实修订版副本从目录点到第 13 页、检查文字入口、点末页并转回竖屏。48 页本地测试文稿单独验证滚动圆点、末页选中和返回竖屏。实图 build/current/IndexSE27c-turnDeckSEOverlap.png、IndexSE27c-turnDeckSEEnd48.png。已删除临时模拟器。
- iPhone 17 Pro 模拟器，DotsScroll27a 把 33 KB 原版在深色最大字号下打开文件操作，使圆点进入滚动模式。从第 2 页滚到第 21 页、收起再展开、回到第 2 页、回聊天通过。DotsScroll27b 重测时选页通过，侧滑返回后文件卡片移到屏外，另行跟踪。
- IndexLong27c 在正式应用的系统选择器选入 Index48QA.pptx，用 testDocumentDraft 配置 AT_IOS_LOCAL_DOCUMENT=Index48QA、AT_IOS_DRAFT_SLIDE_COUNT=48。横屏画布 706 × 304 pt，滚到末页，两次旋转后仍选中末页，返回移除附件。测试文稿只用于本地预览，未发送。

### F13、F42 · 12 月 13 日从横屏附件返回历史消息

- iPhone 17 Pro 模拟器 iOS 26.3，真实平台助手原版 33 KB，最大辅助字号。DotsScroll27b 与 DeckReturnProbe27 复现。混排 68 行，进入前卡片顶部 236.83 pt，返回时先恢复到 237 pt，约 56 ms 后列表重排到 −750.17 pt。只在 onAppear 恢复过早。
- 点击历史文件时记录消息 ID 和位置。返回布局发生偏移时复用分页的位置修正。若消息已在可见范围外，等预览真正退出时再定位。跟随最新消息、切换话题、另有定位目标时不抢位置。未改服务、协议或签名配置。
- DeckBack27c 在原版深色最大辅助字号重复横屏、选末页、收展操作、恢复竖屏及侧滑返回，文件卡片与进入前位置相差不超过 3 pt。SwiftPM 298 项通过、21 项条件跳过。真机和模拟器包已构建并验签，文件前缀为 build/current/AgentTeams-PPT-index。

### F26–F28、F50 · 12 月 13 日跨端提交与执行回执

- 只读核对本机 main-dev 的 29 个房间，4 组 Codex 审批的同账号答复均用 m.reference。原先 ATCore 在 Agent 回执前认不出这类提交。修复前匹配 0/4，修复后 4/4，4 份原始回执均为已批准。仅在本地重放时移除已过期的截止时间，逐条加入请求、答复和回执，四组都依次得到 pending、submitted、approved。未发送任何审批或答复。
- HITLTests 新增的工具审批和 Ask User 两例修复前均失败，修复后通过。SwiftPM 常规 300 项通过，21 项按条件跳过。Xcode 27.2 模拟器和真机 Debug 构建通过。iPhone 17 Pro 模拟器 iOS 26.3 的 testResolvedCodexApproval 用时 19.438 秒，搜索并展开历史审批参数，确认无重复操作按钮。截图为 build/current/ReferenceCard50a-approval.png 和 ReferenceCard50a-approvalDetails.png。
- 这次历史中未找到真实 Ask User，仍需验证新提问、多人同步以及审批过期。未在真机安装。

### F14、F15、F17 · 12 月 13 日分段回复与工具交错

- 只读获取 main-dev 29 个房间的 437 页历史，共 7697 个事件。13 轮含多个明确的 answer_segment。依次截取第二段及后续各段最后一次编辑时已到达的事件，按原时间回放。原本 24 个中间状态只显示末段。修复后 24/24 的正文与文本块均等于各段最新快照以换行连接的内容，工具步骤与各段原事件都能定位。没有向房间发消息。历史重放不覆盖真实运行中断网。
- 首次修改按补充目标分别结束预览，完整历史中多出 12 条流式预览。改为终稿结束同发送人、同话题的整轮预览。与 05314df 独立编译的 ATCore 比较，两个版本的最终历史均为 1826 行。按房间、行顺序、消息 ID、正文摘要、流式和预览标记、补充目标有无以及首个块类型逐行一致。
- ProcessTests 两项回归先失败后通过，覆盖编辑、段间换行、临时确认、工具、不同话题和补充、终稿改写与原始内容不变。SwiftPM 302 项通过，21 项按条件跳过。协议说明见 ProtocolChanges.md。

### F13、F20、F21 · 12 月 13 日会话新任务提示

- 对照 Dashboard 的 RoomTaskActivity 和 mergeMainTaskIndex。仅当前可见助手会话的来源主任务在进入后新建时触发。忽略部分加载、旧任务和节点更新，重复同步只提示一次。助手执行结束时刷新任务，仍保留原有进展红点。
- 卡片从输入区上方用 520 毫秒飞向可拖动的灯泡或任务图标，提示 6 秒，点按打开会话任务。开启减少动态效果时直接提示。
- 本机只读核对了主任务来源和创建时间。iPhone 17 Pro 模拟器的独立预览使用样例任务，验证了飞入、提示、点击打开和自动消失。没有派发新的真实任务，真机创建到提示的延迟待测。

### F09 · 12 月 13 日成员提及

- 普通消息、Agent 正文和结构化文本块将可识别成员显示成蓝色短名称，点击可查看头像与完整账号。优先使用精确的 Matrix ID，短名存在歧义时不自动猜测。仅有 m.mentions 的收件人也可见。保留链接、代码和邮箱。
- 真实服务只读核对成员与发送对象。隔离模拟器预览通过点击 @debate-pro 定位到完整账号。消息原文、编辑和发送协议保持不变。

### F02、F07、F11、F45–F47 · 12 月 13 日房间消息缓存

- 消息缓存位于应用 Caches 目录，按登录会话与房间隔离，采用完整文件保护和原子写入。每房最多 1,000 条逻辑消息，保留需要的编辑和撤回信息。翻阅更早历史时允许当前页面临时超出窗口，离开房间后裁剪。系统可回收缓存，冷启动仍需首次同步确认房间资格。
- 已有消息时省去连接占位，iOS 18 及以上首次布局直接定位底部，未读锚点和显式定位仍优先。账号与连接中的清除消息缓存会取消待写入，清除本地历史并重启同步，保留草稿和登录。归档、删除、离房、失权和退出登录时清理对应磁盘缓存。
- iPhone 17 Pro 模拟器接本机服务，两轮上翻均由 14 行增至 28 行再到 43 行，锚点未移动。终止重启恢复 43 行，清除后同步 14 行。超过 1,000 条的截断续页、数据隔离和写入顺序用单元测试验证。当前没有归档样本，本次没有在真实服务执行归档或删除。

### F08、F09、F14、F29、F49 · 12 月 13 日文字大小调整

- 聊天正文、提及、输入框和语音转写采用 iOS 的 callout 文字样式，系统默认字号下为 16 pt。时间 12 pt，工具步骤 13 pt，成员名 15 pt，保留系统动态字体和原有控件热区。
- 多行输入测试对发送按钮的 44 pt 热区沿用 0.001 pt 浮点容差。模拟器曾将 44 pt 返回成 43.99999999999994 pt。
