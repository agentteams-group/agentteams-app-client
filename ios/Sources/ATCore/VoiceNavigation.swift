import Foundation

package struct VoiceNavigationAction: Decodable, Equatable {
    package enum Kind: String, Decodable {
        case openTaskBoard = "open_task_board"
        case openTask = "open_task"
        case openAssistant = "open_assistant"
        case openArtifacts = "open_artifacts"
        case openTaskArtifacts = "open_task_artifacts"
        case openPage = "open_page"
        case openTeam = "open_team"
        case openTeamChat = "open_team_chat"
        case openTaskView = "open_task_view"
        case openSubtask = "open_subtask"
        case previewFile = "preview_file"
        case openTeamFiles = "open_team_files"
        case openRoom = "open_room"
        case openTaskChat = "open_task_chat"
        case openTaskSource = "open_task_source"
        case filterTasks = "filter_tasks"
        case searchRoom = "search_room"
        case searchTeamFiles = "search_team_files"
        case search
        case clarifyTask = "clarify_task"
        case clarifyAssistant = "clarify_assistant"
        case unsupported
        case unrecognized

        package init(from decoder: Decoder) throws {
            let action = try decoder.singleValueContainer().decode(String.self)
            self = Self(rawValue:action) ?? .unrecognized
        }
    }

    package let action: Kind
    package var target: String? = nil
    package var scope: String? = nil

    package init(action: Kind, target: String? = nil, scope: String? = nil) {
        self.action = action
        self.target = target
        self.scope = scope
    }

    package static func local(_ text: String) -> Self? {
        switch normalized(text) {
        case "打开agentteams助手", "agentteams助手":
            return Self(action:.openAssistant,target:"AgentTeams 助手")
        case "任务首页", "打开任务首页", "任务看板", "打开任务看板", "查看任务列表", "opentaskboard":
            return Self(action:.openTaskBoard)
        case "产物", "打开产物", "打开产物页面", "跳转到产物界面", "查看产物", "看一下产物", "我的产物", "打开我的产物", "openartifacts":
            return Self(action:.openArtifacts)
        case "助手首页", "打开助手首页", "回到助手首页": return page(.assistants)
        case "我的团队", "打开我的团队", "团队列表", "打开团队列表": return page(.teams)
        case "工作台", "打开工作台", "返回工作台": return page(.workbench)
        case "我的文件", "打开我的文件", "个人文件", "打开个人文件": return page(.files)
        case "账号与连接", "打开账号与连接": return page(.account)
        case "我的待办", "打开我的待办", "待处理与提醒", "查看待办": return page(.inbox)
        case "待审批", "打开待审批", "查看待审批": return page(.approvals)
        case "提醒", "查看提醒", "打开我的提醒": return page(.reminders)
        case "谁了我", "谁提到了我", "查看提到我的消息": return page(.mentions)
        case "已归档任务", "查看已归档任务", "打开归档任务", "已归档任务房间": return page(.archivedTasks)
        case "查看未读消息", "哪些会话还有未读", "未读会话": return page(.unread)
        case "有哪些问题等我回答", "查看待回答": return page(.questions)
        case "哪些审批快过期", "哪些审批马上过期": return page(.expiring)
        case "找刚才没发出去的消息", "查看发送失败的消息": return page(.failedMessages)
        case "看看进行中的任务", "进行中的任务": return Self(action:.filterTasks,scope:"active")
        case "哪些任务卡住了", "查看受阻任务": return Self(action:.filterTasks,scope:"blocked")
        case "哪些任务待验收", "查看待验收任务": return Self(action:.filterTasks,scope:"review")
        case "查看会话成员", "查看本群成员": return page(.chatContext)
        case "查看会话照片", "打开会话相册": return page(.chatFiles)
        case "查看会话活动", "查看线程回复", "查看消息已读状态", "查看待发送消息":
            return Self(action:.openRoom)
        case "会话任务", "查看会话任务", "查看这个会话的任务": return page(.chatTasks)
        case "会话文件", "查看会话文件", "查看这个会话的文件": return page(.chatFiles)
        case "会话上下文", "打开会话上下文": return page(.chatContext)
        default: return nil
        }
    }

    private static func page(_ page: VoiceNavigationPage) -> Self {
        Self(action:.openPage,target:page.rawValue)
    }

    package static func matches<T>(_ target: String, in values: [T], names: (T) -> [String]) -> [T] {
        let query = normalized(target)
        guard !query.isEmpty else { return [] }
        let candidates = values.map { ($0,names($0).map(normalized)) }
        let exact = candidates.filter { $0.1.contains(query) }
        if !exact.isEmpty { return exact.map(\.0) }
        return candidates.filter { $0.1.contains { $0.contains(query) } }.map(\.0)
    }

    private static func normalized(_ text: String) -> String {
        text.folding(options:[.caseInsensitive,.diacriticInsensitive,.widthInsensitive],locale:.current)
            .filter { $0.isLetter || $0.isNumber }
    }
}

package enum VoiceNavigationPage: String {
    case assistants, teams, workbench, files, account, inbox, approvals, reminders, mentions
    case questions, expiring, unread
    case failedMessages = "failed_messages"
    case taskBoard = "task_board"
    case archivedTasks = "archived_tasks"
    case chatTasks = "chat_tasks"
    case chatFiles = "chat_files"
    case chatContext = "chat_context"
}

package enum VoiceSearchScope: String {
    case tasks, files
    case currentChat = "current_chat"
}

extension APIClient {
    package func resolveNavigation(_ command: String, session: AccountSession, page: String,
                                   hasCurrentTask: Bool) async throws -> VoiceNavigationAction {
        if let local = VoiceNavigationAction.local(command) { return local }
        return try await request(VoiceNavigationAction.self, server: session.controller,
            path: ["api", "v1", "navigation", "resolve"], token: session.accessToken, method: "POST",
            body: ["text": .string(command), "page": .string(page), "hasCurrentTask": .bool(hasCurrentTask)])
    }
}
