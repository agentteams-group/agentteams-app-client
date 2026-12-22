import Foundation
import ATCore

extension Workspace {
    func shortcuts(_ scope:String,_ target:String) throws -> [MacChoice] {
        func one(_ value: MacDestination) -> [MacChoice] { [MacChoice("",value)] }
        switch scope {
        case "new_chat","main_chat":
            let id = selected.flatMap { topicParent($0) ?? $0 }
            let parents = conversations.filter { $0.assistant && topicParent($0.id) == nil }
            if let parent = parents.first(where:{ $0.id == id }) {
                return one(scope == "new_chat" ? .topics(parent.id) : .room(.init(room:parent.id)))
            }
            return scope == "new_chat" ? parents.map { MacChoice($0.title,.topics($0.id)) } : []
        case "topic":
            return VoiceNavigationAction.matches(target,in:conversations.filter { topicParent($0.id) != nil }) { [$0.title] }
                .map { MacChoice($0.title,.room(.init(room:$0.id))) }
        case "all_messages":
            return conversations.compactMap { row in
                guard let room = matrix.rooms[row.id], !room.encrypted, !target.isEmpty,
                      room.messages.contains(where:{ $0.body.localizedCaseInsensitiveContains(target) }) else { return nil }
                return MacChoice(row.title,.room(.init(room:row.id,search:target)))
            }
        case "team_members": return try navigationChoices(.init(action:.openTeam,target:target))
        case "previous_chat": return priorChat.map { one(.room(.init(room:$0))) } ?? []
        case "node_outputs": return navigationContext.task.map { one(.outputs($0)) } ?? []
        case "next_approval","next_question","next_reminder":
            let page = scope == "next_approval" ? "approvals" : scope == "next_question" ? "questions" : "reminders"
            let items = try navigationChoices(.init(action:.openPage,target:page))
            guard !items.isEmpty else { return [] }
            let last = items.firstIndex { item in
                if case .inbox(_,let id) = item.destination { return id == voiceEvents[scope] }
                return false
            }
            let item = items[((last ?? -1) + 1) % items.count]
            if case .inbox(_,let id) = item.destination { voiceEvents[scope] = id }
            return [item]
        case "offline":
            let names = (managers + workers).filter { $0.text("phase") != "Running" || ["Stopped","Sleeping"].contains($0.text("state")) }.map { $0.text("name") }
            throw NavigationFailure.clarify(names.isEmpty ? "暂无离线助手" : "离线助手：" + names.joined(separator:"、"))
        case "by_project":
            let groups = Dictionary(grouping:records.filter { !$0.project.isEmpty },by:\.group)
            return groups.keys.sorted().map { MacChoice((groups[$0]?.first?.projectName ?? "") + " · " + $0,.shortcut("project",$0)) }
        case "pending","completed","failed","cancelled","today","today_completed","yesterday","recent_task","active_node","failed_node","parent_task","project_tasks","team_tasks":
            let rows = records.map { item -> VoiceTaskRow in
                let team = teams.first { $0.text("name") == item.team }?.text("teamName") ?? ""
                return VoiceTaskRow(id:item.id,key:item.key,team:item.team + team,project:item.project + item.projectName,title:item.title,status:item.status,parent:item.parent,created:TaskEvent.date(item.raw["created_at"]),completed:TaskEvent.date(item.raw["completed_at"]))
            }
            let results = VoiceTaskRow.results(scope,target:target,current:navigationContext.task,rows:rows) ?? []
            return results.map { MacChoice($0.title + " · " + $0.id,.detail($0.id,"概要")) }
        case "by_status","reset_board": return one(.board("",nil,nil,false))
        case "folder": return one(.files(work.files.team,target,false))
        case "back","recent_file","latest_artifact","artifact_type","up_folder","root_folder": return one(.shortcut(scope,target))
        case "members","activity","gallery","latest_message","first_unread","latest_reply","queue","reply","mention","attach","thread","readers":
            guard let room, !room.encrypted, section == .assistant || section == .teams else { return [] }
            switch scope {
            case "gallery","members": return one(.room(.init(room:room.id,panel:scope == "gallery" ? "文件" : "成员")))
            case "activity","latest_message": return one(.room(.init(room:room.id,panel:"latest")))
            case "first_unread","latest_reply","readers","thread","reply":
                guard let id = voiceMessageID(scope,room:room,user:user) else { return [] }
                return one(.shortcut(scope,id))
            default: return one(.shortcut(scope,target))
            }
        default: throw NavigationFailure.unsupported
        }
    }

    func performShortcut(_ scope:String,_ value:String) throws {
        switch scope {
        case "back":
            if preview != nil { preview = nil }
            else if canGoBack { goBack() }
            else if work.task != nil && section == .work { work.task = nil }
            else { switchSection(.home) }
        case "project": try navigate(.board("",nil,nil,false)); work.filterProject(value)
        case "recent_file":
            guard let lastVoiceFile else { throw NavigationFailure.missing }
            if case .team(let name) = lastVoiceFile.source, !teams.contains(where:{ $0.text("name") == name }) { throw NavigationFailure.missing }
            preview = lastVoiceFile
        case "latest_artifact","artifact_type":
            try navigate(.outputs(nil))
            work.outputs.byName = false
            if value == "图片" { work.outputs.category = value }
            else if !value.isEmpty { work.outputs.search = "." + (["word":"doc","excel":"xls","视频":"mp4"][value] ?? value) }
        case "up_folder","root_folder":
            switchSection(.work)
            work.page = .files
            let parts = work.files.prefix.split(separator:"/").dropLast()
            work.files.enter(scope == "root_folder" || parts.isEmpty ? "" : parts.joined(separator:"/") + "/")
        default:
            guard let room, !room.encrypted, canAccessRoom(room.id) else { throw NavigationFailure.missing }
            switch scope {
            case "first_unread","latest_reply","readers": inboxJump = InboxJump(room:room.id,event:value)
            case "thread": switchThread(in:room.id,to:value)
            case "attach","queue": voiceComposer = .init(room:room.id,panel:scope)
            case "reply","mention":
                guard canPost(room.id), !sending.contains(room.id), drafts[room.id]?.edit == nil,
                      drafts[room.id]?.attempt == nil else { throw NavigationFailure.unsupported }
                var draft = drafts[room.id] ?? Draft()
                if scope == "reply" {
                    guard let quote = room.messages.first(where:{ $0.id == value }), draft.quote == nil else { throw NavigationFailure.missing }
                    draft.quote = quote
                } else {
                    let ids = room.members.keys.filter { $0.localizedCaseInsensitiveContains(value) || room.members[$0]?.localizedCaseInsensitiveContains(value) == true }
                    guard ids.count == 1, draft.target.isEmpty else { throw NavigationFailure.clarify("请确认提及对象") }
                    draft.target = ids[0]
                }
                draft.transaction = UUID().uuidString
                drafts[room.id] = draft
            default: throw NavigationFailure.unsupported
            }
        }
    }
}
