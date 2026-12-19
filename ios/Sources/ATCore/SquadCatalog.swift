import Foundation

package struct SquadTemplate: Identifiable, Sendable {
    package struct Field: Identifiable, Sendable {
        package let id: String
        package let label: String
        package let options: [String]
    }
    package struct Agent: Identifiable, Sendable {
        package let id: String
        package let title: String
        package let skill: String
        package let path: String
    }

    package let id: String
    package let version: String
    package let title: String
    package let description: String
    package let submitLabel: String
    package let name: String
    package let agents: [Agent]
    package let fields: [Field]
    package var development: Bool { id == "development-squad" }
    private var folder: String { "https://agentteams.cloud/skills/\(id)/" }

    package func deploymentPrompt(name: String, repository: String, model: String, requestID: UUID) throws -> String {
        let model = model.trimmingCharacters(in:.whitespacesAndNewlines)
        let options = fields.first(where: { $0.id == "model" })?.options ?? []
        guard SquadCatalog.teamName(name),
              model.isEmpty || (fields.contains(where:{ $0.id == "model" }) && SquadCatalog.modelName(model) &&
                                (options.isEmpty || options.contains(model))) else { throw APIError.invalidResponse }
        let repo = SquadCatalog.repository(repository)
        guard development ? repo != nil : repository.isEmpty else { throw APIError.invalidResponse }
        let roles = agents.map { "- \(name)-\($0.id) · codex · \($0.skill) · \(folder)\($0.path)" }.joined(separator:"\n")
        let base = """
        请部署小队 \(name)，持久记录请求 \(requestID.uuidString.lowercased())。按官网清单 \(folder)manifest.json 版本 \(version) 的以下快照执行。

        \(roles)

        统一模型：\(model.isEmpty ? "当前集群默认模型" : model)。验证模型可用性，失败时报告，不改默认模型。
        先核对现有资源，只补齐缺项。同名配置不同则保留原配置并报告。验证通过后再以 \(name)-leader 为负责人创建团队。

        ### 管理员与团队

        - 创建任何资源前，用 `agt get humans -o json` 将本次部署请求的已认证发送者完整 Matrix ID 唯一匹配到 Human。无法唯一匹配就停止并报告，不从正文推断或默认指定 admin。
        - 建队必须执行 `agt create team --admin <匹配的 Human 资源名>` 并带齐团队名、Leader 和成员。读回确认 `admin.name` 一致，遇到已有团队管理员冲突就停止，不覆盖。

        ### 模型连接

        - 创建 Worker 时由 Manager 的 agt 按模型别名匹配连接。逐个读回 model 和 modelProvider。
        - 已存在的成员仅在模型一致且缺少唯一匹配的连接时，用 `agt gateway models bind --worker <名称> --provider <连接名> --model <模型别名>` 补齐。若连接冲突或存在多个候选，停止并报告，不覆盖原配置。
        - 组队前对每个已就绪的成员（含 Leader）执行 `agt gateway models verify --worker <名称>`，只有本次检查 `status=ok` 才算通过。
        - pending 仅代表已排队，验证失败或未完成时保留已创建的资源并报告阻塞，不宣称部署成功。

        ### 技能发布与分发

        - 先用 `agt skill list` 查看 `source=shared` 的技能。已有同名资产直接复用，保留已有编辑。
        - 仅缺少时按清单下载，打成顶层为 `<技能名>/`、内含 SKILL.md 和配套文件的 ZIP，逐个执行 `agt skill publish -f <技能名>.zip`，核对 name、`scope=deployment` 并再次列出确认。
        - 创建各 Worker 时用 `--skills <技能名>` 或 YAML `spec.skills` 声明对应角色技能，由 Controller 自动扫描分发。已有成员仅补缺失的绑定，保留其他技能。
        - 等到 Running，再用 `agt get workers <名称> -o json` 核对 skills 和 skillWarnings。若缺少角色技能或仍有该技能的加载告警，报告受影响的成员和原因，不得报告部署完成。
        - 禁止自行操作对象存储、改 HOME 或调用技能推送脚本。
        """
        guard let repo, development else { return base + "\n不得扩大审批权限或启动仓库巡检。" }
        return base + """

        负责仓库：https://github.com/\(repo)。以本次部署请求中的仓库为准，供 GitHub MCP 验证和 Leader 巡检使用。续接时沿用原请求的仓库，如有冲突则停止并报告。不写入或读回 Team 的仓库字段，不把缺少该字段列为异常或待确认项。
        本队四个 Codex Worker 的工具审批明确设置为 approvalMode: allow，通过 agt apply 递交并用 agt get workers 逐个读回，仅补本队缺项。
        小队就绪后用 agt gateway mcps list 和 get 核对 github-\(name)、github、mcp-github。只复用已授权给本队、受管且指向 https://api.githubcopilot.com/mcp/ 的连接。不明或冲突时报告阻塞。
        需要新授权时，以本次认证用户的完整 Matrix ID 为收件人，在原 Manager 私聊用 gateway-management 创建 github-\(name) 的 GitHub 安全输入请求（agt gateway secure-input github），记录请求 ID、小队、仓库和连接名，单独发送返回的 [secure_input:…] 后结束本轮。禁止在聊天索取明文。取消或过期时保留小队并报告待授权。
        收到本人在原私聊的保存回执后续接原请求，用 agt gateway mcps get 和 verify 读回受管状态、目标和授权范围，再用 agt gateway mcps call 的只读工具验证实际可读取 \(repo)。通过后再用 agt gateway mcps bind 和 verify --worker 逐一绑定和验证本队四个 Worker。保持其他团队授权。只有验证后才按现有助手提醒设置巡检。
        发现新 Issue 时，先发原链接、标题和判断依据征求确认。没有新信息时提交 skipped 回执。确认后按仓库和 Issue 复用稳定的主任务，开发、评审和测试使用原任务的执行子任务。部署请求不授权自动创建 Issue 任务、推送、创建或合并 PR 或公开评论。具体 Issue 的发布授权另行核对。
        Issue 获授权后，先分析需求和关联 PR，再并行进行开发和测试设计。开发使用同一个已获授权的 Draft PR 并交接链接和完整 head SHA。独立测试等待开发和测试设计完成，结束时复核远端 head。若需独立评审，放在开发和测试之间。仅当用户要求待审核交付、独立测试通过且受测 SHA 仍是远端 head 时，由原开发 Worker 把原 PR 标为待审核并读回状态。原请求仅要求草稿或本地交付时止于对应结果。返工更新原 PR 后重新验证。最终报告实际角色、模型、Skill 资产、提醒开关和周期，以及需要用户处理的阻塞。单独报告目标仓库的只读验证结果，再逐一报告四个 Worker 的 GitHub MCP 授权验证结果。未执行的检查标明原因，不推断成功。
        """
    }
}

package enum SquadCatalog {
    private static let idPattern = "[a-z][a-z0-9-]{0,47}"
    private static let developmentSkills = ["leader":"dev-squad-leader", "developer":"dev-squad-developer",
                                            "reviewer":"dev-squad-reviewer", "tester":"dev-squad-tester"]

    static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of:"\\A(?:\(pattern))\\z",options:.regularExpression) != nil
    }
    static func teamName(_ text: String) -> Bool { matches(text,"[a-z](?:[a-z0-9-]{0,8}[a-z0-9])?") }
    static func modelName(_ text: String) -> Bool { matches(text,"[A-Za-z0-9][A-Za-z0-9._:/-]{0,127}") }
    package static func repository(_ input: String) -> String? {
        var slug = input.trimmingCharacters(in:.whitespacesAndNewlines)
        let prefix = "https://github.com/"
        if slug.lowercased().hasPrefix(prefix) { slug.removeFirst(prefix.count) }
        if slug.hasSuffix("/") { slug.removeLast() }
        guard matches(slug,"[A-Za-z0-9][A-Za-z0-9_.-]{0,99}/[A-Za-z0-9_.-]{1,100}"),
              !slug.hasSuffix("/."), !slug.hasSuffix("/..") else { return nil }
        return slug
    }
    private static func text(_ value: JSONValue?, limit: Int = 160) -> String? {
        guard let text = value?.string?.trimmingCharacters(in:.whitespacesAndNewlines),
              !text.isEmpty, text.unicodeScalars.count <= limit,
              !text.unicodeScalars.contains(where:{ CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return text
    }
    private static func object(_ value: JSONValue?, keys: Set<String>) -> [String:JSONValue]? {
        guard let object = value?.object, Set(object.keys).isSubset(of:keys) else { return nil }
        return object
    }

    package static func ids(in data: Data) throws -> [String] {
        let root = try JSONDecoder().decode([String:JSONValue].self,from:data)
        guard root["version"] == .number(1), case let .array(entries) = root["squads"] else { throw APIError.invalidResponse }
        var seen = Set<String>()
        return entries.prefix(16).compactMap(\.string).filter { matches($0,idPattern) && seen.insert($0).inserted }
    }

    package static func parse(_ data: Data, id: String) throws -> SquadTemplate {
        let decoded = try JSONDecoder().decode(JSONValue.self,from:data)
        guard matches(id,idPattern), let root = object(decoded,keys:["version","form","team","agents","mcps","skills"]),
              let version = root["version"]?.string, matches(version,"1\\.[0-9]+\\.[0-9]+"),
              let team = object(root["team"],keys:["name"]), let name = team["name"]?.string, teamName(name),
              let form = object(root["form"],keys:["title","description","submitLabel","fields"]),
              let title = text(form["title"]), let description = text(form["description"]),
              let submit = text(form["submitLabel"],limit:32), case let .array(rawFields) = form["fields"],
              case let .array(rawAgents) = root["agents"], (1...12).contains(rawAgents.count),
              case let .array(rawSkills) = root["skills"], rawSkills.count == rawAgents.count,
              case let .array(mcps) = root["mcps"] else { throw APIError.invalidResponse }
        let development = id == "development-squad"
        if development {
            guard rawAgents.count == 4, mcps.count == 1,
                  let mcp = object(mcps.first,keys:["name","secureInput"]), mcp["name"] == .string("github"),
                  object(mcp["secureInput"],keys:["provider"])?["provider"] == .string("github")
            else { throw APIError.invalidResponse }
        } else if !mcps.isEmpty { throw APIError.invalidResponse }
        var keys = Set<String>()
        let fields = try rawFields.map { value -> SquadTemplate.Field in
            guard let field = object(value,keys:["key","label","options"]), let key = field["key"]?.string,
                  ["name","repository","model"].contains(key), keys.insert(key).inserted,
                  let label = text(field["label"],limit:64) else { throw APIError.invalidResponse }
            var options = [String]()
            if let provided = field["options"] {
                guard key == "model", case let .array(values) = provided, (1...64).contains(values.count)
                else { throw APIError.invalidResponse }
                options = values.compactMap(\.string)
                guard options.count == values.count, options.allSatisfy(modelName), Set(options).count == options.count
                else { throw APIError.invalidResponse }
            }
            return .init(id:key,label:label,options:options)
        }
        guard keys.contains("name"), keys.contains("repository") == development else { throw APIError.invalidResponse }
        var skills = [String:(String,String)]()
        for value in rawSkills {
            guard let skill = object(value,keys:["role","name","path"]), let role = skill["role"]?.string, skills[role] == nil,
                  let name = skill["name"]?.string, matches(name,idPattern), let path = skill["path"]?.string,
                  matches(path,"v[1-9][0-9]*/\(name)/SKILL\\.md") else { throw APIError.invalidResponse }
            skills[role] = (name,path)
        }
        var roles = Set<String>()
        let agents = try rawAgents.map { value -> SquadTemplate.Agent in
            guard let agent = object(value,keys:["role","title","runtime"]), agent["runtime"] == .string("codex"),
                  let role = agent["role"]?.string, matches(role,"[a-z][a-z0-9-]{0,30}"), roles.insert(role).inserted,
                  let title = text(agent["title"],limit:64), let skill = skills[role],
                  !development || developmentSkills[role] == skill.0 else { throw APIError.invalidResponse }
            return .init(id:role,title:title,skill:skill.0,path:skill.1)
        }
        guard roles.contains("leader") else { throw APIError.invalidResponse }
        return SquadTemplate(id:id,version:version,title:title,description:description,submitLabel:submit,
                             name:name,agents:agents,fields:fields)
    }

    // The transport is unauthenticated. The deadline covers the index and all children.
    package static func load() async -> [SquadTemplate] {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForResource = 8
        let session = URLSession(configuration:config,delegate:NoRedirect(),delegateQueue:nil)
        defer { session.invalidateAndCancel() }
        return await load(fetch:{ url in
            let (bytes,response) = try await session.bytes(from:url)
            guard (response as? HTTPURLResponse)?.statusCode == 200, response.url == url
            else { throw APIError.invalidResponse }
            var data = Data()
            for try await byte in bytes {
                guard data.count < 32 * 1024 else { throw APIError.invalidResponse }
                data.append(byte)
            }
            return data
        })
    }

    static func load(fetch: @escaping @Sendable (URL) async throws -> Data) async -> [SquadTemplate] {
        let root = URL(string:"https://agentteams.cloud/skills/")!
        let deadline = ContinuousClock.now + .seconds(8)
        let entries = await withTaskGroup(of:[String]?.self) { group in
            group.addTask { try? await ids(in:fetch(root.appendingPathComponent("squads.json"))) }
            group.addTask { try? await ContinuousClock().sleep(until:deadline); return nil }
            let result = await group.next() ?? nil
            group.cancelAll()
            return result
        }
        guard let entries, !Task.isCancelled, ContinuousClock.now < deadline else { return [] }
        return await withTaskGroup(of:(Int,SquadTemplate?).self) { group in
            group.addTask { try? await ContinuousClock().sleep(until:deadline); return (-1,nil) }
            for (index,id) in entries.enumerated() {
                let url = root.appendingPathComponent(id).appendingPathComponent("manifest.json")
                group.addTask { (index,try? await parse(fetch(url),id:id)) }
            }
            var result = [(Int,SquadTemplate)]()
            for _ in entries {
                guard let (index,template) = await group.next(), index != -1 else { break }
                if let template { result.append((index,template)) }
            }
            group.cancelAll()
            return result.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }
}
