import Foundation

package struct TaskAttempt: Identifiable, Sendable {
    package let id, title, assignee, status: String
    private let submission, review, previous, parent: String

    // Start at the current plan. Multiple replacement branches may share an earlier execution.
    package static func history(root: [String:JSONValue], current: Set<String>) -> [Self] {
        guard case let .array(plan) = root["tasks"], let archived = root["task_attempts"]?.object else { return [] }
        var seen = current.union(plan.compactMap { $0.object?["task_id"]?.string })
        var attempts: [Self] = []
        for node in plan.compactMap(\.object) {
            guard let active = node["task_id"]?.string, current.contains(active) else { continue }
            var prior = node["revision_of"]?.string ?? ""
            while let fields = archived[prior]?.object, seen.insert(prior).inserted,
                  prior.wholeMatch(of: #/[a-zA-Z0-9][a-zA-Z0-9._-]*/#) != nil,
                  fields["task_id"]?.string == prior, fields["task_kind"]?.string == "execution",
                  let status = fields["status"]?.string, ["blocked","revision"].contains(status),
                  let agent = fields["assigned_to"]?.string, !agent.isEmpty,
                  let submission = fields["submission_id"]?.string, !submission.isEmpty,
                  let review = fields["review_id"]?.string, !review.isEmpty {
                let previous = fields["revision_of"]?.string ?? ""
                attempts.append(Self(id:prior,title:fields["title"]?.string ?? "历史执行",assignee:agent,status:status,
                                     submission:submission,review:review,previous:previous,parent:fields["parent_task_id"]?.string ?? ""))
                prior = previous
            }
        }
        return attempts
    }

    package func matches(_ meta: [String:JSONValue], task: BoardTask) -> Bool {
        let result = meta["review"]?.object
        return meta["task_id"]?.string == id && meta["task_kind"]?.string == "execution" &&
            meta["main_task_id"]?.string == task.taskID && (parent.isEmpty || parent == task.taskID) &&
            (meta["parent_task_id"]?.string ?? task.taskID) == task.taskID &&
            meta["team_id"]?.string == task.teamID && (meta["project_id"]?.string ?? "") == task.projectID &&
            (meta["revision_of"]?.string ?? "") == previous && meta["status"]?.string == status &&
            meta["assigned_to"]?.string == assignee && meta["submission_id"]?.string == submission &&
            result?["submission_id"]?.string == submission && result?["review_id"]?.string == review &&
            result?["verdict"]?.string == "fail"
    }
}
