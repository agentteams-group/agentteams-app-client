import Foundation
import ATCore

extension BoardTask {
    func belongsToSameProject(as record: TaskRecord) -> Bool {
        (teamID ?? "") == (record.team_id ?? "") && projectID == (record.project_id ?? "")
    }
}

struct TaskBoardFilter {
    enum Order: String, CaseIterable {
        case newest = "最新优先", oldest = "最早优先", name = "按名称"

        func before(_ a: (title:String,date:Date?,id:String), _ b: (title:String,date:Date?,id:String)) -> Bool {
            if self != .name && a.date != b.date {
                guard let first = a.date else { return false }
                guard let second = b.date else { return true }
                return self == .newest ? first > second : first < second
            }
            let result = a.title.localizedStandardCompare(b.title)
            return result == .orderedSame ? a.id < b.id : result == .orderedAscending
        }
    }

    static func mayUseCachedWorkflow(after error: Error) -> Bool {
        if case APIError.http(let status,_) = error { return status == 429 || status >= 500 }
        return error is URLError
    }

    enum Constraint: Equatable {
        case stage(TaskStage)
        case owner(String)

        var title: String {
            switch self {
            case .stage(let stage): stage.rawValue
            case .owner(let name): "负责人 " + name
            }
        }

        func matches(_ task: BoardTask) -> Bool {
            switch self {
            case .stage(let stage): task.stage == stage
            case .owner(let name): task.assignee == name
            }
        }
    }

    var constraint: Constraint?
    var byProject = false
    var selected: String?
    var order = Order.newest
    private var statusSearch = ""
    private var projectSearch = ""
    var search: String {
        get { byProject ? projectSearch : statusSearch }
        set { if byProject { projectSearch = newValue } else { statusSearch = newValue } }
    }
}

struct TaskBoardListing {
    struct Group: Identifiable {
        let id, title: String
        var date: Date?
        var rows: [BoardTask] = []
    }
    let projects: [Group]
    let groups: [Group]
    let datesByID: [String:BoardDates]

    init(filter: TaskBoardFilter, tasks: [BoardTask], records: [TaskRecord], projects: [Project],
         rooms: [String:ChatRoom], archived: Set<String>) {
        let query = filter.search.trimmingCharacters(in:.whitespacesAndNewlines)
        func matches(_ fields: String?...) -> Bool {
            fields.contains { $0?.localizedCaseInsensitiveContains(query) == true }
        }
        var children = Set<String>()
        var datesByID = [String:BoardDates]()
        for record in records {
            let prefix = "\(record.team_id ?? "")/\(record.project_id ?? "")/"
            let key = prefix + record.task_id
            let start = TaskEvent.date(record.created_at)
            datesByID[key] = BoardDates(created:start,finished:TaskEvent.date(record.completed_at ?? record.cancelled_at))
            if !query.isEmpty, let parent = record.main_task_id ?? record.parent_task_id,
               matches(record.task_id,record.title,record.assigned_to) { children.insert(prefix + parent) }
        }

        self.datesByID = datesByID

        func group(_ id: String, _ title: String, _ team: String?) -> Group {
            Group(id:id,title:title + (team.flatMap { $0.isEmpty ? nil : " · " + $0 } ?? ""))
        }
        var scopes = [String:Group]()
        var dates = [String:Date]()
        for project in projects {
            scopes[project.id] = group(project.id,project.title,project.team_id)
            dates[project.id] = TaskEvent.date(project.updated_at)
        }
        var statuses = [String:[BoardTask]]()
        for task in tasks where !archived.contains(task.roomID ?? "") {
            guard filter.constraint?.matches(task) != false else { continue }
            let id = "\(task.teamID ?? "")/\(task.projectID)"
            if scopes[id] == nil {
                scopes[id] = group(id,task.projectID.isEmpty ? "独立任务" : task.projectTitle,task.teamID)
            }
            let activity = rooms[task.roomID ?? ""]?.lastActivity ?? 0
            let date = datesByID[task.id]?.created ?? (activity > 0 ? Date(timeIntervalSince1970:activity / 1000) : nil)
            if let date, date > (scopes[id]?.date ?? .distantPast) { scopes[id]?.date = date }
            guard query.isEmpty || children.contains(task.id) ||
                matches(task.title,task.taskID,task.assignee,task.projectID,task.teamID,scopes[id]?.title) else { continue }
            scopes[id]?.rows.append(task)
            statuses[task.stage.rawValue,default:[]].append(task)
        }
        for (id,date) in dates { scopes[id]?.date = date }
        self.projects = scopes.values.sorted { a,b in
            filter.order.before((a.title,a.date,a.id),(b.title,b.date,b.id))
        }
        if filter.byProject {
            groups = self.projects.filter { !$0.rows.isEmpty && (filter.selected == nil || filter.selected == $0.id) }
        } else {
            groups = TaskStage.boardOrder.compactMap { stage in
                guard let rows = statuses[stage.rawValue] else { return nil }
                let newest = rows.sorted { (datesByID[$0.id]?.created ?? .distantPast) > (datesByID[$1.id]?.created ?? .distantPast) }
                return Group(id:stage.rawValue,title:stage.rawValue,rows:newest)
            }
        }
    }
}
