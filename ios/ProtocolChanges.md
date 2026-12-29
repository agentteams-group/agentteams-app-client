# iOS 使用的共享协议

## 原生客户端独立接入

iOS、macOS、Android 使用 Matrix 登录，在 Controller 前缀下携带同一 Bearer 令牌。旧版钥匙串里的 Dashboard 字段在解码时忽略。下文关于二次登录和 Cookie 的记录只适用于旧版本。

- 头像和动态帧使用 `/api/v1/avatars`。
- 团队文件使用 `/api/v1/collaboration-files`。通过 team 和 prefix 列目录，通过 team 和 key 下载，保存副本时提交 multipart 文件。
- 付费语音使用 `/api/v1/speech`。服务端需要单独配置百炼密钥，本地语音不受影响。
- 先升级 Controller。未实现新接口的服务端会返回错误，客户端不会向 Web 重试或要求额外密码。

## 第一阶段

ATCore 只使用 Foundation。保留旧的公开方法、模型和项目工作流。新增字段按可选解码或给默认值，未修改服务器协议。

- Controller 的 GET /api/v1/teams、/api/v1/tasks 分别补充团队与主任务索引。来源为 Dashboard 89eda6740e 的 team-access.ts、room-builders.ts、use-projects.ts 及 AgentTeams e5b4cc 的 agentteams-controller/internal/server/http.go。本机项目列表为空，任务索引有 20 条，包含 main 与 execution。按团队、项目、任务去重，独立主任务无需项目。
- Matrix 事件保留原 ID 和最新版本 ID，支持 m.replace、m.new_content、m.receipt、m.fully_read、邀请来源以及 com.agentteams.session_receipt 的 received/read。撤回使用 PUT /_matrix/client/v3/rooms/{room}/redact/{event}/{txn}。参考 Dashboard 的 use-matrix.ts 和 message-read-status.ts。回执显示当前为至少一人已读，未细分群聊阅读成员。
- 没有改变 macOS 调用方或数据文件。权限缺失不猜测平台助手或团队助手房间。

## 第二阶段

- Dashboard src/lib/direct-execution.ts、group-execution.ts 和 Codex Harness d8e658f 的 src/agentteams_codex/bridge.py 确认 com.agentteams.execution。私聊以 m.room.message 携带 com.agentteams.control，群聊以 com.agentteams.group_control 独立事件发送。执行与普通发送共用事务去重。只保留 Matrix 原始事件归并后的视图。使用 org.agentteams.run v1、org.agentteams.answer_preview 及 run_id，不解析模型未公开信息。
- Matrix 媒体上传使用 /_matrix/media/v3/upload，下载先用 /_matrix/client/v1/media/download，404 时回退旧版。图片配文同一消息。Controller 读取及更新 /api/v1/assistant/context，携带归属与 revision。
- Matrix 成员及房间头像新增可选 URL。Dashboard 89eda67 的 public/avatars 中 agentteams.png、animal 1–16、open-peeps 1–6 是默认图资源，按 src/lib/avatars.ts 的 FNV-1a 选择。实测 /dashboard/api/agentteams/avatars/agent/default 仅提供 Matrix 令牌返回 401，路由依赖 Dashboard 会话，未伪造身份头。缺少 Matrix 头像时用默认图，独立 Web 自定义头像尚无法同步。头像图像解码及缓存仅在 ATUI。

## 第三阶段

- 依据 Controller internal/server/http.go、human_files_handler.go，Dashboard task-detail-page.tsx、task-tracing.ts、human-files-api.ts。主任务 GET /api/v1/tasks/{id} 的 task.nodes[].dependsOn 实际引用 taskId 而非步骤 id。事件使用 /meta 的 history。/files 支持 team、artifactId、version，节点使用执行 ID。原始字节下载实测成功。
- /api/v1/tasks/{id}/traces?team=agentteams-team 返回 503，提示 configure observability using the Controller API。任务信息与下载可用，暂缺成功 Trace 证据。
- 个人区为 /api/v1/humans/{name}/files，目录 ?list=1，写入原始字节。Controller 未注册 /api/v1/teams/{team}/files，实测 404。Dashboard src/app/api/agentteams/teams/[name]/files/route.ts 依赖其服务端身份和对象存储。/dashboard/api/agentteams/teams/dev-team/files 使用 Matrix 凭据实测 401。未接入存储管理员凭据，团队文件待可用授权通道。个人文件目前复制为 Matrix 附件，未伪造团队文件键。

## 第四阶段

- 依据 AgentTeams task_cancel.go、task_room_archive.go、auth/authorizer.go 及 Dashboard agentteams-projects-api.ts、matrix-api.ts、workflow-config.ts。取消按主任务 /api/v1/tasks/{id}/cancel 或项目 /api/v1/projects/{id}/tasks/{taskId}/cancel 发送 reason 和团队查询参数。projection 为 pending 时继续等服务端刷新，不报告工具已经停止。
- GET /api/v1/task-rooms/archived，GET /api/v1/task-rooms/{roomId}/archive 返回 is_task_room、archived、can_archive、can_delete。变更前重新读取，POST 同一房间的 archive、unarchive、delete。仅允许已归档且服务端允许的房间出现删除；删除涉及消息和关联任务文件。未向现有房间提交变更。
- 增加可选 Profile.accessibleTeams 和只读状态。Matrix limited 同步不跨空档拼接，保留验证本批编辑所需的原消息。Dashboard assistant-control.ts 的 assistant_digest 必须核对两个完整 ID 才隐藏。未修改其他客户端及公共协议定义。

## 发送与文件检索复核

- Dashboard src/app/api/matrix/rooms/[roomId]/send/route.ts 第 46–51、84 行确认群聊 transaction_id 仅用于 Matrix 路径中的 agentteams_group_ 前缀事务，事件体使用 version、action、targets、msgtype、body 等。已加请求级断言。ChatRoom.tsx 第 544–550 行确认 Leader 会话未自行选择提及且没有引用时显式提及目标。
- 个人文件名／路径检索使用 human_files_handler.go 的 recursive=1 和 cursor，返回 nextKey。仅接受 files/ 下的相对路径，拒绝越级。排序使用主任务元数据 completed_at 或 created_at；/tasks/{id}/files 未返回单个产物独立时间。

## F14–F19 执行摘要与终稿

- 增加 ChatRoom.conversation 和 ChatMessage.segments，保留 timeline 和原始事件。依据 Dashboard src/components/dashboard/sections/chat/views/run-process-disclosure.tsx，同一房间、发送人、话题、run 的相邻思考摘要及工具折叠，正文、提问、附件分开。按 tool_call_id 更新，保留原有参数与定位 ID。Codex Harness src/agentteams_codex/tool_progress.py 的 started_at 和 finished_at 是毫秒，工具结果可能通过 m.replace 送达。
- Dashboard src/lib/chat-ir/assemble.ts 的 isStructuredRunAnswer 和 isPersistedQuotedReply 能识别仍带 progress_only 的团队终稿。实测 dev-team 返回 org.agentteams.reply_txn 以 matrix-reply: 开头，先前只检查 progress_only 导致终稿与预览重复。消息块回合使用 message_run_id 关联执行回执，兼容 Codex 的房间与发起事件组合 ID。
- Dashboard views/toolcalls/task-tool.ts 通过 structuredContent 或 content 的 text 解析 TeamHarness 任务回执。即使外层成功，内部 ok=false 也独立计入工具失败，保留运行终态。无新增接口或 UIKit 依赖。

## F22–F25 私聊队列

Dashboard docs/chat-message-queue.md、src/lib/direct-execution.ts、src/lib/chat-message-queue.ts 与 QueuedMessagesRunner.tsx 仅允许已核实双方成员的私聊，每个 Agent 的一次 completed 最多放行队首一条。先记录回执再发请求，失败在原位等待重试。stopping、stopped、failed、unavailable 以及新的执行开始后收到的旧回执都不放行。补充和停止仍使用原来的控制事件。新增 ChatRoom.latestExecutions 和 QueueRelease，原 executions 只返回可操作运行的语义保持不变。

## F26–F28 决策状态

- 核对 Dashboard src/lib/runtime-approval.ts、chat/intervention-card.tsx，AgentTeams shared/lib/runtime_hitl.py 及 Codex Harness bridge.py 的 question_receipt、requested_of、pending_requests。新增 DecisionStatus、Approval.status 和 QuestionRequest.status 等只读解析能力。发送格式保持不变。
- 仅将当前账号带正确原事件和请求标识的回复视为已提交。通过同房间原 Agent 的正式回执判定终态，审批还要求版本 1、runtime 与 context_id 一致。支持 severity 和 risk_details。原卡未加载时保留独立回执。
- Ask User 指定 requested_of 时按完整 Matrix ID 核对，另允许已确认属于该 Agent 团队的管理员代答。Dashboard intervention-card.tsx 使用 userLevel >= 3，但本地 Controller 的权限级别方向与该判断不能直接等同。依据 Codex bridge.py 校验请求者或团队管理员，未在客户端放宽到所有成员，最终由运行时授权。

## 本机 Matrix 编辑回归

抽取 ChatMessage.editContent 供聊天页与实测共用。m.replace 指向原始事件，m.new_content 为带 msgtype 和 body 的新正文。未改变请求格式。测试房间由 Matrix v3 createRoom 创建，preset 沿用 TeamHarness mcp/message_tool.py 使用的 private_chat，未邀请其他成员，仅撤回测试生成的消息。

## F05、F20、F21 任务链接和消息摘要

TeamHarness plugins/teamharness/mcp/common/task_native.py 的 terminal_display 在助手受理回复中生成 #workbench/tasks/{id}/collaboration?room={roomId}。新增 TaskLink 仅解码一次，要求任务 ID 和完整房间 ID 在有权访问的 BoardTask 中唯一匹配。按团队与主任务筛选 execution，索引 complete 为 true 才展示节点总数。lastDisplayMessage 过滤唤醒、控制、思考和工具副本，保留带 progress_only 的实际文本通知。未修改服务端协议。

## Dashboard 头像授权复核

Dashboard src/app/api/agentteams/avatars/[kind]/[name]/route.ts 的 GET 依赖 readServerIdentity。src/middleware.ts 在本机的会话模式要求 at_dash_sess，身份由中间件注入。src/lib/avatar-storage.ts 使用 Dashboard 独立存储的 PNG，不属于 Matrix 媒体。客户端继续尊重 docs/integration.md 登录范围，没有为头像额外转发密码。未验证其他部署的无状态身份模式。

## F02、F05、F40 可选 Dashboard 会话接入

- 补充前面的授权复核。Dashboard 89eda67 的 src/app/api/auth/login/route.ts 提供 Matrix 登录模式。使用账号页单独提交的密码和当前完整 Matrix ID，POST Controller 根路径下的 /dashboard/api/auth/login/。本机缺末尾斜线会返回 308，客户端直接请求带斜线的路由，继续拒绝跳转。只接受 mode=matrix，校验 matrix.userId 及 /api/v1/me 的 Human 名称，不使用 Console、共享管理员或 Controller 令牌登录。
- AccountSession 增加可选 DashboardAccess，旧钥匙串记录仍可解码。密码不保存。独立 Cookie 只发往同一 Controller 前缀下的 Dashboard，Matrix 和 Controller 原凭据不变。登出时请求 /dashboard/api/auth/logout/ 并注销该登录创建的 Matrix 设备。头像优先用成员 mxc，已连接时可读 /dashboard/api/agentteams/avatars/{agent|human}/{name}/，失败再用内置图。
- 实际共享区来自 src/lib/collaboration-files.ts、src/app/api/agentteams/collaboration-files/route.ts，GET /dashboard/api/agentteams/collaboration-files/?team=…&prefix=… 列目录，key 为团队根下相对路径时下载。验证 root、父目录及每段路径，过滤 .agentteams-keep 目录标记。团队 API 按当前身份检查范围，与直接访问存储的接口分开。Team 增加可选 humanMembers，兼容名称与对象。ATCore 仍只用 Foundation。

## F30、F40、F43、F44 工作区、保存与团队引用

- Dashboard 89eda67 的 src/lib/collaboration-files.ts 与 src/app/api/agentteams/collaboration-files/route.ts 按 team.name 找团队，按 teamName 或 name 构造根。GET 的 prefix 按层列举。POST 采用 multipart 的 file 字段和固定前缀 聊天附件/ 或 任务文件/，返回实际相对 key。只有团队管理员和 humanMembers 出现在保存列表，服务端最终裁决。目录浏览不提供写操作。仅在展示时省略保存路径下的 UUID 前缀，仍使用原始 key 下载和引用。
- 对照 src/components/dashboard/sections/chat/save-to-human-files.tsx，个人区 PUT /api/v1/humans/{owner}/files/{目录}/{文件名}。AgentTeams e5b4cc001 的 agentteams-controller/internal/server/human_files_handler.go 中 putFile 仅判断 If-Match，其他请求进入 PutObject。iOS 仍发 If-None-Match 星号，使用 UUID 替代毫秒时间戳降低同名覆盖风险。该请求头的测试只证明客户端有发送，无法证明服务端会拒绝冲突。
- src/lib/file-refs.ts、ChatRoom.tsx 和 FileRefPickerDialog.tsx 确认 com.agentteams.file_refs 的 refs 信封及正文后缀。新增 TeamFile 编解码，团队名和共享根须同时匹配，最多 20 条。只在后缀完全一致时隐藏。其他不可解析引用保留消息原文。个人文件仍以 Matrix 媒体发送。未扩展原有 WorkspaceFile.Source 枚举，未修改共享接口及其他客户端。

## F35 至 F38 任务事件与状态

Dashboard 89eda67 的 task-event-timeline.tsx 按时间倒序合并主任务及子任务，相同时主任务优先，其余按节点 ID、序号排列。iOS 新增 TaskEvent，按同一 team 读取 /api/v1/tasks/{taskId}/meta，使用有效 history.ts、seq、actor、action、from、to、note，缺创建或完成记录且存在对应时间时才补边界。保留已读取的事件，节点单独失败可重试。src/lib/task-status.ts 中的 waiting、running、active、success、done、error 作为已有 TaskStage 的附加输入别名，不变更枚举成员。概览结果映射来自 task-detail-sheet.tsx 的 OUTCOME_LABEL。
TaskSnapshot.originEventId 与任务索引 source_room_id 共同定位来源。先通过 Matrix 原始事件核对同一房间内的发起文字，再对照屏幕高亮。未引入新 API 或修改服务端。

## F30 图片与配文

Dashboard useFileUpload.ts 的 fileMessage 允许只用 body 存文件名，matrix/rooms/[roomId]/send/route.ts 支持群组媒体补充。本机 group_control 实际事件带 action=steer、msgtype=m.image、filename、info、url 和不同的 body。ChatMessage 新增只读 captionOrText 和 imageURI，原始 body 保留。APIClient.thumbnail 沿用下载的 Matrix 鉴权和 404 回退，client/v1/media/thumbnail 与 media/v3/thumbnail 在本机均返回 PNG 200。仅对 mxc 资源请求 400×320 的 scale 缩略图。图像解码、会话级缓存属于 ATUI。

## F45 至 F47 任务取消、归档与清理

- Dashboard 89eda67 的 sections/projects/workflow-config.ts 和 sections/task-detail-sheet.tsx，Controller e5b4cc001 的 internal/server/task_meta_commit.go、task_cancel.go 共同确认 completed、revision、blocked、cancelled 是取消判断中的终态。BoardTask 新增 mayCancel 和 unsettledExecutions，主任务按团队及 main_task_id 核对 execution，缺失或不完整索引不宣称节点全部结束。保留原 API，POST /api/v1/tasks/{id}/cancel 或 /api/v1/projects/{project}/tasks/{id}/cancel，带 team 与非空 reason。projection 只描述同步进度。
- 本机 /api/v1/tasks/{id}/meta 的取消历史含 action、actor、to、ts，原因在外层 cancel_reason。Controller task_cancel.go 同时写入主任务和未完成子节点。TaskEvent 仅对无独立说明的 cancelled 事件回填本任务原因。
- internal/server/task_room_archive.go 在 /api/v1/task-rooms/{room}/archive 返回 is_task_room、archived、can_archive、can_delete，操作前重新 GET，再 POST archive、unarchive 或 delete。删除先核对任务目录与终态、清理文件，再请求 Matrix。409、503 或 502 不得视为成功，清理和 Matrix 操作不具有事务原子性。/api/v1/task-rooms/archived 由服务端裁剪权限，客户端按 room_meta.teamName 过滤已授权结果。无服务端接口、字段或其他客户端改动。

## F48 增量同步重连

Dashboard 89eda67 的 src/app/api/matrix/sync/route.ts 使用 /_matrix/client/v3/sync，支持非负 timeout 和 since。本次保留 APIClient.sync(_:since:) 原签名、首次请求和 30000 毫秒长轮询，新增 sync(_:since:wait:) 重载供重连使用。失败后沿用上一次成功的 next_batch，以 timeout=0 取回积压事件，成功后回到长轮询。手动重试只重启同步任务，不重置房间、草稿或重复发送。未新增服务端接口或修改 Matrix 事件。

## F31 任务交付和审查报告

- AgentTeams e5b4cc001 的 agentteams-controller/internal/server/task_artifact_projection.go 将 m.file 的 body 设为路径、filename 设为末段，org.agentteams.task_artifact.taskId 可以是执行节点。Dashboard 89eda67 的 src/lib/chat-ir/assemble.ts 识别 com.agentteams.attachment 关系。真实样本有 29 个附件在最近百条事件中没有父事件，仍需保留独立入口。ChatMessage.delivery 只读解析 output 元数据，不替换下载地址。TaskDelivery.resolve 须在当前房间中找到唯一任务记录，按该记录的团队、主任务 ID、房间定位看板项。缺失或歧义时显示原始 ID，保留 Matrix 附件。
- Dashboard src/lib/a2ui/protocol.ts、parser.ts、sections/chat/review-report-card.tsx、views/MessageBubble.tsx 定义 verdict、正数轮次、问题分级和修复派单文本。新增 ReviewReport 校验、无效块回退与可选字段，使用原报告事件 ID 并提及报告发送者。ChatRoom.canPostMessage 按本人加入状态和 m.room.power_levels 判断可选操作，归档与加密会话不派单，实际发言仍由服务端裁决。未增加任务创建、放行 API 或自动发送。

## F41、F42 多层目录中的任务产物

AgentTeams e5b4cc001 的 agentteams-controller/internal/server/task_file_publish.go 中 validTaskFileName 支持清理后不变的相对路径。task_files.go 按 artifactId 和 version 校验产物，旧格式按 name 取文件。原 iOS 将服务器路径整体当作单个文件名校验，误拒绝了带目录的 JSON。WorkspaceFile 新增只读 localName，仅对任务产物逐段校验，拒绝空段、绝对路径、点段、反斜线和 NUL，只在独立临时目录落盘或另存时使用末段。远程身份、原始路径、版本参数、个人文件和 Matrix 的单文件名规则不变。

## F41、F42 下载原件与预览上限

- ATCore 新增 APIClient.localFile 的 WorkspaceFile 和 TeamFile 重载，返回 FileDownload，在使用结束时释放临时副本。原 data、bytes、teamData 及模型不变。复用版本化任务产物、个人文件、Matrix Bearer 和 Dashboard 团队 Cookie 请求，Matrix 仅在 404 时尝试 media/v3。原件使用 URLSession 下载到磁盘，网络错误与非 2xx 不作为文件打开。iOS 启动时只清理自己的预览缓存。ATCore 仅用 Foundation。
- Dashboard 89eda67 的 src/lib/preview-limit.ts、src/lib/document-preview.ts 和 src/components/dashboard/document-preview.tsx 为依据。普通文件用默认 5 MiB，PDF、PPT、PPTX 50 MiB。未发现向移动端下发 Dashboard 环境覆盖值的协议。已知超限先询问下载，未知大小下载后检查实际长度。PDFKit 和 WebKit 仅用于 iOS，演示文稿禁用页面脚本、远程 HTTP(S) 和外部导航。WebKit 生成的幻灯片结构可能随系统变化，识别不到页面时交给 Quick Look，届时不能保证自定义分页。
- AgentTeams e5b4cc001 的 agentteams-controller/internal/server/human_files_handler.go 第 1058–1110、1373–1379、1516–1521 行。DELETE 单文件会留下零字节删除标记，递归 GET /api/v1/humans/{name}/files?recursive=1 过滤标记，非递归 GET 仍可返回空前缀。真实服务复现，影响目录展示。目录删除不受支持，未绕过 Controller 操作存储，未在客户端隐藏空目录。

## F07、F10、F11、F15 跨页编辑和已读位置

- Dashboard 89eda67 的 src/hooks/use-matrix.test.ts 覆盖仅有 m.replace 的首屏。src/app/api/matrix/rooms/[roomId]/event/[eventId]/route.ts 与 AgentTeams e5b4cc001 的 plugins/teamharness/mcp/artifact/publish.py 第 544 行均使用 GET /_matrix/client/v3/rooms/{roomId}/event/{eventId}。本机 4 个房间的首次 /sync 各缺 1 个编辑目标，实测 GET 返回的 room_id、event_id 和完整 sender 都匹配。
- MatrixEvent 新增可选 room_id，旧同步事件仍能解码。APIClient.originalMessage 校验请求范围及响应类型。ChatRoom.missingEditRoots、restoreOriginals、canonicalID 支持取回原件、重新核对在途撤回、跨域同名发送人和旧版本定位。未核实来源的编辑不生成可交互气泡。403、404、无效响应略过，网络失败可重试。对归档、加密房间不追加原件读取。ChatRoom.prepend 仅合并当前游标的历史，翻完后普通增量不重置向前游标，limited 同步可重新建立边界。
- Dashboard src/lib/chat-ir/assemble.ts 的 latestEventId 与 latestTopLevelEventId、src/components/dashboard/sections/chat/ChatRoom.tsx 的 markAllRead 和 structures/TimelinePanel.tsx 分别提供末读、回执、分隔线依据。APIClient.markRead 保留旧签名，新重载允许同一次 POST /_matrix/client/v3/rooms/{roomId}/read_markers 的 m.fully_read 与 m.read 使用不同事件。房间回执排除原始 m.thread 回复，编辑版本按原始关系处理，窗口只有话题时回退至最新。iOS 沿用一个请求，尚未测试服务器拒绝某个字段的情况。
- AgentTeams agentteams-controller/internal/server/assistant_delivery.go 第 94 行写入 org.agentteams.assistant_reminder。Dashboard src/lib/assistant-reminders.ts 排除本人消息，校验 recipient、title 和 body。iOS 区分私人提醒、m.mentions.user_ids、notification_count 及 highlight_count。没有用用户名短名推断接收者，未新增服务端写操作。

## F22 至 F25 双人助手房间和执行控制

- 本机 127.0.0.1:18080 的 /sync、房间 state 和 joined_members 显示，默认 Manager 的双人房间发布 stop、steer、steer_media。dev-team 和 agentteams-team 的双人 Leader 房间发布 group_stop、group_steer、group_steer_media，并提供 message_run_id 和含当前用户的 controllers。人数不能用于决定控制事件格式。
- Dashboard 89eda67 的 src/lib/direct-execution.ts、group-execution.ts 和 ChatRoom.tsx 第 407–420、536–581 行区分运行能力、@、当前轮回复和单一执行目标。src/app/api/matrix/rooms/[roomId]/send/route.ts 第 38–48、80–85 行及 Codex Harness d8e658f 的 src/agentteams_codex/bridge.py 第 615–650、679 行是群聊事务、目标房间、Agent 与 run 的依据。iOS 继续发送 m.room.message 中的 com.agentteams.control 或 com.agentteams.group_control 事件，重试复用事务，不更改服务端和共享载荷。
- Dashboard docs/chat-message-queue.md 要求运行中提前发送走补充，src/lib/chat-message-queue.ts 直接发送已保存的请求，QueuedMessagesRunner.tsx 只取直接执行。iOS 按产品要求选择运行中提前发送走补充，同时允许已核对助手房间、两名成员和完整 Matrix ID、具备 group_steer 能力的 Leader 私聊使用本地队列。多人群聊不自动出队。此差异仅在客户端生效。
- ATCore.Execution 在内部保留可选的消息运行标识和开始事件时间。新增包内目标选择、队列资格和 QueueRelease.consume 重载。旧公开调用仍只消费直接执行。新逻辑仅接受同一 Agent 的 completed，重复回执、历史缺口后缺少开始依据的其他轮次、成员变化、只读与加密房间不放行。队列仅在本次登录的内存中保存。ATCore 未引入 UIKit。

## F01、F02、F03、F48 登录失败与权限恢复

- Dashboard 89eda67 的 src/app/api/auth/login/route.ts 第 195–232 行将 Matrix 登录 HTTP 401、403 归为身份验证失败。Controller e5b4cc001 的 agentteams-controller/internal/server/http.go 第 136–148 行要求 GET /api/v1/me 的调用人有 Matrix 身份。ATCore 增加包内 loginHuman 和 ControllerLoginError 以区分这两步，公开 APIClient.login 仍抛出原始错误。Controller 校验失败仍尝试注销新建的 Matrix 会话。ServerAddress 额外拒绝空端口、零端口和超出 65535 的值。没有新增网络请求类型或修改共享模型字段。
- Dashboard src/components/dashboard/sections/chat/ChatSection.tsx 第 152–153、292–298 行和 src/lib/team-access.ts 第 3–7 行在列表与跳转都限制助手访问。iOS 延续 Controller 的 permissionLevel 1 平台权限，团队助手优先比对完整 admin.matrixUserId。同步仍包含房间时，也在已知受限房间过滤提醒，拦截打开、标已读、自动出队、控制与发送。权限变化在刷新后撤回对应导航、队列和草稿。服务端仍决定最终权限。
- 同一账号、相同 Matrix 和 Controller 根地址重新登录后，等待首次同步与资源刷新完成，再逐层恢复允许访问的路径。对不可访问的节点及其子页面放弃恢复，之后不会因普通刷新跳转。账号或部署变化清空先前上下文。访问失效后的恢复只在当前进程内进行。生产凭据仅使用系统钥匙串，登录表单只在成功后记住两项已验证地址。

## F06 房间邀请

- Dashboard 89eda67 的 src/hooks/use-global-matrix-sync.ts 第 326–354 行、src/lib/matrix-invite-store.ts 及 chat-room-sidebar.tsx 以 rooms.invite、join、leave 维护邀请，错误与处理中状态按房间区分。iOS 保留 MatrixState.apply 公开签名，新增包内重载按完整当前 ID 匹配 m.room.member 邀请，不把 m.room.name 的发送者误作邀请人。缺名称回退房间 ID，旧事件缺发送人时如实标明。
- Dashboard 的 src/app/api/matrix/rooms/[roomId]/{join,leave}/route.ts 与 joined-rooms/route.ts、AgentTeams e5b4cc001 的 agentteams-controller/internal/matrix/client.go 第 1028–1031、1084 行为依据。ATCore 包内增加 GET /_matrix/client/v3/joined_rooms。加入仍为 POST /_matrix/client/v3/join/{id}，使用 ! 房间 ID 时仅采纳返回 room_id 一致的成功响应。拒绝使用 POST /_matrix/client/v3/rooms/{id}/leave。先读已加入房间并再次核对当前登录与邀请，另一端已加入时取消离开请求、触发同步。服务器没有原子化的条件拒绝，预检后到请求到达前仍有短暂并发窗口。

## F08、F12、F24、F30 Matrix 媒体上传

- 对照 Dashboard 89eda67 的 src/components/dashboard/sections/chat/hooks/useFileUpload.ts 第 61–117 行、src/app/api/matrix/rooms/[roomId]/upload/route.ts 和 AgentTeams e5b4cc001 的 plugins/teamharness/mcp/artifact/publish.py 第 367、490 行。继续使用 POST /_matrix/media/v3/upload?filename= 和二进制请求体。读取 content_uri，沿用 m.image 或 m.file 的 url、info.mimetype 和 info.size。图片和文件均以 filename 存文件名，body 存配文或回退文件名，本机 Matrix 已回读。未更改共享消息格式。
- ATCore 公开 upload 和 bytes 签名不变，包内增加带进度回调的上传重载，使用 Foundation URLSessionTaskDelegate 统计已发送字节，继续禁止重定向。上传响应与下载共用 mxc 路径校验，拒绝空段、点路径或多余路径段。HTTP 413 显示大小限制。ATUI 将进度绑定至房间与话题草稿，不把字节发送完毕视为消息提交成功。未添加 UIKit 或更改公共模型。

## F14、F15、F22、F25 停止回执与消息版本

- Dashboard 89eda67 的 src/lib/direct-execution.ts 第 26–74 行按阶段选择执行状态，停止回执支持 message_id、message_run_id 及来源事件 ID。Codex Harness d8e658f 的 src/agentteams_codex/bridge.py 第 675–681、1353–1355 行发送回复事件 ID。本机现有两次停止均有 message_run_id。
- ATCore 在当前房间按完整发送者匹配原消息或其编辑 ID，保留 run_id 和 Codex 消息运行编号兼容路径。已撤回回执不生效。停止之后的流式新根与编辑不覆盖原文，仍保留运行时取消说明。摘要与可操作运行使用相同的阶段优先级，迟到的 running 不覆盖停止中和终态。没有增加请求或更改公开签名。

## F48 Matrix 请求限流

- 对照 Dashboard 89eda67 的 src/lib/matrix-api.ts 第 168–215 行、src/components/dashboard/sections/chat/hooks/useOutboundMessages.ts 第 202–211 行。tuwunel-agentteams 的 src/core/error/response.rs 将 LimitExceeded 映射为 429，src/service/delayed_events/tests.rs 覆盖 retry_after_ms。
- ATCore 在 Matrix JSON 非成功响应中识别 HTTP 429 或 M_LIMIT_EXCEEDED。优先使用 retry_after_ms，其次为 Retry-After 秒数，向上取整，默认 30 秒，最多 300 秒。公开 request 和 sync 保留原签名和 APIError.http 错误类型。新增包内 syncUpdates 将等待时间传给 ATUI，无 UIKit 依赖、公共模型或请求体变化。仅增量及初始同步自动重试，发送失败由用户决定是否重试。

## F32 提醒保存与冲突

- Dashboard 89eda67 的 assistant-reminder-settings.tsx 第 24–76 行按 team 或 manager 区分 GET、PUT。Controller e5b4cc001 的 assistant_handler.go 第 88–182 行确认 PUT 直接返回新视图，校验 owner、revision、30 至 31536000 秒及当前路由。assistant_route.go 将 recipient 绑定到完整 Matrix ID。
- iOS 仅修改 ATUI。继续使用 /api/v1/assistant/context，提交 owner、revision、enabled、everySeconds。检查 roomId 与响应中存在的 recipient，兼容未传 recipient 的旧响应。403、409 后清除可提交版本，不自动重放写入。没有 ATCore 或服务端协议变化。

## F14、F26 至 F28 请求版本和答复范围

- Dashboard 89eda67 的 intervention-card.tsx 第 56–67、124–145、258–286 行及 src/lib/intervention-timeout.ts 提供推荐、选择管理员例外、默认 30 分钟等待窗口的依据。Codex Harness d8e658f 的 bridge.py 第 1006–1041、1119–1159 行给出逐题校验、description、expires_at 毫秒和审批正文结构。Controller 仓库 e5b4cc001 的 plugins/teamharness/mcp/room/notify.py 第 566–573 行与 hitl_answer.py 第 7–47、84–88 行说明 request_attention 的提问和正式回执。Human 答复不代表业务批准或执行恢复。
- ATCore 的 Approval、QuestionRequest、HumanQuestion 和 Option 新增 Equatable，包内保留源消息版本、块序号、选项说明、推荐与截止时间。公开方法、Matrix 消息和审批指令不变。ATUI 提交前复核当前消息快照，同一原始事件被改写时旧决策不再有效。仅在 Codex 正文前后格式和请求编号严格匹配时精简可见命令提示。搜索、复制和传输保留原文。无 UIKit 和服务端改动。

## F17、F18 工具类别和有限长度的结果

- Dashboard 89eda67 的 src/components/dashboard/sections/chat/views/toolcalls/ 下 index.tsx 第 31–65 行、tool-call-card.tsx 第 24–36、214–253 行和 task-tool.ts 第 32–75 行区分工具操作、结果和任务业务状态。Codex Harness d8e658f 的 src/agentteams_codex/tool_progress.py 第 52–99 行提供 execute_command、apply_patch、server.tool 及起止事件参数、结果。AgentTeams e5b4cc001 的 shared/lib/run_progress.py 第 7–14 行将超过 4096 UTF-8 字节的值限制为 preview 字符串并置 truncated 为 true。
- ATCore 仅将 RunProcess.Step.taskReceipt 从私有改为包内只读，复用原有回执解析。ATUI 兼容 args 和 arguments 的对象或 JSON 字符串。仅同时存在预览字符串和截断标志才按预览展示。无公开接口、线上字段或服务端改动，剪贴板操作留在 UI 层。

## F05、F11 待办与提醒计数

- AgentTeams e5b4cc001 的 agentteams-controller/internal/server/attention_read.go 第 15–72、145–161、190–198 行确认 GET /api/v1/projects/{id}/attention 默认仅返回未解决项，room_id 和 event_id 可选。Dashboard 89eda67 的 src/lib/agentteams-projects-api.ts 第 541–558 行和 src/components/dashboard/sections/project-attention-panel.tsx 第 42–72 行区分已超时和已处理。ATCore.AttentionItem 仅读取可选的包内 expires_at，复用 TaskEvent.date 解析。未更改公开调用、请求或回执。
- 同版 Controller 的 assistant_delivery.go 第 94 行以路由名作为 title。Dashboard 的 src/lib/assistant-reminders.ts 取第一段正文并去掉 Markdown 链接地址。ATUI 按已加入会话、权限和收件人筛选，原房间和原事件定位。没有 room_id 或无权查看的任务不计入可跳转列表。聚合入口不会提交决定，跳转后回到末尾才沿用现有已读逻辑。

## F33 至 F35 看板项目和任务时间

- AgentTeams e5b4cc001 的 agentteams-controller/internal/server/project_handler.go 第 752–789、905–919、1224–1264 行说明 GET /api/v1/projects 可返回可选 updated_at，workflow 使用项目和团队限定，tasks_detail 仍优先。task_tracing.go 第 21–29 行给出 GET /api/v1/tasks 的 created_at。ATCore 只增加 Project.updated_at 与 TaskRecord.created_at 两个可选包内字段，复用 TaskEvent.date，缺失或不识别时仍能解码。公开方法和请求未变。
- Dashboard 89eda67 的 src/components/dashboard/sections/tasks-section.tsx 第 573–603、675–683、897–924 行使用项目时间排序、房间时间兜底、缺时间置后、标题及子任务筛选。iOS 优先采用项目 updated_at，缺失时按组内任务创建时间或已同步房间末条消息时间，无可用日期按名称排序。无项目编号的独立任务按团队单列。
- 任务进度、子任务搜索、详情刷新、依赖名称和来源会话使用团队、项目和任务编号匹配本地索引。服务端 task_resource.go 第 103–122 行按 task id 和服务端解析的团队定位，保留现有 GET /api/v1/tasks/{id}?team=...，未追加未核实的项目参数。工作流临时断线、429 或服务端错误仅沿用同项目同团队的已加载记录。权限拒绝或项目移除不复用该工作流缓存。

## F39 项目产物、节点归属与查询参数

- Dashboard 89eda67 的 src/components/dashboard/sections/artifacts-section.tsx 第 91–145、217–255、294–332、355–362 行及 src/app/api/agentteams/projects/[id]/tasks/[taskId]/artifact/route.ts 给出类型分类、项目和团队范围、结果与交付清单的区分。AgentTeams e5b4cc001 的 agentteams-controller/internal/server/project_handler.go 第 372–394、1349–1377、1577–1730 行校验团队、项目、任务与声明路径。iOS 从 Workflow.Detail 读取可选 project_id、result_path、deliverables。只接受当前项目或任务目录内的声明，不把客户端输入拼为路径。GET /api/v1/projects/{id}/tasks/{taskId}/artifact 保留 team，结果文件不传 path，其他交付物传完整声明路径。
- 同版本 task_files.go 第 23–108 行、task_file_catalog.go 第 20–100 行及 task_resource.go 第 229 行提供原生文件目录和快照。任务和全局产物使用同一合并规则，保留执行节点 taskId、artifactId、version 及团队，同名节点文件分列。节点名按执行 taskId 解析。task_complete.go 第 249–261 行、task_submit.go 第 169–193 行和 plugins/teamharness/mcp/artifact/publish.py 第 813–833 行说明结果可投影为版本摘要，展示 result.md 并优先使用原生文件引用。文件目录没有独立时间戳，时间排序使用项目或任务时间。
- 新增模型字段和合并方法仅包内可用，旧响应缺字段仍能解析，公开枚举及 API 签名不变。ServerAddress.url 在组装 URLQueryItem 后将查询中的字面加号编码为 %2B。Go net/url/url.go 第 265–267 行会把查询中的裸加号解析为空格，已用含中文、空格和加号的交付路径及 Matrix 游标做回归。未修改服务端和其他端代码，ATCore 无 UIKit 依赖。

## F08、F24、F30、F48 发送确认与重试

- Dashboard 89eda67 的 src/hooks/use-matrix.ts 第 413–446 行、src/app/api/matrix/rooms/[roomId]/send/route.ts 第 46–50 行及 AgentTeams 2676de169 的 agentteams-controller/internal/matrix/client.go 第 791–806 行使用带事务 ID 的 Matrix PUT。普通消息使用 m.room.message，群聊控制沿用 com.agentteams.group_control 和 agentteams_group_ 前缀。APIClient 把已有群控事务 ID 生成逻辑提取为内部方法，保留原有显式 ID 及剔除请求体 transaction_id 的行为。
- Tuwunel f60e115 的 src/service/transaction_ids/mod.rs 第 173–185 行和 src/main/tests/redact_transaction_ids.rs 第 76–101 行涉及事务去重范围与可见性。本机同设备重复提交同一事务返回相同事件 ID，同步只有一条，含 unsigned.transaction_id。不能假定重新登录后跨设备去重。
- ATCore 的 MatrixEvent 增加可选内部 unsigned 字段，只读取 transaction_id。包内 confirmsSend 按所在房间、完整发送者 ID、非状态事件、事件 ID、事件类型和服务器回传的事务 ID 匹配。正文、content.transaction_id 和其他账号的同名发送者不能确认投递。无回传字段仍可解码，沿用 HTTP 结果与手动重试。确认投递不代表对端已读或 Agent 已执行。公开方法、服务端请求、其他客户端不变，未引入 UIKit。

## F10、F14、F16、F17 执行回执和耗时

- Dashboard 89eda67 的 src/hooks/use-matrix.ts 第 929–965、1110 行处理编辑前后的工具计时。聊天视图 run-process-disclosure.tsx 第 55–88、221–235 行和 toolcalls/tool-call-card.tsx 第 65–78、154–170 行区分执行终态、估算、提示和错误。历史 AgentTeams e5b4cc001 的 shared/lib/run_progress.py 第 7–14 行对预览做字节截断，兼容读取 preview、truncated，不推断新版必发这些字段。
- Codex Harness d8e658f 的 src/agentteams_codex/tool_progress.py 第 7–12、46–104 行可用同一 tool_call_id 编辑旧事件或另发回执。bridge.py 第 545–552 行审批提示回复启动事件，第 675–682、965、996、1355 行涉及运行及终态。同一房间内按完整发送者、run_id 和线程聚合。独立回执更新最早显示该调用的折叠行，保留中间用户回复、提问和审批的位置。执行状态同步到同轮各折叠行，控制事件定位到最后一行。
- 仅在 Matrix 校验后的编辑上，给前后版本均为 1、同轮同调用的成功或失败块补齐显示耗时。终稿的有效起止时间优先，其次为原块的有效起止时间。仅原块处在 running 或 pending 且编辑晚于原事件时才以两次事件时间估算，标「约」。派生时间按终稿块序号隔离，避免同一调用的估值覆盖精确计时。原始 content、blocks、网络读写格式和公开 API 不变。ATCore 继续只依赖 Foundation。

## F42 文件原件与访问失败

- AgentTeams ea92bf80d 的 agentteams-controller/internal/server/human_files_handler.go 第 400–418 行对无匹配团队或路径权限的请求可返回 404，部分操作显式返回 403。第 802–814 行通过 ServeContent 处理 Range、206、416 和 Content-Range。Dashboard 96881f2 的 src/lib/human-files-api.ts 第 155–161 行将 404 显示为不存在或不可见，第 339、499–501 行提供续传。团队文件的 src/app/api/agentteams/collaboration-files/route.ts 第 36、95–122 行也使用 404 隐藏受限团队和敏感对象。
- ATCore 的 APIClient.localFile 发起完整 GET，未发送 Range。仅 HTTP 200 进入原件临时目录，206 片段和 204 无内容响应按原有 APIError.http 返回，避免将片段当成原件分享或保存。重试重新下载整个文件，未实现断点续传。源文件可以是零字节，判断依据是 HTTP 状态而非文件大小。无新增请求参数、公开类型、UIKit 依赖或服务端改动。Matrix 仍然只在 404 时回退旧媒体路径。
- iOS 将 403 与 404 区分，403 可返回上一页，404 不推断对象是否存在。团队文件 401 提示重新验证 Dashboard。读取操作验证成功后重试，写入需要再次选择团队并确认，避免重复共享。

## F37 节点事件及 Trace 范围

- 核对 AgentTeams ea92bf80d 的 agentteams-controller/internal/server/http.go 第 383、588 行，task_tracing.go 第 255–308、311–369、404–435、470–531 行。独立主任务和项目内的 main 任务使用 GET /api/v1/tasks/{id}/traces。项目工作流中的非主任务使用 GET /api/v1/projects/{project}/tasks/{task}/traces。两者携带已有团队参数，不跨项目或团队重试。任务、团队、项目和步骤所属 Trace 在展示前检查。
- Controller 对查询后端设置 90 秒超时。Dashboard 89eda67 的 src/app/api/agentteams/traces/tasks/[taskId]/route.ts 也采用 90000 ms。包内 APIClient.taskTraces 为该次查询单独使用 90 秒请求、95 秒资源上限，保留拒绝重定向策略，完成后关闭该会话。其他请求仍为 45 秒和 60 秒。observability_config.go 第 327–344 行表明配置记录缺失时返回 configure observability using the Controller API，由 writeTaskTraces 映射到 503。
- task_meta_commit.go 第 292–315 行按任务和团队读取元信息。新增包内 taskMetadata 和 nodeHistory，校验返回的任务、团队、项目和节点 main_task_id，兼容旧版缺省字段。节点 ID 去重后最多并发 4 个请求。Dashboard 的 task-event-timeline.tsx 并发读取节点，404 不计为网络错误。iOS 在事件页提示未读到记录的节点数，不据此推断未授权或文件不存在，只重新查询尚无结果的节点。
- Dashboard 的 src/lib/task-tracing.ts 与 tracing-types.ts 对同一 Trace 内的 observation 去重，仅 GENERATION 计入模型用量，usageDetails 分字段优先于 usage，total 优先于输入输出合计。iOS 保留真实 0 与部分上报的区别，工具调用不累加 Token。Controller 标记的 HTTP 失败、嵌套元数据、内容截断均在详情中区分。以上改动不增加公开模型，不更改服务器，ATCore 仅用 Foundation。

## F09、F12、F23、F24 提及、引用和定向补充

- 对照 Dashboard 89eda67 的 src/components/dashboard/sections/chat 下 ChatRoom.tsx 383–405、545–575，chat-composer.tsx 152–166、192–203、349–363，room-replies.ts 4–7，hooks/useOutboundMessages.ts 160–193。仅展示已加入房间的其他成员，按完整 Matrix ID 区分同名账号。普通回复保留 m.in_reply_to，并将仍在房间的非本人原作者加入 m.mentions.user_ids。显式提及或回复存在时不额外指定团队 Leader。附件和排队使用同一正文和结构化收件人。
- AgentTeams ea92bf80d 的 plugins/agentteams-matrix/core/mentions.py 32–50、plugins/teamharness/mcp/room/mention.py 27–30、249 以及 Codex Harness d8e658f 的 src/agentteams_codex/managed_matrix.py 395、bridge.py 1350 均涉及完整 Matrix 身份。iOS 直连 Matrix，正文采用 @短名，冲突时用全 ID，通知使用完整 ID，不生成 Dashboard 的 matrix.to 富文本链接。编辑的 m.new_content 保留当前收件人，外层只列新增账号。请求前检查两层成员资格。
- Dashboard src/lib/group-execution.ts 57–65、75–96 及 src/app/api/matrix/rooms/[roomId]/send/route.ts 84、125。只有全部选中对象各自具备运行中的 group_steer 权限，且附件匹配媒体能力时才提交多目标 com.agentteams.group_control。targets 逐项携带 agent_id 和 run_id。停止始终仅指定一个目标。混合能力下走普通消息。多目标请求通过拦截 URLRequest 验证，未向真实执行发送控制指令。
- ATCore 仅增加包内 ChatRoom.wasRedacted，用已收到的撤回和空消息内容区分撤回与未加载。未变更公开模型、接口路径、服务端或其他平台依赖。

## F10 房间检索与编辑定位

- Dashboard 89eda67 的 src/components/dashboard/sections/chat/room-search-bar.tsx 与 src/lib/matrix-search.ts 展示关键词片段，服务端不可用时搜索已加载消息。src/app/api/matrix/search/route.ts 使用代理 GET 并拼接 filter。iOS 直连本机 Matrix，采用 Tuwunel f60e115 的 src/api/client/search.rs 第 50–93、144–196 行和 src/main/tests/search_pagination.rs 第 70–117 行对应的 POST /_matrix/client/v3/search。Ruma 0.22.1 的 src/search/search_events.rs 第 25–41 行也明确了 v3 路径和 next_batch 查询参数。两套响应结构不同，不修改 Dashboard 或任何共享协议。
- ATCore 包内 APIClient.searchMessages 请求体使用 search_categories.room_events 的 search_term、order_by 和 filter，限定一个房间及 m.room.message。分页令牌原样编码，拒绝跨房间、无房间、无身份、状态事件和无效事件。搜索命中与本地消息在副本合并，缺原件时按房间和事件取回并校验完整发送者。历史中的 m.replace 可能已折叠，参见 src/api/client/message.rs 第 564–629 行。跳转采用原事件 ID，不能把搜索命中的旧编辑当作新气泡插到实时会话。
- Tuwunel src/service/rooms/timeline/append.rs 第 432–439、581–600 行索引普通消息正文，未覆盖群聊补充。本机 1853 搜索在完整翻页后少一条 com.agentteams.group_control。包内 searchSupplements 复用 GET /_matrix/client/v3/rooms/{roomId}/messages 的 dir=b、from、limit 和 filter.types，依据 src/api/client/message.rs 第 214–268、645–655 行。按 Dashboard src/lib/group-execution.ts 仅展示本房间 action=steer 的正文。分开维护两个游标，补查结果仅在打开的搜索界面内复用，不提交控制事件。两个包内方法不改变公开接口或模型，不引入 UIKit。

## F08、F11、F23 消息阅读状态和群聊补充

- 对照 agentteams-dashboard origin/main 89eda67 的 src/lib/message-read-status.ts、src/components/dashboard/sections/chat/message-read-status.tsx 和 src/app/api/matrix/rooms/[roomId]/send/route.ts 第 84–111 行。发送人不计入读者，一人显示已读或未读，多人分别统计。优先使用 m.mentions，旧消息的连续前置 @ 仅在每项都能唯一匹配时用于缩小范围。按完整 Matrix ID 去重。
- AgentTeams 74de68f38 的 shared/lib/agentteams_receipts.py 以 com.agentteams.session_receipt 关联具体消息，received 只表示送达。shared/lib/group_matrix.py 的 _ack 和 main-dev-worker-dev-team-tester 镜像内 /opt/agentteams/scripts/lib/group_matrix.py 第 137–143 行、/opt/agentteams/codex/src/agentteams_codex/bridge.py 第 687–699 行确认群聊补充另用 com.agentteams.group_control_ack。只接受 v1 accepted 且 request_event_id 指向当前补充、发送者和 run_id 匹配同一目标的回执。不能据此将其他消息、其他成员或整间房标为已读。
- ATCore 新增包内 MessageReader、ChatRoom.readers 和 ingestRoomState。按目标事件索引，可先收到回执再加载原文。撤回或同步断档后丢弃无效证据。保留原有公开 receipts、receivedBy 及方法签名，界面改用新判定。真人仅采用临时事件中的 m.read，区分话题和主时间线，编辑需要指向本次编辑。没有快照的历史消息只展示明确的会话回执、匹配的群聊接受事件或已知真人指向该版本的精确标记。未识别的 Agent 不推测未读人数。无 UIKit 依赖。
- iOS 复用现有可选字段 com.agentteams.read_audience，version 为 1，members 各含 user_id、display_name 和 kind。身份来源为助手列表、当前用户及 Controller 的 TeamAdminSpec 和 TeamMemberSpec.matrixUserId，见 agentteams-controller/api/v1beta1/types.go 第 591–598 行，其他身份填 member。仅普通发送和补充携带，编辑与停止跳过。Dashboard 在发送前查询 joined_members，iOS 采用打开会话时 GET /_matrix/client/v3/rooms/{roomId}/state 的加入名单并持续应用 /sync，避免发送前另一次往返。只有懒加载数据、自己不在名单或 limited 断档后未重新取得完整状态时省略。成员变化还未同步时快照可能与服务器短时不一致。未修改 Matrix 路径、事务 ID、控制目标或服务端。

## F09、F24、F42、F44 历史文件引用与身份恢复

- 对照 Dashboard origin/main 89eda67 的 src/lib/file-refs.ts 第 65–104 行和 src/lib/a2ui/normalize.ts 第 210 行。ATCore 新增包内 TeamFile.references(in:teams:)。优先解析 com.agentteams.file_refs 的 refs 或裸数组。字段缺失才按正文末尾的精确模板恢复历史团队文件。JSON 字符串解码后复用原有团队 ID、目录根、路径段和文件名校验，最多 20 个。所有行重新生成的 UTF-8 字节必须与整个后缀匹配。旧消息缺少文件大小时，下载完成后按临时文件实际大小判断是否可预览。
- iOS 文件能力限于个人和授权团队。Worker 工作区、无来源、结构字段无效或文本不完全匹配时不从正文推断下载目标，保留原文。引用预览只折叠可验证的后缀，没有配文时显示文件名。未改发送体、Matrix 事务、工作区目录约定和 ATCore 的公开接口，无 UIKit 依赖。
- 原先入队时验证引用，出队前只检查提及对象。现在普通发送和群聊控制都用当前可见团队重新解析并核对整个引用载荷。团队消失或目录变化时保留失败项，不重发为纯文本。校验基于客户端最近取得的团队列表，服务端权限仍由协作文件接口判定。
- Dashboard 的 src/app/api/agentteams/collaboration-files/route.ts 第 133 行对缺失 actor 返回 401。团队文件接口的 401 只提示重新验证 Dashboard，保持 Matrix 会话和输入草稿，403 仍按无权限处理。预览前重新核对团队与根目录，登录恢复后重读目录，不重放写操作。

### 历史执行与节点事件

- Controller 74de68f38 的 internal/server/task_replacement.go 第 17–27、64–97、123–187 行在主任务 task_attempts 按旧 task_id 存档，替换节点通过 revision_of 关联，多个新节点可以共享一个旧执行。task_review.go 第 187–217 行将拒绝的结果区分为 blocked 和 revision。Dashboard 89eda67 的 src/components/dashboard/sections/task-event-timeline.tsx 提供当前节点的时间排序和返工语义。iOS 在原有时间线上补读可追溯的旧执行。
- ATCore 增加包内 TaskAttempt，nodeHistory 增加默认空数组参数。继续使用 GET /api/v1/tasks/{id}/meta 和 files 的团队作用域。只从当前计划回溯，过滤当前 ID、非法路径、循环、孤立项与重复分支。合并前复核主任务、团队、项目、执行人、状态、提交和验收 ID。校验失败的记录不混入时间线，可单独重试。未改公共模型、进度、拓扑、服务端或共享写入约定，无 UIKit 依赖。

### F38、F39 产物预览定位执行节点

- 对照 docs/integration.md 的任务复合主键、Dashboard 89eda67 的 task-detail-page.tsx 中 selectedNode 按 runId 选取的行为。Controller 74de68f38 的 internal/server/task_resource.go 第 23–33、91–102、166–188 行，GET /api/v1/tasks/{id} 的 task.id、team、projectId 对应任务、团队和项目。nodes[].id 表示计划步骤，nodes[].taskId 表示具体执行。替换前后可共用步骤，不能按步骤或文件名定位。
- ATCore 的 TaskSnapshot.Detail 增加私有可选 projectId 和包内 matches。任务 ID 必须相同，返回团队和项目时必须与当前选择一致。旧响应可缺少团队或项目。保持已有公开接口、团队查询参数和文件下载契约，未增加 UIKit 依赖。
- iOS 的产物目录按团队、项目与任务组成的看板 ID 重新确认可见范围。主任务文件进入概要，节点文件在最新快照中仅匹配唯一的执行 ID。离开计划的节点显示原地提示。未知归属和普通附件维持预览，不推断任务。

### F37 任务 Trace 的执行与用量

- Controller 74de68f38 的 agentteams-controller/internal/server/task_tracing.go 第 225–308、312–369、389–531 行。主任务路由包含所属执行，服务端会读取已被替换节点的元信息核对归属。项目路由的 includeRelated=true 会沿依赖关系扩展到其他任务。沿用原查询范围和团队参数，未开启额外关联，未访问独立的追踪后端。原始 task_id、team_id 和 project_id 仍要匹配。响应有非空 tasks 清单时，带所属任务的 Trace 必须在清单内。缺 observations 或 null 保留为无步骤，非数组的异常内容不作成功展示。
- Controller 后端上下文限时 90 秒。首次 URLProtocol 测试中，仅改 URLSession 配置时拦截到的 URLRequest 超时为 60 秒。现只对 taskTraces 的 GET 显式指定 100 秒，资源上限 120 秒。未实测生产慢请求的总时长。其他请求未改，公开接口和 NoRedirect 策略不变。ATCore 无 UIKit 依赖。
- Dashboard 89eda67 的 src/lib/task-tracing.ts 第 14–56 行、tracing-types.ts 第 56–90 行、task-trace-panel.tsx 的 Agent 选择和步骤详情。按 Agent 和 agentteams.run.id 聚合，同名运行在不同 Agent 下分开。起点取 Trace 时间和最早步骤，终点取最后已记录时间，不累加重叠耗时。只认 GENERATION 的正整数或零用量，分字段优先 usageDetails 再 usage，总量优先 total。部分值、全无上报和真实 0 区分。TOOL 或 gen_ai.operation.name=execute_tool 才计为工具，取消与 HTTP 失败分列状态。
- Codex Harness d8e658f 的 src/agentteams_codex/native_telemetry.py 第 10–33 行记录 worker、run、任务与主任务标识。AgentTeams shared/lib/telemetry/at_telemetry.py 第 116–131 行提供 execute_tool 映射。直接属性和 metadata.attributes 均保留兼容。未从普通聊天消息反推 Trace 或模型用量。

### F16、F22–F25 恢复已发出的停止请求

- Dashboard 89eda67 的 src/lib/direct-execution.ts、group-execution.ts 与 docs/chat-message-queue.md。私聊从 m.room.message 的 com.agentteams.control 读 action、agent_id 和 run_id。群聊从 com.agentteams.group_control 的 version 1 与唯一 targets 项读取。保持排队只存内存，停止请求和停止回执均不触发自动出队。
- AgentTeams 74de68f38 的 shared/lib/runtime_control.py 第 12–43 行和 shared/lib/group_matrix.py 第 98–118、189–196 行。群控回执 com.agentteams.group_control_ack 通过 request_event_id、run_id、发送人绑定请求。仅匹配原目标的 rejected 才解除该条请求造成的等待，不将拒绝记为已读。Codex Harness d8e658f 的 src/agentteams_codex/bridge.py 第 675–681、986–1002 行与 managed_matrix.py 第 338–343、400 行，停止请求与执行结束分开。界面仅由执行通知确认已停止。
- ATCore 保留公开 groupControl 接口及原请求格式，包内 sendGroupControl 返回 Matrix 的 event_id，用于 HTTP 先于同步时关联拒绝。ChatRoom 从当前已加载的本人事件恢复等待，排除其他房间、其他发送人、非当前执行、编辑和撤回。同步缺页且尚未加载到原请求时不推断停止。没有新增持久化记录，未引入 UIKit。

### F11、F23 群聊补充的逐目标回执

- Dashboard 89eda67 的 src/lib/group-execution.ts、src/lib/message-read-status.ts 第 37–42、79–96 行和 src/app/api/matrix/rooms/[roomId]/send/route.ts 第 38–48 行。补充是 com.agentteams.group_control v1 的 steer。接受需要 Agent 发送的 com.agentteams.group_control_ack 指向请求事件和目标运行。accepted 可以作为该 Agent 的已读依据。普通 session_receipt、m.read 和其他目标的回执不能证明已接受。
- AgentTeams 74de68f38 的 shared/lib/runtime_control.py 第 12–43 行检查目标唯一、正文和运行 ID 非空。shared/lib/group_matrix.py 第 109–116、192–196 行有 accepted、rejected 和 run_ended。逐项核对本机 main-dev-worker-dev-team-tester 使用的 agentteams-harness-codex local-20261213011012。/opt/agentteams/codex/src/agentteams_codex/bridge.py 第 687–699、1401–1417、1706–1715 行，确认会话已记入后才接受，还可能收到 run_ending、native_control_rejected。/opt/agentteams/scripts/lib/group_matrix.py 第 23–26、133–143、159–203 行表明部分请求可能由服务端恢复排队，不一定立即回执。仅据实际回执显示，未知原因不推断，未回执不自动重投。停止使用同一事件类型，但 action 不同。
- ATCore 包内增加 SupplementReceipt，结果按原 targets 顺序返回。接受和拒绝均关联房间、请求事件、完整 Matrix 账号及运行。拒绝索引改按请求事件分组，保持停止控制原判断，显式丢弃撤回回执。未改发送载荷、公开模型、同步过滤器或请求路径，不含 UIKit。直接控制不推测群控结果。

### F30 发送前的本地预览

- 对照 Dashboard 89eda67 的 src/components/dashboard/sections/chat/draft-attachment.tsx，图片、文本及 PDF、PowerPoint 缩略图由本地文件生成。文本摘要读取最多 4096 字节。iOS 沿用单附件输入，原有上传和发送时机不变。
- ATCore 的 FileDownload 新增包内初始化方法 init(previewing:name:)，接收 Data 和安全文件名，沿用下载文件的随机目录及释放清理。原有 localFile、Matrix、Controller、Dashboard 接口、消息载荷和公开模型均不变。ATCore 仅使用 Foundation，Quick Look 缩略图与预览界面仅在 ATUI 的 iOS 分支使用。

### F03、F08、F12、F22–F28、F30 房间发言权限

- Dashboard 89eda67 的 src/components/dashboard/sections/home-assistant-composer.tsx 按完整 Matrix ID 和 m.room.power_levels 计算发言门槛，兼容旧房间的整数字符串。src/lib/group-execution.ts 及 AgentTeams 74de68f38 的 shared/lib/runtime_control.py、shared/lib/group_matrix.py 确认群聊控制事件、目标和能力。Matrix 发言权限与执行控制人、run 和能力是独立条件。
- ChatRoom 保留公开 canPostMessage(user:)，在包内增加 canSendEvent(_:user:) 和 accessRevision。沿用 users / users_default 与 events / events_default，分别检查 m.room.message、com.agentteams.group_control、m.room.redaction。只给本人消息提供撤回，服务端仍做最终鉴权。成员资格或权限发生变化时，iOS 放弃并重取一次并发返回的旧 /state，持续冲突时提示重试。
- ATCore 只依赖 Foundation。未增加服务端接口、修改事件载荷或改变公共初始化方法。accessRevision 只在内存中使用，无跨客户端同步字段。以前已开始的媒体上传可能在权限收回后完成，提交房间事件前会重新检查权限。

### F36、F38、F39 节点文件目录与作用域

- 对照 agentteams-dashboard 89eda67 的 src/components/dashboard/sections/task-detail-page.tsx 和 task-node-artifacts.tsx。选中节点默认查看子任务概要。文件范围可选当前任务、当前计划中的执行或全部节点。按执行 ID 查询，保留同名文件的来源、artifactId 和 version，排除 kind 为 input 的记录。仅当节点为 pending 且目录返回 404 时显示空目录。
- 对照 AgentTeams e5b4cc001 的 agentteams-controller/internal/server/task_files.go，GetTaskFiles 在 GET /api/v1/tasks/{id}/files?team={team} 返回 taskId、files；下载仍使用原先的 artifactId 或 name 及 version。iOS 复用 APIClient.detail，不增加协议字段。上层概览仍使用快照和目录合并，节点页独立读取实际目录，避免仅依赖最终交付清单漏掉中间文件。
- ATCore 的 ArtifactList 增加包内可选 taskId，APIClient 增加包内 nodeOutputs，原公开接口不变。旧响应省略 taskId 时沿用请求 ID，目录或文件明确属于其他执行时拒绝整个目录。任务概览和全局产物的 outputFiles、历史执行目录同样不展示 input。仅依赖 Foundation。新旧版本和失败路径均有契约测试。

### F09、F11、F32、F48 主动提醒引用与已读回执

- 对照 Dashboard 89eda67 的 src/app/api/matrix/rooms/[roomId]/send/route.ts 第 54–81 行与 src/hooks/use-matrix.ts 第 861–876 行。AgentTeams e5b4cc001 的 agentteams-controller/internal/server/assistant_delivery.go 第 91–98 行写入 org.agentteams.assistant_reminder。shared/lib/qwenpaw_matrix_sync.py 第 125–168 行、shared/lib/worker_matrix_raw.py 第 47–77 行读取消息正文。只发 m.in_reply_to 时，仅消费 body 的运行时会缺少被引用的提醒内容。
- ATCore 新增包内 APIClient.reminderPrefix、MatrixEvent.reminderPrefix 和 explicitReply，保留原公开接口。显式文字引用本人收到的提醒时，以登录获得的完整 Matrix 用户 ID 核对 recipient，使用同一会话 GET /_matrix/client/v3/rooms/{roomId}/event/{eventId}，超时 3.5 秒。核对房间、事件、发送者、requestId、撤回状态及本地摘录。验证通过才在 body 前逐行引用原文，最多 12000 个 UTF-16 单元，避免切断代理对。核验不可用时保留正常的 m.in_reply_to 和用户输入。普通回复、话题自动回退、编辑、问答和附件不请求提醒正文。权限或补充目标变化会中止本次提交。
- ChatMessage 在存在显式回复关系时去掉 Matrix 纯文本引用前缀，原始事件和 content 仍保留，避免与原消息卡片重复显示。ATUI 的 markRead 向界面传递写入错误，重试仍用既有 read_markers 与 receipt 逻辑。未新增服务端接口、字段或平台专用 ATCore 依赖。

### F07、F10、F19 · 跨页定位与执行摘要

- 对照 Dashboard 89eda67 的 src/components/dashboard/sections/chat/room-search-bar.tsx 第 109–170、261–265 行，保留已加载结果、服务端搜索、命中列表和跳到原会话的语义。iOS 适配软键盘下的可见高度。
- 搜索及群聊补充继续使用原接口。向前补历史沿用 GET /_matrix/client/v3/rooms/{roomId}/messages，每次 dir=b、limit=50，以 from 串联返回的 end。定位指定事件时连续请求到命中页，再合并到当时的房间。普通向前翻页仍只请求单页。未修改服务端游标、事件结构、已读标记或通知计数。搜索结果本身不改历史。
- ATCore 增加包内 ChatRoom.prepend(_:end:from:) 用于一次接收多页事件，原公开 prepend(_:from:) 签名与行为保留。合并前校验起始游标，过滤历史状态事件，编辑与撤回仍由既有 ingest 处理。iOS 侧处理游标循环与失败重试。账号、访问权限、加密状态及同步游标变化时阻止陈旧写入。ATCore 无新平台依赖。
- 自动展开仅匹配已有 thinking 块中可显示的 content 或 text，使用消息原始事件 ID 与块序号标识，不搜索其他内部数据。审批与工具调用沿用折叠状态及权限规则，不触发工具执行。

### F07、F15、F49 · 输入时复用会话分组

- ATCore 的 ChatRoom.messageRevision 仅包内可见。每批事件更新并生成消息数组时附带一个本地 UUID。同一房间的两个副本可能分别接收历史和增量消息，因此用独立标记区分。直接修改 events 会同时清除消息数组和标记。已读位置、未读数或成员名变化不改变消息内容。
- ATUI 在当前聊天页内按消息版本、完整 Agent ID 集合和话题 ID 复用最近一次 conversation 结果。缺少标记时直接读取，不复用旧值。标记不入库，不发往服务端。公开 Swift 签名、Matrix 载荷、Controller 和 Harness 接口均未改变，ATCore 继续只依赖 Foundation 等跨平台能力。

### F14–F19 完成通知与正文

- 本机平台助手 13:34 和 14:45 的 com.agentteams.execution 完成通知通过 message_id 指向同账号的最终 m.text，run_id 对应正文的 org.agentteams.run_id 或房间限定的 Codex run。Dashboard 89eda67 的 src/lib/chat-ir/assemble.ts 在 projectTurn 中合并同轮输出、步骤和来源事件。
- ATCore 仅调整 ChatRoom.conversation 展示分组。已有过程仍优先接收回执。无过程时仅合并同发送者、同话题、同执行且明确指向已加载非流式正文的 completed，保留 eventIDs。缺正文、失败、停止、跨账号均不按此规则隐藏。原始 messages、控制请求、公开签名与依赖未改。

### F17、F18 · 消息和产物工具回执

- AgentTeams e5b4cc001 的 plugins/teamharness/mcp/artifact/publish.py 以 published 生成 ok 并返回 artifact.eventId、filename。message_tool.py 在 dryRun 时可返回 ok 而没有发消息，真实 Matrix 发送需要 messageId。common/task_cli.py 定义 files_list、files_read、files_get 的 taskId 参数。本机历史中同任务回执分别有 files 数组、name、name 和 localPath。只取公开文件名，摘要不使用工作区路径。
- ATCore 的 RunProcess.Step 新增包内只读 harnessReceipt，共用已有 MCP 解析。保留 taskReceipt 的原有作用范围。teamharness.message、teamharness.artifact 及其 mcp__teamharness__ 写法收到 ok 为 false 时，failed 和 failureReason 反映实际失败。第三方工具不解释此字段。未改变公开签名、请求或协议字段，未添加 UI 依赖。

### F26–F28 · 跨端答复的 Matrix 关联

- Dashboard 96881f2 的 ChatRoom.tsx 和 hooks/useOutboundMessages.ts 用 m.reference 指向提问或审批卡。src/lib/hitl-inbox.ts 的 relatedEventIdOf 优先取 m.in_reply_to，接受 m.reference，排除单独的 m.thread。当前本机 Codex Harness 镜像 cac8f6dec9b6 的 bridge.py 通过 com.agentteams.answer 处理决定和提问，执行结果由 Agent 回执确认。
- ATCore 的 ChatMessage.submittedAnswer 增加 m.reference 读取，限于同账号对原卡的结构化答复，保留已有请求、Agent 和上下文校验。普通消息的 replyID、引用展示、发出格式和公开接口不变。共用该代码的 macOS 读端也可识别此类答复。没有新增依赖。

### F14、F15 · Codex 分段正文

- main-dev 的 Codex Harness 镜像 cac8f6dec9b6 在 tool_progress.py 第 141–155、265–272 行标出 answer_preview 和 answer_segment。client.py 的 final_answer 以换行连接各段。本机 Dashboard 镜像 4c1d87324696 的 src/lib/chat-ir/assemble.ts 第 266–279、314–320、838–844 行按补充事件分组，在 Matrix 编辑归并后连接明确标记的正文段。
- ATCore 只在展示层合并同发送人、运行、话题和补充目标的流式单文本块。正文和文本块同步更新，保留分段原事件与生效编辑的定位标识。同话题的持久终稿收起该轮各次补充的预览。原始消息、公开签名、收发格式和依赖未变。macOS 若复用 timeline 或 conversation，可直接读取合并后的预览。自行处理分段的客户端应继续以原始 messages 为输入。

### F07 · 消息缓存与 Matrix 分页

- ATCore 的 ChatRoom 新增包内 historyCursors，记录 Matrix 下发的历史页游标与该页消息的关联。historyExhausted 从文件内可见改为包内可见。遇到 limited 同步缺口时丢弃旧游标。公开签名、线上的请求参数和模型解码均不变，ATCore 不依赖 UIKit 或磁盘缓存。
- iOS 保留单条前台账号级 /sync。重新启动后只为本次同步中已加入、允许访问、未加密且时间线连续的房间合并本地历史。服务端事件优先。历史窗口截断时从覆盖边界的 Matrix 游标按房间向前分页，按事件 ID 去重。
- 本地 Tuwunel f60e115 的 src/api/client/sync/v3/sync_events.rs 在加入、邀请和敲门房间列表排除已归档任务房间。src/service/rooms/state_accessor/archive.rs 以任务房间类型和归档标记共同判定。归档列表和只读历史仍按需请求。
