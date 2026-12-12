# iOS 使用的共享协议

## 第一阶段

ATCore 只使用 Foundation。保留旧的公开方法、模型和项目工作流。新增字段按可选解码或给默认值，未修改服务器协议。

- Controller 的 GET /api/v1/teams、/api/v1/tasks 分别补充团队与主任务索引。来源为 Dashboard 89eda6740e 的 team-access.ts、room-builders.ts、use-projects.ts 及 AgentTeams e5b4cc 的 agentteams-controller/internal/server/http.go。本机项目列表为空，任务索引有 20 条，包含 main 与 execution。按团队、项目、任务去重，独立主任务无需项目。
- Matrix 事件保留原 ID 和最新版本 ID，支持 m.replace、m.new_content、m.receipt、m.fully_read、邀请来源以及 com.agentteams.session_receipt 的 received/read。撤回使用 PUT /_matrix/client/v3/rooms/{room}/redact/{event}/{txn}。参考 Dashboard 的 use-matrix.ts 和 message-read-status.ts。回执显示当前为至少一人已读，未细分群聊阅读成员。
- 没有改变 macOS 调用方或数据文件。权限缺失不猜测平台助手或团队助手房间。
