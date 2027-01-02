import Foundation

public func offlineAssistantSummary(_ assistants: [(name: String, phase: String?, state: String?)]) -> String {
    var offline = [String]()
    var sleeping = [String]()
    for agent in assistants {
        if agent.phase == "Sleeping" || agent.state == "Sleeping" {
            sleeping.append(agent.name)
        } else if agent.phase != "Running" || agent.state == "Stopped" {
            offline.append(agent.name)
        }
    }
    let summary = offline.isEmpty ? "暂无离线助手" : "离线助手：" + offline.joined(separator: "、")
    return sleeping.isEmpty ? summary : summary + "。休眠中：" + sleeping.joined(separator: "、")
}

// Local only. A recognized but incomplete instruction must never fall through to chat.
package enum VoiceDraftCommand {
    package static func content(_ words: String) -> String? {
        let text = words.trimmingCharacters(in:.whitespacesAndNewlines)
        if let range = text.range(of:#"^(?:请你?|麻烦你?)?(?:帮我|给我)?(?:在|往|向)?(?:(?:当前)?(?:助手|聊天|消息)?输入框(?:里|中)?\s*[，,：:]?\s*)?(?:填入|填写|输入(?!框|法)|写入|填上|写上)(?:一下)?(?:以下内容|这段话)?[\s，,：:]*"#,options:.regularExpression) {
            return String(text[range.upperBound...])
        }
        let suffix = #"^(?:请你?|麻烦你?)?(?:帮我|给我)?把(.+?)(?:填入|填到|写入|写到|放到|输入到)(?:当前)?(?:助手|聊天|消息)?输入框(?:里|中)?[。！!]*$"#
        if text.range(of:suffix,options:.regularExpression) != nil {
            return text.replacingOccurrences(of:suffix,with:"$1",options:.regularExpression)
        }
        return text.range(of:#"输入框[里中]?(?:写上|写入|填写|填上|输入)|(?:放到|写到|输入到)(?:当前)?(?:助手|消息|聊天)?输入框|填入|填到|只填|仅填|只输入|只写草稿|不要发送|别发送|先别发|不要发出去|不发送|别发出去"#,options:.regularExpression) == nil ? nil : ""
    }
}

package struct VoiceTaskRow {
    package let id, key, team, project, title, status, parent: String
    package let created, completed: Date?
    package init(id:String,key:String,team:String,project:String,title:String,status:String,parent:String,created:Date?,completed:Date?) {
        self.id = id; self.key = key; self.team = team; self.project = project; self.title = title
        self.status = status; self.parent = parent; self.created = created; self.completed = completed
    }

    package static func results(_ scope:String, target:String, current:String?, rows:[Self]) -> [Self]? {
        let calendar = Calendar.current
        func named(_ value:String) -> Bool {
            !target.isEmpty && value.localizedCaseInsensitiveContains(target)
        }
        switch scope {
        case "recent_task":
            guard let newest = rows.compactMap(\.created).max() else { return [] }
            return rows.filter { $0.created == newest }
        case "today","yesterday","today_completed":
            return rows.filter { row in
                guard let date = scope == "today_completed" ? row.completed : row.created else { return false }
                return scope == "yesterday" ? calendar.isDateInYesterday(date) : calendar.isDateInToday(date)
            }
        case "failed": return rows.filter { ["failed","error"].contains($0.status) }
        case "completed": return rows.filter { TaskStage(status:$0.status) == .completed || $0.status == "succeeded" }
        case "pending": return rows.filter { TaskStage(status:$0.status) == .pending || $0.status == "prepared" }
        case "cancelled": return rows.filter { TaskStage(status:$0.status) == .cancelled }
        case "team_tasks": return rows.filter { named($0.team) }
        case "project_tasks": return rows.filter { named($0.project) }
        case "parent_task","active_node","failed_node":
            guard let item = rows.first(where:{ $0.id == current }) else { return [] }
            return rows.filter { other in
                guard other.team == item.team, other.project == item.project, other.id != item.id else { return false }
                if scope == "parent_task" { return !item.parent.isEmpty && other.key == item.parent }
                guard other.parent == item.key else { return false }
                return scope == "active_node" ? TaskStage(status:other.status) == .active : ["failed","error"].contains(other.status)
            }
        default: return nil
        }
    }
}

package func voiceMessageID(_ scope:String, room:ChatRoom, user:String) -> String? {
    guard !room.encrypted else { return nil }
    switch scope {
    case "latest_reply","reply": return room.messages.last { $0.sender != user }?.id
    case "readers": return room.messages.last { $0.sender == user }?.id
    case "thread": return room.messages.last { $0.threadID != nil }?.threadID ?? room.messages.last?.id
    case "first_unread":
        guard room.unread > 0 else { return nil }
        if let marker = room.fullyRead, let event = room.events[marker] {
            return room.messages.first { $0.timestamp > event.timestamp && $0.sender != user }?.id
        }
        let received = room.messages.filter { $0.sender != user }
        return received.count >= room.unread ? received[received.count - room.unread].id : nil
    default: return nil
    }
}

package struct VoiceNavigationAction: Decodable, Equatable {
    package enum Kind: String, Decodable {
        case locate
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

    private static func shortcut(_ key: String) -> Self? {
        // Check complete phrases before stripping a verb (e.g. 返回上一页).
        func scope(_ name: String) -> String? {
            switch name {
            case "返回", "上一步", "上一页", "返回上一页", "回上一页", "回到上一页", "退回去", "返回上一级", "回到刚才的页面", "关闭预览", "关掉预览", "返回刚才的页面", "back", "goback" : return "back"
            case "上一个会话", "上次聊天的地方", "刚才的对话", "刚才那个会话", "刚才聊天的地方", "上一个聊天", "上一个对话" : return "previous_chat"
            case "新建对话", "新建会话", "新建独立会话", "新开一个会话", "新开一个对话", "开个新对话", "重新聊", "另起一个对话", "newchat" : return "new_chat"
            case "主会话", "主对话", "原来的对话", "默认会话", "回到原来的会话" : return "main_chat"
            case "回到底部", "底部", "最下面", "滚到底", "最后面", "最新消息", "最新一条消息", "跳到最后一条消息", "回到最新", "最新的位置" : return "latest_message"
            case "第一条未读", "第一条未读消息", "未读的第一条", "从没看过的地方开始", "定位第一条未读消息", "未读起点" : return "first_unread"
            case "最新回复", "最后一条回复", "助手最新回复", "最近一条助手回复", "上一条助手回复", "助手刚才怎么说的", "助手刚才说了什么" : return "latest_reply"
            case "下一条审批", "下一个审批", "下一项审批", "下一个待审批", "下一条待审批", "还有什么要确认的" : return "next_approval"
            case "下一个问题", "下一条待回答问题", "下一条待回答", "谁在等我回复", "下一个待回答的问题" : return "next_question"
            case "下一条提醒", "下一个提醒", "下条提醒" : return "next_reminder"
            case "最近的任务", "最新的任务", "最新任务", "最近创建的任务", "刚才那个任务", "上一个任务", "刚才的任务", "最后创建的任务" : return "recent_task"
            case "已完成任务", "已完成的任务", "完成的任务", "做完的任务", "结束的任务", "哪些任务已经做完了", "哪些任务完成了" : return "completed"
            case "今天的任务", "今日任务", "今天创建的任务", "今天做了什么" : return "today"
            case "今天完成的任务", "今天做完的任务", "今天完成了哪些任务", "今日已完成任务" : return "today_completed"
            case "昨天的任务", "昨日任务", "昨天创建的任务" : return "yesterday"
            case "待开始任务", "待开始的任务", "未开始的任务", "还没开始的任务", "未开始任务", "哪些任务还没开始", "还有哪些任务没开始" : return "pending"
            case "失败任务", "失败的任务", "执行失败的任务", "失败了的任务", "哪些任务执行失败了", "出错的任务" : return "failed"
            case "已取消任务", "取消的任务", "已取消的任务", "被取消的任务" : return "cancelled"
            case "按状态", "按状态展示", "按状态分组", "按状态查看任务", "状态视图", "按状态显示" : return "by_status"
            case "清除筛选", "清空筛选", "清除筛选条件", "取消筛选", "重置筛选", "显示全部任务", "全部任务", "所有任务" : return "reset_board"
            case "父任务", "主任务", "上一级任务", "当前任务的父任务" : return "parent_task"
            case "当前节点", "当前执行节点", "正在执行的节点", "现在执行到哪一步了", "执行到哪一步了", "当前步骤" : return "active_node"
            case "失败节点", "失败的节点", "出错的节点", "哪一步出错了", "哪一步失败了", "出错的步骤" : return "failed_node"
            case "节点产物", "当前节点的产物", "这个节点的产物" : return "node_outputs"
            case "最新产物", "最新的产物", "最近的产物", "刚生成的文件", "刚生成的产物", "最新的结果", "最新的成果" : return "latest_artifact"
            case "最近文件", "最近使用的文件", "刚才那个文档", "上次打开的文件", "刚才的文件" : return "recent_file"
            case "上级目录", "上一层目录", "上层目录", "上一级文件夹", "往上一层", "上一层文件夹" : return "up_folder"
            case "根目录", "文件根目录", "顶层目录" : return "root_folder"
            case "离线助手", "不在线的助手", "哪些助手不在线", "离线的助手" : return "offline"
            case "排队消息", "发送队列", "待发送消息", "排队中的消息", "消息队列" : return "queue"
            case "阅读状态", "消息阅读状态", "已读状态", "消息已读状态", "谁读了这条消息" : return "readers"
            case "话题", "线程回复", "当前话题", "最新话题" : return "thread"
            case "照片图库", "会话照片", "会话相册", "相册", "聊天图片" : return "gallery"
            case "会话成员", "本群成员", "群成员", "成员列表" : return "members"
            case "会话活动", "群活动", "最新动态" : return "activity"
            case "引用回复", "回复上一条", "引用上一条消息" : return "reply"
            case "添加附件", "选择附件", "附件选择", "上传附件", "选择文件" : return "attach"
            default: return nil
            }
        }
        let title = key.replacingOccurrences(of:#"^(?:请你?|麻烦你?)?(?:帮我|给我|我想|我要|带我)?(?:打开|进入|跳转到|跳到|前往|返回到|返回|回到|回|转到|切换到|切到|导航到|带我去|去看看|去看|去|查找|查一下|找一下|找|看一下|查看|看看|看|显示|定位到|切回|进一下|帮我去|带我回到)?(?:一下)?"#,with:"",options:.regularExpression)
            .replacingOccurrences(of:#"(吧|啊|呀|好吗|可以吗|行吗)$"#,with:"",options:.regularExpression)
        if let scope = scope(key) ?? scope(title) { return Self(action:.locate,scope:scope) }
        switch title {
        case "首页", "主页", "主界面", "主页面", "主屏幕", "首頁", "手页", "首业", "home": return Self(action:.openPage,target:"home")
        case "需要你关注", "需要我关注的", "有什么需要我关注的", "需要我处理的事情", "有什么需要我确认的", "还有什么没处理", "我的待办", "待办", "待处理与提醒": return Self(action:.openPage,target:"inbox")
        case "助手主动消息", "主动消息", "助手给我发了什么", "主动提醒", "助手提醒", "我的提醒": return Self(action:.openPage,target:"reminders")
        case "找个助手", "我的助手", "助手", "助手首页", "助手列表": return Self(action:.openPage,target:"assistants")
        case "继续对话", "接着刚才聊", "回去继续聊", "继续聊", "继续聊天": return Self(action:.openPage,target:"recent_chat")
        case "待审批", "审批列表": return Self(action:.openPage,target:"approvals")
        case "待回复", "待回答": return Self(action:.openPage,target:"questions")
        case "艾特我的消息", "提到我的消息": return Self(action:.openPage,target:"mentions")
        case "未读消息", "未读会话": return Self(action:.openPage,target:"unread")
        case "我的团队", "团队", "团队列表": return Self(action:.openPage,target:"teams")
        case "工作台": return Self(action:.openPage,target:"workbench")
        case "我的文件", "个人文件": return Self(action:.openPage,target:"files")
        case "任务动态","任务进展","最近有什么进展": return Self(action:.openTaskBoard)
        default: break
        }
        guard title.range(of:"然后|并且|删除|发送|取消|不要|不是|分享|转发|批准|拒绝|归档|别打开|别去|不要去|^(搜(?!索所有会话|全部消息)|关闭|别|不)",options:.regularExpression) == nil else { return nil }
        for (scope, pattern) in [
            ("all_messages",#"^(?:全局搜索|跨会话搜(?:索)?|搜索所有会话(?:里的)?|搜全部消息)(.+)$"#),
            ("team_members",#"^(.+?)团队的?成员$"#),
            ("team_tasks",#"^(.+?)团队的?任务$"#),
            ("project_tasks",#"^(.+?)项目(?:的?任务)?$"#),
            ("topic",#"^(?:名为|叫)?(.+?)(?:独立会话|子会话)$"#),
            ("folder",#"^(.+?)(?:文件夹|目录)$"#),
            ("artifact_type",#"^(?:所有|生成的|最近的)?(pdf|pptx?|docx?|xlsx?|word|excel|图片|视频)(?:格式的?|类型的?)?(?:文件|产物|文档)?$"#),
            ("mention",#"^(?:艾特|提及)(.+)$"#)
        ] where title.range(of:pattern,options:.regularExpression) != nil {
            let name = title.replacingOccurrences(of:pattern,with:"$1",options:.regularExpression)
            if !["我的","这个","当前","指定","全部","所有"].contains(name) {
                return Self(action:.locate,target:name,scope:scope)
            }
        }
        return nil
    }

    package static func local(_ text: String) -> Self? {
        let key = normalized(text)
        if var action = shortcut(key) {
            // Keep the intent checks on normalized text, but search the literal identifier.
            if action.scope == "all_messages",
               let prefix = text.range(of:"全局搜索|跨会话搜索?|搜索所有会话(?:里的)?|搜全部消息",options:.regularExpression) {
                let edges = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:"：:，,。！？!?"))
                let term = String(text[prefix.upperBound...]).trimmingCharacters(in:edges)
                if normalized(term) == action.target { action.target = term }
            }
            return action
        }
        if let action = fixed(key) { return action }
        guard let target = spokenTarget(key) else { return nil }
        return fixed(target)
    }

    private static func spokenTarget(_ text: String) -> String? {
        var key = text
        for prefix in ["麻烦你","麻烦","请你","请"] where key.hasPrefix(prefix) {
            key.removeFirst(prefix.count)
            break
        }
        if key.hasPrefix("帮我") { key.removeFirst(2) }
        guard let verb = ["打开", "进入", "进一下", "带我去", "带我回到", "带我到", "我想去", "转到", "跳转到", "跳到", "切换到", "切到", "切回", "前往", "返回到", "返回", "回到", "回", "导航到", "查看", "看一下", "去看", "看看", "去", "进"].first(where:{ key.hasPrefix($0) }) else { return nil }
        key.removeFirst(verb.count)
        if key.hasPrefix("一下") { key.removeFirst(2) }
        if key.hasSuffix("吧") || key.hasSuffix("呀") || key.hasSuffix("啊") { key.removeLast() }
        return key.isEmpty ? nil : key
    }

    // Only bypass the classifier for an explicit, read-only destination
    // that is present in this account's current index.
    package static func quickNavigation(_ text:String, tasks:[BoardTask], assistants:[String], hasCurrentTask:Bool = false) -> Self? {
        quickNavigation(text, titles:tasks.map(\.title), assistants:assistants, hasCurrentTask:hasCurrentTask)
    }

    package static func quickNavigation(_ text:String, titles:[String], assistants:[String], hasCurrentTask:Bool = false) -> Self? {
        guard VoiceDraftCommand.content(text) == nil else { return nil }
        if hasCurrentTask, let target = spokenTarget(normalized(text)) {
            switch target {
            case "拓扑","拓扑图","任务拓扑","任务拓扑图": return Self(action:.openTaskView,scope:"topology")
            case "事件","任务事件","事件列表": return Self(action:.openTaskView,scope:"events")
            case "概要","概览","任务概要","任务概览": return Self(action:.openTaskView,scope:"overview")
            default: break
            }
        }
        if let action = local(text) { return action }
        guard var name = spokenTarget(normalized(text)), name.count <= 48 else { return nil }
        if name.hasSuffix("助手"), assistants.contains(where:{ normalized($0) == name }) {
            return Self(action:.openAssistant,target:name)
        }
        guard let suffix = ["这个任务详情","那个任务详情","的任务详情","任务详情","这个任务","那个任务","的任务","任务"].first(where:{ name.hasSuffix($0) }) else { return nil }
        name.removeLast(suffix.count)
        guard name.count >= 2, !["当前","这个","上一个","最近","今天","昨天","所有","全部","我的","正在进行","未完成","已完成"].contains(name),
              !taskMatches(name,in:titles,title:{ $0 }).isEmpty else { return nil }
        return Self(action:.openTask,target:name)
    }

    private static func fixed(_ key:String) -> Self? {
        switch key {
        case "首页", "主页", "主页面", "手页", "首业", "应用首页", "主界面", "主屏幕", "首頁", "主頁", "home": return page(.home)
        case "助手", "助手页", "助手首页", "助手列表": return page(.assistants)
        case "团队", "我的团队", "团队列表", "团队首页": return page(.teams)
        case "工作台", "工作臺": return page(.workbench)
        case "文件", "我的文件", "个人文件", "文件区": return page(.files)
        case "账号与连接", "帐号与连接", "账号设置": return page(.account)
        case "我的待办", "待办", "待处理", "待处理与提醒", "待办事项": return page(.inbox)
        case "待审批", "我的审批", "审批列表": return page(.approvals)
        case "提醒", "我的提醒", "助手提醒": return page(.reminders)
        case "谁了我", "谁提到了我", "提到我的消息", "艾特我的消息": return page(.mentions)
        case "已归档任务", "已归档任务房间", "任务归档列表": return page(.archivedTasks)
        case "已归档会话", "已归档的会话", "已归档对话", "会话归档列表": return page(.archivedChats)
        case "继续对话", "继续聊天", "最近的助手会话", "最近会话", "上次对话", "上次的对话": return page(.recentChat)
        case "未读消息", "哪些会话还有未读", "未读会话": return page(.unread)
        case "有哪些问题等我回答", "待回答", "待回答的问题": return page(.questions)
        case "哪些审批快过期", "哪些审批马上过期", "即将过期的审批": return page(.expiring)
        case "找刚才没发出去的消息", "发送失败的消息": return page(.failedMessages)
        case "切换会话", "切换与管理会话", "会话列表", "管理会话", "独立会话": return page(.chatTopics)
        case "提醒设置", "助手提醒设置": return page(.reminderSettings)
        case "会话成员", "本群成员", "会话上下文", "当前会话上下文": return page(.chatContext)
        case "会话照片", "会话相册", "会话文件", "当前会话文件", "本会话文件", "这个会话的文件": return page(.chatFiles)
        case "会话任务", "当前会话任务", "本会话任务", "这个会话的任务": return page(.chatTasks)
        case "任务", "任务首页", "任务看板", "任务列表", "任务动态", "opentaskboard": return Self(action:.openTaskBoard)
        case "产物", "产物页面", "产物界面", "我的产物", "产物列表", "openartifacts": return Self(action:.openArtifacts)
        case "teami": return Self(action:.openAssistant,target:"Teami")
        case "进行中的任务", "进行中任务": return Self(action:.filterTasks,scope:"active")
        case "哪些任务卡住了", "受阻任务": return Self(action:.filterTasks,scope:"blocked")
        case "哪些任务待验收", "待验收任务": return Self(action:.filterTasks,scope:"review")
        case "会话活动", "线程回复", "消息已读状态", "待发送消息": return Self(action:.openRoom)
        case "打开归档任务": return page(.archivedTasks)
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
    case home, questions, expiring, unread
    case archivedChats = "archived_chats"
    case recentChat = "recent_chat"
    case failedMessages = "failed_messages"
    case taskBoard = "task_board"
    case archivedTasks = "archived_tasks"
    case chatTopics = "chat_topics"
    case reminderSettings = "reminder_settings"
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

extension ChatRoom {
    package func dictationContext(user:String, task:String?) -> JSONValue? {
        guard !encrypted else { return nil }
        let last = messages.suffix(12).last {
            $0.sender != user && $0.content["msgtype"]?.string == "m.text" &&
            $0.content["org.agentteams.coordination"] == nil && !$0.body.isEmpty
        }
        return chineseSpeechContext(user:user,task:task,focus:DictationTerms.focus(last?.body ?? ""))
    }

    package func chineseSpeechContext(user: String, task: String?, focus: String = "") -> JSONValue? {
        guard !encrypted else { return nil }
        let recent = messages.suffix(12).filter {
            $0.sender == user && $0.content["msgtype"]?.string == "m.text" &&
                $0.content["m.relates_to"] == nil && !$0.body.isEmpty
        }.suffix(2).map { JSONValue.string(String($0.body.prefix(80))) }
        let title = task ?? (name == id ? "" : name)
        guard !title.isEmpty || !focus.isEmpty || !recent.isEmpty else { return nil }
        return .object(["language":.string("zh"), "task":.string(String(title.prefix(160))),
                        "focus":.string(String(focus.prefix(80))), "recent":.array(recent)])
    }
}

package struct VoiceIntent: Decodable {
    package let action: String
    package let correctedText: String?
    package let target, scope: String?
    package var navigation: VoiceNavigationAction? {
        guard let kind = VoiceNavigationAction.Kind(rawValue:action),
              kind != .unsupported, kind != .unrecognized else { return nil }
        return .init(action:kind,target:target,scope:scope)
    }
}

extension APIClient {
    package func classifySpeech(_ text: String, running: Bool, hasCurrentTask: Bool = false,
                                fromComposer: Bool = false, assistantChat: Bool = false,
                                context: JSONValue? = nil, session: AccountSession) async throws -> VoiceIntent {
        var body: [String:JSONValue] = ["text":.string(text),"page":.string("chat"),
            "mode":.string(fromComposer ? "composer" : "continuous"),
            "running":.bool(running),"hasCurrentTask":.bool(hasCurrentTask)]
        if fromComposer {
            body["conversation"] = .string(assistantChat ? "assistant" : "task")
            body["context"] = context
        }
        return try await request(VoiceIntent.self, server:session.controller,
            path:["api","v1","navigation","resolve"], token:session.accessToken, method:"POST",
            body:body)
    }
}

// Preserve whitespace at boundaries and stay below the Controller's scalar limit.
package enum SpeechChunks {
    package static func split(_ text:String) -> [String] {
        var parts = [String]()
        var rest = text[...]
        while rest.unicodeScalars.count > 240 {
            var stop = rest.startIndex
            var boundary: String.Index?
            var count = 0
            while stop < rest.endIndex {
                let character = rest[stop]
                count += character.unicodeScalars.count
                if count > 240 { break }
                stop = rest.index(after:stop)
                if "。！？；，.!?;\n ".contains(character) { boundary = stop }
            }
            let end = boundary ?? (stop == rest.startIndex ? rest.index(after:stop) : stop)
            parts.append(String(rest[..<end]))
            rest = rest[end...]
        }
        if !rest.isEmpty { parts.append(String(rest)) }
        return parts
    }
}

// Model suggestions are advisory. Accept only known terminology, never
// free-form homophone edits, omissions or changes to surrounding prose.
package enum DictationTerms {
    static let aliases = [
        ("价格师","架构师"), ("里德","Leader"), ("利德","Leader"),
        ("皮啊","PR"), ("皮尔","PR"), ("皮阿","PR"), ("MCB","MCP"),
        ("诺夫","nov"), ("诺维","nov"), ("杰特哈布","GitHub"), ("杰特","Git"),
        ("多克","Docker"), ("杰米奈","Gemini"), ("杰特姆斯","AgentTeams"),
        ("诶金特提姆斯","AgentTeams")
    ]

    // Supply vocabulary as context only. The model must still propose an
    // edit, and the draft must independently validate the change.
    static func focus(_ reply:String) -> String {
        let tail = String(reply.suffix(80))
        let topics = [
            (["核验","复测","验收","测试","QA","回归"],"复验、回归、验证、复测"),
            (["发布","上线","部署","镜像"],"部署、构建、回滚、镜像"),
            (["提交","合并","分支","评审"],"提交、合并、分支、评审")
        ]
        guard let topic = topics.first(where:{ $0.0.contains(where:tail.contains) }) else { return tail }
        return "上文：" + String(tail.suffix(56)) + " 相关术语：" + topic.1
    }

    package static func needsCorrection(_ text:String) -> Bool {
        hasAlias(text) || text.unicodeScalars.lazy.filter { (0x3400...0x9fff).contains($0.value) }.prefix(2).count == 2
    }

    package static func hasAlias(_ text:String) -> Bool {
        aliases.contains { text.contains($0.0) }
    }

    // Don't strand part of an alias when the next recognition update
    // completes a term across a polling boundary.
    package static func readyPrefix(_ text:String) -> String {
        var held = 0
        for (raw,_) in aliases {
            for n in 1..<raw.count where n > held && text.hasSuffix(raw.prefix(n)) {
                held = n
            }
        }
        return String(text.dropLast(held))
    }

    static func accepts(_ candidate:String, for original:String, context:JSONValue? = nil) -> Bool {
        let fields = context?.object
        let evidence = [fields?["task"]?.string ?? "",fields?["focus"]?.string ?? ""] + (fields?["recent"]?.strings ?? [])
        let protected = "零〇一二三四五六七八九十百千万亿两兩半点壹贰叁肆伍陆柒捌玖拾佰仟萬億不没沒无無别別非勿莫未否甭禁左右上下前后後东西南北页頁"
        func sounds(_ c:Character) -> Set<String> {
            guard c.unicodeScalars.count == 1, let n = c.unicodeScalars.first?.value,
                  (0x3400...0x9fff).contains(n), !protected.contains(c) else { return [] }
            // Foundation returns only the first reading of a standalone character.
            let readings: [Character:Set<String>] = ["长":["chang","zhang"],"行":["hang","xing"],"重":["zhong","chong"]]
            if let alternatives = readings[c] { return alternatives }
            guard let sound = String(c).applyingTransform(.mandarinToLatin,reverse:false) else { return [] }
            return [sound.folding(options:.diacriticInsensitive,locale:nil)]
        }
        var changes = 0
        var input = original[...]
        var output = candidate[...]
        while let first = input.first {
            if let pair = aliases.first(where:{ input.hasPrefix($0.0) && output.hasPrefix($0.1) }) {
                input = input.dropFirst(pair.0.count)
                output = output.dropFirst(pair.1.count)
            } else if first == output.first {
                input.removeFirst()
                output.removeFirst()
            } else {
                guard let other = output.first, changes < 4, !sounds(first).isDisjoint(with:sounds(other)) else { return false }
                let prev = candidate[..<output.startIndex].last
                let next = output.dropFirst().first
                let pairs = [prev.map { String([$0,other]) }, next.map { String([other,$0]) }].compactMap { $0 }
                guard pairs.contains(where:{ pair in evidence.contains(where:{ $0.contains(pair) }) }) else { return false }
                changes += 1
                input.removeFirst()
                output.removeFirst()
            }
        }
        return output.isEmpty
    }
}

extension APIClient {
    package func correctDictation(_ text:String, context:JSONValue?, session:AccountSession,
                                  progress: @MainActor @Sendable (String) -> Void) async throws -> String {
        var output = ""
        let parts = SpeechChunks.split(text)
        for (index,part) in parts.enumerated() {
            try Task.checkCancellation()
            let phrase = part.trimmingCharacters(in:.whitespacesAndNewlines)
            guard DictationTerms.hasAlias(phrase) || (context != nil && DictationTerms.needsCorrection(phrase)), let range = part.range(of:phrase) else { output += part; continue }
            var body: [String:JSONValue] = ["text":.string(phrase),"page":.string("chat"),"mode":.string("dictation")]
            body["context"] = context
            let result = try await request(VoiceIntent.self,server:session.controller,
                path:["api","v1","navigation","resolve"],token:session.accessToken,method:"POST",body:body)
            guard result.action == "draft" else { throw URLError(.cannotParseResponse) }
            if let fixed = result.correctedText, DictationTerms.accepts(fixed,for:phrase,context:context) {
                output += part.replacingCharacters(in:range,with:fixed)
                // Keep untouched segments verbatim even when replacements change length.
                try Task.checkCancellation()
                await progress(output + parts.dropFirst(index + 1).joined())
            } else { output += part }
        }
        return output
    }
}

package struct LiveDictation {
    package init() {}
    private var segments: [(raw:String, fixed:String)] = []

    package func split(_ text:String) -> (prefix:String, tail:String) {
        var rest = text[...]
        var prefix = ""
        for segment in segments {
            guard rest.hasPrefix(segment.raw) else { break }
            prefix += segment.fixed
            rest = rest.dropFirst(segment.raw.count)
        }
        return (prefix,String(rest))
    }

    package mutating func next(_ text:String) -> String? {
        var rest = text[...]
        var count = 0
        for segment in segments {
            guard rest.hasPrefix(segment.raw) else { break }
            rest = rest.dropFirst(segment.raw.count)
            count += 1
        }
        segments.removeLast(segments.count - count)
        let ready = DictationTerms.readyPrefix(String(rest))
        // Keep a short, unfinished clause with its own context. If a term
        // is already complete, process it on this tick instead of deferring.
        if let end = ready.lastIndex(where:{ "。！？；，,.!?;\n".contains($0) }) {
            let after = ready.index(after:end)
            let rest = String(ready[after...])
            if rest.count < 6 && !DictationTerms.hasAlias(rest) { return String(ready[...end]) }
        }
        return ready.isEmpty ? nil : ready
    }

    package mutating func accept(raw:String, fixed:String, current:String) {
        guard !raw.isEmpty, split(current).tail.hasPrefix(raw) else { return }
        segments.append((raw,fixed))
    }
}
