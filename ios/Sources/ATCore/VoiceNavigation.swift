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
        let key = normalized(text)
        if let action = fixed(key) { return action }
        guard let target = spokenTarget(key) else { return nil }
        if let action = fixed("打开" + target) ?? fixed(target) { return action }
        if ["会话文件","当前会话文件","本会话文件","这个会话的文件"].contains(target) { return page(.chatFiles) }
        if ["会话任务","当前会话任务","本会话任务","这个会话的任务"].contains(target) { return page(.chatTasks) }
        return nil
    }

    private static func spokenTarget(_ text: String) -> String? {
        var key = text
        for prefix in ["麻烦你","麻烦","请你","请"] where key.hasPrefix(prefix) {
            key.removeFirst(prefix.count)
            break
        }
        if key.hasPrefix("帮我") { key.removeFirst(2) }
        guard let verb = ["打开","进入","进一下","跳转到","切换到","查看","去看","看看","进"].first(where:{ key.hasPrefix($0) }) else { return nil }
        key.removeFirst(verb.count)
        if key.hasPrefix("一下") { key.removeFirst(2) }
        if key.hasSuffix("吧") { key.removeLast() }
        return key.isEmpty ? nil : key
    }

    // Only bypass the classifier for an explicit, read-only destination
    // that is present in this account's current index.
    package static func quickNavigation(_ text:String, tasks:[BoardTask], assistants:[String]) -> Self? {
        quickNavigation(text, titles:tasks.map(\.title), assistants:assistants)
    }

    package static func quickNavigation(_ text:String, titles:[String], assistants:[String]) -> Self? {
        if let action = local(text) { return action }
        guard var name = spokenTarget(normalized(text)), name.count <= 48 else { return nil }
        if name.hasSuffix("助手"), assistants.contains(where:{ normalized($0) == name }) {
            return Self(action:.openAssistant,target:name)
        }
        guard let suffix = ["的任务详情","任务详情","的任务","任务"].first(where:{ name.hasSuffix($0) }) else { return nil }
        name.removeLast(suffix.count)
        guard name.count >= 2, !["当前","这个","上一个","最近","今天","昨天","所有","全部","我的","正在进行","未完成","已完成"].contains(name),
              !taskMatches(name,in:titles,title:{ $0 }).isEmpty else { return nil }
        return Self(action:.openTask,target:name)
    }

    private static func fixed(_ key:String) -> Self? {
        switch key {
        case "打开agentteams助手", "agentteams助手":
            return Self(action:.openAssistant,target:"AgentTeams 助手")
        case "任务", "打开任务", "任务首页", "打开任务首页", "任务看板", "打开任务看板", "查看任务列表", "opentaskboard":
            return Self(action:.openTaskBoard)
        case "产物", "打开产物", "打开产物页面", "跳转到产物界面", "查看产物", "看一下产物", "我的产物", "打开我的产物", "openartifacts":
            return Self(action:.openArtifacts)
        case "助手首页", "打开助手首页", "回到助手首页": return page(.assistants)
        case "我的团队", "打开我的团队", "团队列表", "打开团队列表": return page(.teams)
        case "工作台", "打开工作台", "返回工作台": return page(.workbench)
        case "文件", "打开文件", "我的文件", "打开我的文件", "个人文件", "打开个人文件": return page(.files)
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

    // Prefer literal titles. Only fall back to complete Mandarin syllables,
    // so "市井" can find "十景" without treating partial syllables as words.
    package static func taskMatches<T>(_ spoken: String, in values: [T], title: (T) -> String) -> [T] {
        var query = normalized(spoken)
        for suffix in ["这个任务","那个任务","的任务","任务","那个","这个","的"] where query.count > suffix.count && query.hasSuffix(suffix) {
            query.removeLast(suffix.count)
            break
        }
        guard !query.isEmpty else { return [] }
        let literal = matches(query,in:values) { [title($0)] }
        guard literal.isEmpty, query.count >= 2, query.range(of:"[一-龥]",options:.regularExpression) != nil else { return literal }
        func syllables(_ text:String) -> String {
            let latin = normalized(text).applyingTransform(.mandarinToLatin,reverse:false) ?? ""
            let plain = latin.folding(options:[.caseInsensitive,.diacriticInsensitive],locale:Locale(identifier:"zh_CN"))
            return " " + plain.split(whereSeparator:{ $0.isWhitespace }).joined(separator:" ") + " "
        }
        let key = syllables(query)
        guard key.count > 2 else { return [] }
        return values.filter { syllables(title($0)).contains(key) }
    }

    package static func taskChoice(_ spoken:String, titles:[String]) -> Int? {
        var query = normalized(spoken)
        for prefix in ["帮我打开","我要看","打开","选择","我要","选"] where query.hasPrefix(prefix) {
            query.removeFirst(prefix.count)
            break
        }
        let digits = ["一","二","三","四","五","六","七","八","九","十"]
        for index in titles.indices {
            let numbers = [String(index+1)] + (index < digits.count ? [digits[index]] : [])
            for number in numbers {
                if [number,"第"+number,"第"+number+"个","第"+number+"项",number+"号"].contains(query) { return index }
            }
        }
        if query.hasPrefix("第") { return nil }
        let found = taskMatches(query,in:Array(titles.indices)) { titles[$0] }
        return found.count == 1 ? found.first : nil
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

package struct VoiceIntent: Decodable {
    package let action: String
    package let target, scope: String?
    package var navigation: VoiceNavigationAction? {
        guard let kind = VoiceNavigationAction.Kind(rawValue:action),
              kind != .unsupported, kind != .unrecognized else { return nil }
        return .init(action:kind,target:target,scope:scope)
    }
}

extension APIClient {
    package func classifySpeech(_ text: String, running: Bool, session: AccountSession) async throws -> VoiceIntent {
        try await request(VoiceIntent.self, server:session.controller,
            path:["api","v1","navigation","resolve"], token:session.accessToken, method:"POST",
            body:["text":.string(text),"page":.string("chat"),"mode":.string("continuous"),"running":.bool(running)])
    }
}
