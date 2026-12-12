import Foundation
import ATCore

@MainActor func checkAssignments() throws {
    let room = "!task:s",source = "!source:s"
    let store = Workspace(restore:false)
    let sender = "@coordinator:s"
    let task = WorkItemRecord(["task_id":.string("node"),"team_id":.string("team"),"assigned_to":.string("worker"),
                               "main_task_id":.string("parent"),"project_id":.string("p"),"title":.string("准备报告"),
                               "status":.string("submitted"),"room_id":.string("room:" + room),"source_room_id":.string("room:" + source)])
    var another = task.raw
    another["team_id"] = .string("sibling")
    another["room_id"] = .string("!other:s")
    another["source_room_id"] = .string("!other-source:s")
    store.tasks = [another,task.raw]
    store.workers = [["matrixUserID":.string(sender)]]
    let ref = String(repeating:"a",count:64)
    func delivery(_ warning:Bool = false,team:String = "team",version:String? = nil) throws -> ChatMessage {
        let file:Object = ["name":.string("报告/摘要.md"),"kind":.string("output"),"taskId":.string("node"),
            "version":.string(version ?? ref),"artifactId":.string(ref),"team":.string(team),"sensitive":.bool(warning)]
        var channel = ChatRoom(id:room)
        channel.ingest([try sampleEvent("$file",1,["org.agentteams.task_artifact":.object(file),
            "body":.string("报告/摘要.md"),"filename":.string("摘要.md"),"url":.string("mxc://s/file"),
            "msgtype":.string(warning ? "m.notice" : "m.file")],from:sender)])
        return channel.messages[0]
    }
    let normal = try delivery(), warning = try delivery(true)
    let delivered = store.chatFile(normal,in:room)!
    precondition(delivered.task?.id == task.id && delivered.path == "报告/摘要.md" && delivered.copyDirectory == "任务文件/")
    precondition(store.chatFile(normal,in:source)?.task?.id == task.id)
    precondition(store.chatFile(normal,in:"!unrelated:s")?.id == "mxc://s/file")
    precondition(warning.media == nil && store.chatFile(warning,in:room)?.sensitive == true)
    let unpinned = try delivery(true,version:"wrong"),foreignFile = try delivery(true,team:"sibling")
    precondition(store.chatFile(unpinned,in:room) == nil && store.chatFile(foreignFile,in:room) == nil)
    precondition(store.chatFile(warning,in:"!unrelated:s") == nil)
    print("PASS · one task file for dual projection, pinned warning, wrong-team rejection and preserved Matrix fallback")
    func notice(from:String = "@coordinator:s",root:String = "parent",project:String = "p") throws -> ChatMessage {
        let control:Object = ["kind":.string("task_assigned"),"task_id":.string("node"),"main_task_id":.string(root),
                              "project_id":.string(project),"dispatch_mode":.string("automatic")]
        let meta:Object = ["sender_id":.string(sender),"agent_matrix_user_id":.string("@worker:s"),
                           "teamharness_coordination":.object(control)]
        var channel = ChatRoom(id:room)
        channel.ingest([try sampleEvent("$a",1,["body":.string("请准备报告并提交。"),
            "org.agentteams.coordination":.object(["channel_meta":.object(meta)])],from:from)])
        return channel.messages[0]
    }
    let message = try notice()
    precondition(store.linkedTask(message,in:room)?.id == task.id)
    precondition(store.linkedTask(message,in:source)?.id == task.id)
    precondition(store.linkedTask(message,in:"!unrelated:s") == nil)
    let foreign = try notice(from:"@coordinator:elsewhere")
    let wrongRoot = try notice(root:"other")
    let wrongProject = try notice(project:"other")
    precondition(store.linkedTask(foreign,in:room) == nil)
    precondition(store.linkedTask(wrongRoot,in:room) == nil)
    precondition(store.linkedTask(wrongProject,in:room) == nil)
    let main = WorkItemRecord(["task_id":.string("parent"),"team_id":.string("team"),"project_id":.string("p"),
                               "task_kind":.string("main"),"status":.string("in_progress")])
    var done = task.raw
    done["task_id"] = .string("done")
    done["status"] = .string("completed")
    let rows = [task,WorkItemRecord(done),WorkItemRecord(another)]
    let progress = AssignmentProgress(task:main,records:rows,complete:true)
    precondition(progress.done == 1 && progress.total == 2 && progress.current?.stage == "待验收")
    precondition(AssignmentProgress(task:main,records:rows,complete:false).total == nil)
    precondition(AssignmentProgress(task:task,records:rows,complete:true).total == nil)
    func state(_ item:WorkItemRecord,_ status:String) -> WorkItemRecord {
        var raw = item.raw
        raw["status"] = .string(status)
        return WorkItemRecord(raw)
    }
    let preserved = [state(task,"blocked"),WorkItemRecord(done)]
    for status in ["cancelled","canceled","completed","failed","error"] {
        let closed = AssignmentProgress(task:state(main,status),records:preserved,complete:true)
        precondition(closed.current == nil && closed.done == 1 && closed.total == 2)
    }
    precondition(preserved[0].stage == "受阻")
    let allDone = [WorkItemRecord(done)]
    precondition(AssignmentProgress(task:main,records:allDone,complete:true).awaitingReview)
    precondition(!AssignmentProgress(task:main,records:allDone,complete:false).awaitingReview)
    precondition(!AssignmentProgress(task:state(main,"cancelled"),records:allDone,complete:true).awaitingReview)
    let active = state(WorkItemRecord(done),"running")
    precondition(AssignmentProgress(task:main,records:[active,task],complete:true).current?.id == task.id)
    precondition(AssignmentProgress(task:main,records:[state(task,"unknown"),active],complete:true).current?.id == active.id)
    var waiting = state(task,"prepared").raw
    waiting["depends_on"] = .array([.string("done")])
    precondition(AssignmentProgress(task:main,records:[WorkItemRecord(waiting)],complete:false).current == nil)
    precondition(AssignmentProgress(task:main,records:[WorkItemRecord(waiting)] + allDone,complete:true).current?.stage == "待开始")
    print("PASS · closed tasks retain progress without suggesting work, pending steps respect dependencies and review needs a known total")
    store.matrix.rooms[room] = ChatRoom(id:room)
    store.matrix.rooms[source] = ChatRoom(id:source)
    store.openRoom(room)
    store.openTask(task)
    precondition(store.work.task == task.id)
    store.goBack()
    precondition(store.selected == room)
    store.openRoom(task.sourceRoom)
    precondition(store.selected == source)
    store.goBack()
    precondition(store.selected == room)
    print("PASS · task assignment metadata, exact scope, source room return and incomplete progress denominator")
}
