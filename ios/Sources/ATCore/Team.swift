import Foundation

public struct TeamList: Decodable, Sendable {
    public let teams: [Team]?
}

public struct Team: Decodable, Identifiable, Sendable, Equatable {
    public struct Admin: Decodable, Sendable, Equatable {
        public let name: String?
        public let matrixUserId: String?
    }
    public let name: String
    public let teamName: String?
    public let description: String?
    public let leaderResponsibilities: String?
    public let workerMembers: [Assistant]?
    public let members: [Assistant]?
    public let admin: Admin?
    public let leaderName: String?
    public let teamRoomID: String?
    public let leaderDMRoomID: String?
    public let workerNames: [String]?
    public let humanMembers: [JSONValue]?

    public func includes(human: String) -> Bool {
        guard !human.isEmpty else { return false }
        return admin?.name == human || humanMembers?.contains {
            $0.string == human || $0.object?["name"]?.string == human
        } == true
    }

    public var id: String { name }
    public var title: String { teamName?.isEmpty == false ? teamName! : name }

    public func isAdmin(name: String, userID: String) -> Bool {
        if let id = admin?.matrixUserId, !id.isEmpty { return id == userID }
        return !name.isEmpty && admin?.name == name
    }

    public func leaderRoom(name: String, userID: String, joined: Set<String>) -> String? {
        guard isAdmin(name: name, userID: userID), let id = leaderDMRoomID, joined.contains(id) else { return nil }
        return id
    }
}

package struct TeamDirectory {
    package struct Entry {
        package let name: String
        package let userID: String?
        package let role: String
        package var runtime = ""
        package var intro = ""
    }
    package let summary: String
    package let people: [Entry]
    package let agents: [Entry]
}

private let runtimeLabels = [
    "codex": "Codex",
    "hermes": "Hermes",
    "openclaw": "OpenClaw",
    "qwenpaw": "QwenPaw",
    "copaw": "CoPaw",
    "claudecode": "Claude Code",
    "deepseek-harness": "DeepSeek Harness",
    "openhuman": "OpenHuman",
    "opencode": "OpenCode",
]

// Match assigned skills, never infer a job from the team's or worker's name.
private let skillRoles = [
    "debate-squad-host": "主持辩论，安排正反方发言并总结交锋要点。",
    "debate-squad-pro": "正方辩手，负责立论、反问和结辩。",
    "debate-squad-con": "反方辩手，负责质询、反驳和结辩。",
    "dev-squad-leader": "协调研发任务，分配工作并验收交付。",
    "dev-squad-developer": "负责功能开发和问题修复。",
    "dev-squad-reviewer": "分析 Issue，梳理需求和影响范围。",
    "dev-squad-tester": "设计测试用例，验证交付结果。",
]

extension Team {
    package func directory(room: [String:String], workers: [Assistant], userID: String? = nil) -> TeamDirectory {
        let refs = ((members ?? []) + (workerMembers ?? [])).filter { $0.role != "human" }
        let lead = leaderName?.isEmpty == false ? leaderName : refs.first { $0.role == "team_leader" }?.name
        let assigned = workers.filter { ($0.team ?? "").isEmpty || $0.team == name || $0.team == teamName }
        var names = [lead].compactMap { $0 } + refs.map(\.name) + (workerNames ?? [])
        if refs.isEmpty && (workerNames ?? []).isEmpty {
            names += assigned.filter { !($0.team ?? "").isEmpty || room[$0.matrixUserID ?? ""] != nil }.map(\.name)
        }
        var seen = Set<String>()
        var roles = Set<String>()
        let agents = names.filter { !$0.isEmpty && seen.insert($0).inserted }.map { name in
            let ref = refs.first { $0.name == name }
            let worker = assigned.first { $0.name == name }
            let skills = worker?.skills?.isEmpty == false ? worker?.skills ?? [] : ref?.skills ?? []
            roles.formUnion(skills)
            let runtime = worker?.runtime?.isEmpty == false ? worker?.runtime ?? "" : ref?.runtime ?? ""
            let leader = name == lead
            let responsibility = leaderResponsibilities?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let intro: String
            if leader && !responsibility.isEmpty { intro = responsibility }
            else if !skills.isEmpty { intro = skills.map { skillRoles[$0] ?? "技能 · \($0)" }.joined(separator: "  ") }
            else { intro = leader ? "协调团队分工，跟进进度并验收成果。" : "执行分配的任务，汇报进度并提交成果。" }
            return TeamDirectory.Entry(name: name, userID: worker?.matrixUserID ?? ref?.matrixUserID,
                                       role: leader ? "Leader" : "Worker",
                                       runtime: runtimeLabels[runtime] ?? (runtime.isEmpty ? "运行时未知" : runtime), intro: intro)
        }

        let server = userID?.split(separator: ":", maxSplits: 1).dropFirst().first
        var people = [TeamDirectory.Entry]()
        seen.removeAll()
        func addHuman(_ name: String?, _ id: String?) {
            guard let name, !name.isEmpty, seen.insert(name).inserted else { return }
            let account = id ?? server.map { "@\(name):\($0)" }
            let display = account.flatMap { room[$0] } ?? ""
            people.append(.init(name: !display.isEmpty && display != account ? display : name,
                                userID: account, role: name == admin?.name ? "团队管理员" : ""))
        }
        addHuman(admin?.name, admin?.matrixUserId)
        for human in humanMembers ?? [] {
            let fields = human.object
            addHuman(human.string ?? fields?["name"]?.string, fields?["matrixUserId"]?.string ?? fields?["matrixUserID"]?.string)
        }
        for human in members ?? [] where human.role == "human" { addHuman(human.name, human.matrixUserID) }

        var summary = description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if summary.isEmpty {
            if roles.isSuperset(of: ["debate-squad-host", "debate-squad-pro", "debate-squad-con"]) {
                summary = "按技能分工 · 主持人组织正反双方围绕辩题展开辩论。"
            } else if roles.isSuperset(of: ["dev-squad-leader", "dev-squad-developer", "dev-squad-tester"]) {
                summary = "按技能分工 · 协作完成功能开发、测试和交付。"
            } else { summary = "暂无团队描述" }
        }
        return TeamDirectory(summary: summary, people: people, agents: agents)
    }
}
