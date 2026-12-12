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
