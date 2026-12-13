@testable import ATCore
import Testing

private let mainTask = BoardTask(id:"blue//main",taskID:"main",projectID:"",teamID:"blue",title:"Test",
                                 projectTitle:"",status:"completed",assignee:"lead",roomID:nil,summary:nil)

private func execution(_ id: String, prior: String = "") -> JSONValue {
    .object(["task_id":.string(id),"task_kind":.string("execution"),"parent_task_id":.string("main"),
             "revision_of":.string(prior),"assigned_to":.string("worker"),"status":.string("blocked"),
             "submission_id":.string("sub"),"review_id":.string("review")])
}

@Test func attemptsFollowOnlyCurrentBranchesAndDeduplicateSharedPredecessors() {
    let root: [String:JSONValue] = [
        "tasks":.array([execution("left",prior:"second"),execution("right",prior:"first"),execution("other",prior:"unused")]),
        "task_attempts":.object(["first":execution("first"),"second":execution("second",prior:"first"),"unused":execution("unused")])
    ]
    #expect(TaskAttempt.history(root:root,current:["left","right"]).map(\.id) == ["second","first"])
    #expect(TaskAttempt.history(root:root,current:["right"]).map(\.id) == ["first"])
    #expect(TaskAttempt.history(root:root,current:["missing"]).isEmpty)
}

@Test func attemptsStopAtCyclesAndRejectActiveUnsafeOrMismatchedIDs() {
    for id in ["live","other","../old","a/b","wrong","", "x?y"] {
        let root: [String:JSONValue] = [
            "tasks":.array([execution("live",prior:id),execution("other")]),
            "task_attempts":.object([id:execution(id == "wrong" ? "different" : id)])
        ]
        #expect(TaskAttempt.history(root:root,current:["live"]).isEmpty)
    }
    let cycle: [String:JSONValue] = ["tasks":.array([execution("live",prior:"old")]),
                                     "task_attempts":.object(["old":execution("old",prior:"old")])]
    #expect(TaskAttempt.history(root:cycle,current:["live"]).map(\.id) == ["old"])
}

@Test func attemptsRequireMatchingScopeSubmissionAndReview() throws {
    let root: [String:JSONValue] = ["tasks":.array([execution("live",prior:"old")]),
                                    "task_attempts":.object(["old":execution("old")])]
    let attempt = try #require(TaskAttempt.history(root:root,current:["live"]).first)
    let review: [String:JSONValue] = ["submission_id":.string("sub"),"review_id":.string("review"),"verdict":.string("fail")]
    var meta = try #require(execution("old").object)
    meta["main_task_id"] = .string("main")
    meta["team_id"] = .string("blue")
    meta["review"] = .object(review)
    #expect(attempt.matches(meta,task:mainTask))
    for key in ["task_id","task_kind","main_task_id","parent_task_id","team_id","project_id","revision_of",
                "status","assigned_to","submission_id","review"] {
        var other = meta
        other[key] = .string("different")
        #expect(!attempt.matches(other,task:mainTask))
    }
    for key in review.keys {
        var other = meta
        other["review"] = .object(review.merging([key:.string("different")]) { _, value in value })
        #expect(!attempt.matches(other,task:mainTask))
    }
}

@Test func rejectedReviewDistinguishesBlockedFromRevision() {
    let entries = ["blocked","revision"].map { status in
        JSONValue.object(["ts":.number(1000),"action":.string("review_task"),"to":.string(status)])
    }
    #expect(TaskEvent.timeline(root:["history":.array(entries)],nodes:[:]).map(\.label) == ["要求返工","验收未通过 · 阻塞"])
}
