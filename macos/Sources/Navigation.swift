import SwiftUI
import ATCore

struct VoiceRoomRequest: Equatable {
    let room: String
    var panel: String?
    var search: String?
    let id = UUID()
}

enum MacDestination: Equatable {
    case section(SectionID)
    case archivedChats, account
    case topics(String)
    case shortcut(String,String)
    case board(String, BoardStage?, String?, Bool)
    case files(String, String, Bool)
    case outputs(String?)
    case detail(String, String)
    case room(VoiceRoomRequest)
    case inbox(String, String)
}

struct MacChoice: Identifiable {
    let title: String
    let destination: MacDestination
    let id = UUID()
    init(_ title: String, _ destination: MacDestination) {
        self.title = title
        self.destination = destination
    }
}

enum NavigationFailure: LocalizedError {
    case unsupported, missing, clarify(String)
    var errorDescription: String? {
        switch self {
        case .unsupported: return "当前版本暂不支持该项能力"
        case .missing: return "找不到可访问的目标，请说出完整名称。"
        case .clarify(let prompt): return prompt
        }
    }
}

extension Workspace {
    var navigationContext: (page: String, task: String?) {
        if section == .home { return ("home", nil) }
        if section == .work {
            if work.page == .outputs { return ("artifacts", work.outputs.task.isEmpty ? nil : work.outputs.task) }
            if work.page == .tasks, let task = work.task { return ("task", task) }
            return ("workbench", nil)
        }
        if let selected {
            let matches = records.filter { $0.room == selected }
            return ("chat", matches.count == 1 ? matches[0].id : nil)
        }
        return (section == .assistant ? "assistants" : "teams", nil)
    }

    func navigationChoices(_ command: VoiceNavigationAction) throws -> [MacChoice] {
        let target = command.target ?? "", scope = command.scope ?? ""
        func one(_ value: MacDestination) -> [MacChoice] { [MacChoice("", value)] }
        func board(_ query: String = "", stage: BoardStage? = nil, archive: Bool = false) -> [MacChoice] {
            one(.board(query, stage, nil, archive))
        }
        func rooms(_ name: String, assistant: Bool = false, panel: String? = nil, query: String? = nil) -> [MacChoice] {
            let visible = conversations.filter { !assistant || $0.assistant }
            let matches = name.isEmpty && !assistant ? visible.filter { $0.id == selected } :
                VoiceNavigationAction.matches(name, in: visible) { row in
                    [row.title, row.id] + (row.assistant ? [row.title.replacingOccurrences(of:"助手",with:""),
                        row.subtitle == "平台助手" ? "AgentTeams助手" : ""] : [])
                }
            return matches.map { MacChoice($0.title + " · " + $0.id, .room(.init(room:$0.id, panel:panel, search:query))) }
        }
        switch command.action {
        case .locate: return try shortcuts(scope,target)
        case .openTaskBoard: return board()
        case .openArtifacts: return one(.outputs(nil))
        case .openAssistant: return rooms(target, assistant:true)
        case .openPage:
            guard let page = VoiceNavigationPage(rawValue:target) else { throw NavigationFailure.unsupported }
            switch page {
            case .home: return one(.section(.home))
            case .archivedChats: return one(.archivedChats)
            case .recentChat:
                guard let recent = recentAssistant else { return [] }
                return one(.room(.init(room:recent.id)))
            case .assistants: return one(.section(.assistant))
            case .teams: return one(.section(.teams))
            case .workbench, .taskBoard: return board()
            case .files: return one(.files("", "", false))
            case .archivedTasks: return board(archive:true)
            case .chatTopics, .reminderSettings:
                guard let id = selected, section == .assistant,
                      let parent = conversations.first(where:{ $0.assistant && $0.id == (topicParent(id) ?? id) })
                else { throw NavigationFailure.clarify("请先打开助手会话。") }
                return page == .chatTopics ? one(.topics(parent.id)) : rooms("",panel:"成员")
            case .chatTasks: return rooms("", panel:"任务")
            case .chatFiles: return rooms("", panel:"文件")
            case .chatContext: return rooms("", panel:"成员")
            case .account: return one(.account)
            default:
                return conversations.flatMap { row -> [MacChoice] in
                    let room = MacChoice(row.title, .room(.init(room:row.id)))
                    if page == .unread { return (matrix.rooms[row.id]?.unread ?? 0) > 0 ? [room] : [] }
                    if page == .failedMessages { return queues[row.id]?.contains(where:\.failed) == true ? [room] : [] }
                    return inbox(row.id).compactMap { item in
                        switch (page, item.decision) {
                        case (.inbox, _), (.approvals, .approval?), (.questions, .question?): break
                        case (.expiring, .approval?) where item.deadline != nil: break
                        case (.mentions, nil) where item.message.notice(for:user)?.isMention == true: break
                        case (.reminders, nil) where item.message.notice(for:user)?.reminder != nil: break
                        default: return nil
                        }
                        return MacChoice(row.title + " · " + item.title, .inbox(row.id,item.id))
                    }
                }
            }
        case .filterTasks:
            if scope == "assignee" {
                let names = Set(records.map(\.owner).filter { !$0.isEmpty }).sorted()
                return VoiceNavigationAction.matches(target,in:names) { [$0] }.map { MacChoice($0,.board("",nil,$0,false)) }
            }
            guard let stage = ["active":BoardStage.active,"blocked":.blocked,"review":.review][scope] else {
                throw NavigationFailure.unsupported
            }
            return board(stage:stage)
        case .search:
            switch VoiceSearchScope(rawValue:scope) {
            case .tasks: return board(target)
            case .files: return one(.files("",target,false))
            case .currentChat: return rooms("",query:target)
            case nil: throw NavigationFailure.unsupported
            }
        case .openRoom:
            guard ["","files","context"].contains(scope) else { throw NavigationFailure.unsupported }
            return rooms(target,panel:["files":"文件","context":"成员"][scope])
        case .searchRoom: return rooms(scope,query:target)
        case .openTeam, .openTeamChat, .openTeamFiles, .searchTeamFiles, .previewFile:
            if command.action == .previewFile && scope.isEmpty { return one(.files("",target,true)) }
            let query = command.action == .searchTeamFiles || command.action == .previewFile
            let matches = VoiceNavigationAction.matches(query ? scope : target,in:teams) { [$0.text("name"),$0.text("teamName")] }
            return matches.compactMap { team in
                let name = team.text("name"), room = team.text("teamRoomID")
                guard !name.isEmpty else { return nil }
                if command.action == .openTeam || command.action == .openTeamChat {
                    guard conversations.contains(where:{ $0.id == room }) else { return nil }
                    return MacChoice(name,.room(.init(room:room,panel:command.action == .openTeam ? "成员" : nil)))
                }
                return MacChoice(name,.files(name,query ? target : "",command.action == .previewFile))
            }
        case .openTask, .openTaskView, .openSubtask, .openTaskChat, .openTaskSource, .openTaskArtifacts:
            let name = command.action == .openSubtask ? scope : target
            let items = records
            let literal = name.isEmpty ? items.filter { $0.id == navigationContext.task } :
                VoiceNavigationAction.matches(name,in:items) { [$0.title,$0.key,$0.id] }
            let parents = literal.isEmpty && !name.isEmpty ? VoiceNavigationAction.taskMatches(name,in:items) { $0.title } : literal
            return try parents.flatMap { task -> [MacChoice] in
                let title = task.title + " · " + task.id
                switch command.action {
                case .openTaskArtifacts: return [MacChoice(title,.outputs(task.id))]
                case .openTaskView:
                    guard let tab = ["overview":"概要","topology":"拓扑","events":"事件"][scope] else { throw NavigationFailure.unsupported }
                    return [MacChoice(title,.detail(task.id,tab))]
                case .openSubtask:
                    let children = items.filter { $0.group == task.group && $0.parent == task.key && $0.id != task.id }
                    let found = VoiceNavigationAction.matches(target,in:children) { [$0.title,$0.key] }
                    if found.isEmpty { return [MacChoice(title,.detail(task.id,"拓扑"))] }
                    return found.map { MacChoice(title + " / " + $0.title,.detail($0.id,"概要")) }
                case .openTaskChat, .openTaskSource:
                    let id = command.action == .openTaskChat ? task.room : task.sourceRoom
                    if conversations.contains(where:{ $0.id == id }) { return [MacChoice(title,.room(.init(room:id)))] }
                default: break
                }
                return [MacChoice(title,.detail(task.id,"概要"))]
            }
        case .clarifyTask: throw NavigationFailure.clarify("请说出任务名称。")
        case .clarifyAssistant: throw NavigationFailure.clarify("请说出助手或团队名称。")
        case .unsupported, .unrecognized: throw NavigationFailure.unsupported
        }
    }

    func navigate(_ destination: MacDestination) throws {
        switch destination {
        case .shortcut(let scope,let target): try performShortcut(scope,target)
        case .topics(let id):
            guard let parent = conversations.first(where:{ $0.id == id && $0.assistant }) else { throw NavigationFailure.missing }
            voiceTopicParent = parent
        case .archivedChats: showArchivedChats = true
        case .account: showAccountInfo = true
        case .section(let section):
            search = ""
            switchSection(section)
        case .board(let query, let stage, let owner, let archive):
            switchSection(.work)
            work.page = .tasks
            work.task = nil
            work.filterProject("")
            work.query = query
            work.stageFilter = stage
            work.ownerFilter = owner
            work.archive = archive
            work.archiveScope = .all
        case .detail(let id, let tab):
            guard let task = records.first(where:{ $0.id == id }) else { throw NavigationFailure.missing }
            openTask(task)
            work.tab = tab
        case .outputs(let id):
            let task = records.first { $0.id == id }
            guard id == nil || task != nil else { throw NavigationFailure.missing }
            switchSection(.work)
            work.page = .outputs
            work.outputs = FileLocation(project:task?.group ?? "",task:task?.id ?? "")
        case .files(let team, let query, let preview):
            guard team.isEmpty || teams.contains(where:{ $0.text("name") == team }) else { throw NavigationFailure.missing }
            switchSection(.work)
            work.page = .files
            work.files = FileLocation(team:team,search:query)
            work.files.previewQuery = preview ? query : nil
        case .room(let request):
            guard conversations.contains(where:{ $0.id == request.room }) else { throw NavigationFailure.missing }
            if matrix.rooms[request.room]?.encrypted != false && (request.panel != nil || request.search != nil) {
                throw NavigationFailure.unsupported
            }
            openRoom(request.room)
            voiceRoom = request
        case .inbox(let room, let id):
            guard let entry = inbox(room).first(where:{ $0.id == id }) else { throw NavigationFailure.missing }
            openInbox(entry)
        }
    }
}
