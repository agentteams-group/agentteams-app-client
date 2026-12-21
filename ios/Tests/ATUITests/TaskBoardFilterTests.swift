import Foundation
import Testing
@testable import ATCore
@testable import ATUI

struct TaskBoardFilterTests {
    let records = #"""
    [{"team_id":"red","project_id":"p","task_id":"same","title":"Red root","room_id":"!red:s","status":"submitted"},
     {"team_id":"blue","project_id":"p","task_id":"same","title":"Blue root","room_id":"!blue:s","status":"completed"},
     {"team_id":"blue","project_id":"p","task_id":"exec-37","title":"Fix","assigned_to":"Mika","task_kind":"execution","main_task_id":"same"},
     {"team_id":"dev","task_id":"solo","title":"Solo","status":"completed","created_at":"2026-02-01T00:00:00Z"}]
    """#
    let projects = #"""
    [{"team_id":"red","project_id":"p","title":"Beta","status":"active","updated_at":"2026-01-03T00:00:00.100Z"},
     {"team_id":"blue","project_id":"p","title":"Alpha","status":"completed","updated_at":"2026-01-05T00:00:00Z"},
     {"team_id":"red","project_id":"empty","title":"Absent","status":"active"}]
    """#

    func list(_ filter: TaskBoardFilter, archived: Set<String> = []) throws -> TaskBoardListing {
        let index = try JSONDecoder().decode([TaskRecord].self,from:Data(records.utf8))
        let projects = try JSONDecoder().decode([Project].self,from:Data(projects.utf8))
        return TaskBoardListing(filter:filter,tasks:TaskRecord.merge(index,workflow:[]),records:index,
                                projects:projects,rooms:[:],archived:archived)
    }

    @Test func cardTimesUseIndexAndIgnoreInvalidDurations() throws {
        let content = #"[{"task_id":"m","team_id":"red","status":"completed","created_at":"2026-12-20T01:00:00Z","completed_at":"2026-12-20T01:33:55Z"}]"#
        let records = try JSONDecoder().decode([TaskRecord].self,from:Data(content.utf8))
        let board = TaskBoardListing(filter:TaskBoardFilter(),tasks:TaskRecord.merge(records,workflow:[]),
                                     records:records,projects:[],rooms:[:],archived:[])
        let times = try #require(board.datesByID["red//m"])
        #expect(times.elapsed(stage:.completed,now:.now) == "33分55秒")
        let meta: [String:JSONValue] = [
            "created_at":.string("2026-12-20T01:00:00Z"),
            "submitted_at":.string("2026-12-20T01:30:00Z"),
            "history":.array([.object(["to":.string("blocked"),"ts":.string("2026-12-20T01:15:00Z")])])
        ]
        #expect(BoardDates.detail(meta,stage:.review).elapsed(stage:.review,now:.now) == "30分00秒")
        #expect(BoardDates.detail(meta,stage:.blocked).elapsed(stage:.blocked,now:.now) == "15分00秒")
        #expect(BoardDates.detail(meta,stage:.completed).finished == nil)
        let start = try #require(times.created)
        #expect(BoardDates(created:start).elapsed(stage:.active,now:start.addingTimeInterval(18421)) == "5:07:01")
        #expect(BoardDates(created:start).elapsed(stage:.completed,now:.now) == nil)
        #expect(BoardDates(created:start,finished:start.addingTimeInterval(-1)).elapsed(stage:.completed,now:.now) == nil)
    }

    @Test func voiceStageFilterRespectsRoomVisibilityAndClears() throws {
        var filter = TaskBoardFilter()
        filter.constraint = .stage(.review)
        #expect(try list(filter).groups.flatMap(\.rows).map(\.roomID) == ["!red:s"])
        #expect(try list(filter, archived:["!red:s"]).groups.isEmpty)
        filter.constraint = nil
        #expect(try list(filter).groups.flatMap(\.rows).count == 3)
    }

    @Test func dependencyLookupAlsoRequiresProjectWithinTeam() throws {
        let rows = try JSONDecoder().decode([TaskRecord].self,from:Data(records.utf8))
        let task = try #require(TaskRecord.merge(rows,workflow:[]).first)
        let other = try JSONDecoder().decode(TaskRecord.self,from:Data(#"{"team_id":"red","project_id":"other","task_id":"same"}"#.utf8))
        #expect(task.belongsToSameProject(as:rows[0]))
        #expect(!task.belongsToSameProject(as:rows[1]))
        #expect(!task.belongsToSameProject(as:other))
    }

    @Test func sameTaskIDAndSearchStayScopedWhenTogglingViews() throws {
        var filter = TaskBoardFilter()
        filter.search = " exec-37 "
        #expect(try list(filter).groups.flatMap(\.rows).map(\.roomID) == ["!blue:s"])
        filter.byProject = true
        #expect(filter.search.isEmpty)
        filter.selected = "red/p"
        #expect(try list(filter).groups.first?.rows.first?.roomID == "!red:s")
        filter.search = "mika"
        #expect(try list(filter).groups.isEmpty)
        filter.byProject = false
        #expect(filter.search == " exec-37 ")
        filter.byProject = true
        #expect(filter.selected == "red/p" && filter.search == "mika")
        filter.selected = "blue/p"
        #expect(try list(filter).groups.first?.rows.first?.roomID == "!blue:s")
        #expect(try list(filter,archived:["!blue:s"]).groups.isEmpty)
    }

    @Test func missingTimestampsUseTheLastRoomEventAndNeverSortAboveKnownDatesWhenAbsent() throws {
        let index = try JSONDecoder().decode([TaskRecord].self,from:Data(records.utf8))
        var room = ChatRoom(id:"!red:s")
        room.ingest([MatrixEvent(event_id:"$last",sender:"@u:s",type:"m.room.message",
                                 origin_server_ts:1_800_000_000_000,state_key:nil,redacts:nil,content:["body":.string("done")])])
        var filter = TaskBoardFilter()
        filter.byProject = true
        let listing = TaskBoardListing(filter:filter,tasks:TaskRecord.merge(index,workflow:[]),records:index,
                                       projects:[],rooms:[room.id:room],archived:[])
        #expect(listing.projects.map(\.id) == ["red/p","dev/","blue/p"])
        #expect(listing.projects.last?.date == nil)
    }

    @Test func transientWorkflowErrorsKeepExistingRowsButDeniedOrRemovedScopesDoNot() {
        #expect(TaskBoardFilter.mayUseCachedWorkflow(after:URLError(.networkConnectionLost)))
        #expect(TaskBoardFilter.mayUseCachedWorkflow(after:APIError.http(503,"")))
        #expect(!TaskBoardFilter.mayUseCachedWorkflow(after:APIError.http(403,"")))
        #expect(!TaskBoardFilter.mayUseCachedWorkflow(after:APIError.http(404,"")))
    }

    @Test func projectOrderUsesDatesAndKeepsUndatedProjectsLast() throws {
        var filter = TaskBoardFilter()
        filter.byProject = true
        let listing = try list(filter)
        #expect(listing.projects.map(\.id) == ["dev/","blue/p","red/p","red/empty"])
        #expect(listing.projects.first?.title == "独立任务 · dev")
        #expect(listing.groups.count == 3)
        filter.order = .oldest
        #expect(try list(filter).projects.map(\.id) == ["red/p","blue/p","dev/","red/empty"])
        filter.order = .name
        #expect(try list(filter).projects.filter { $0.id != "dev/" }.map(\.id) == ["red/empty","blue/p","red/p"])
        filter.search = "Beta"
        #expect(try list(filter).groups.map(\.id) == ["red/p"])
    }
}
