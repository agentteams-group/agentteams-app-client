package org.agentteams.mobile.core

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.*
import java.util.UUID

class SquadTemplate internal constructor(
    val id: String, val version: String, val title: String, val description: String, val submitLabel: String,
    val name: String, val agents: List<Agent>, val fields: List<Field>,
) {
    data class Agent(val role: String, val title: String, val skill: String, val path: String)
    data class Field(val key: String, val label: String, val options: List<String>)
    val development get() = id == "development-squad"

    fun deploymentPrompt(name: String, repository: String, model: String, requestId: UUID): String {
        val chosen = model.trim()
        val modelField = fields.firstOrNull { it.key == "model" }
        require(SquadCatalog.teamName(name) && (chosen.isEmpty() || modelField != null &&
            SquadCatalog.modelName(chosen) && (modelField.options.isEmpty() || chosen in modelField.options)))
        val repo = SquadCatalog.repository(repository)
        require(if (development) repo != null else repository.isEmpty())
        val folder = "https://agentteams.cloud/skills/$id/"
        val manifestUrl = folder + "manifest.json"
        val roles = agents.joinToString("\n            ") { "- $name-" + it.role + " · codex · " + it.skill + " · " + folder + it.path }
        val modelName = chosen.ifEmpty { "当前集群默认模型" }
        val base = """
            请部署小队 $name，持久记录请求 $requestId。按官网清单 $manifestUrl 版本 $version 的以下快照执行。

            $roles

            统一模型：$modelName。验证模型可用性，失败时报告，不改默认模型。
            先核对现有资源，只补齐缺项。同名配置不同则保留原配置并报告。验证通过后再以 $name-leader 为负责人创建团队。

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
        """.trimIndent()
        if (!development) return base + "\n不得扩大审批权限或启动仓库巡检。"
        return base + "\n" + """
            负责仓库：https://github.com/$repo。以本次部署请求中的仓库为准，供 GitHub MCP 验证和 Leader 巡检使用。续接时沿用原请求的仓库，如有冲突则停止并报告。不写入或读回 Team 的仓库字段，不把缺少该字段列为异常或待确认项。
            本队四个 Codex Worker 的工具审批明确设置为 approvalMode: allow，通过 agt apply 递交并用 agt get workers 逐个读回，仅补本队缺项。
            小队就绪后用 agt gateway mcps list 和 get 核对 github-$name、github、mcp-github。只复用已授权给本队、受管且指向 https://api.githubcopilot.com/mcp/ 的连接。不明或冲突时报告阻塞。
            需要新授权时，以本次认证用户的完整 Matrix ID 为收件人，在原 Manager 私聊用 gateway-management 创建 github-$name 的 GitHub 安全输入请求（agt gateway secure-input github），记录请求 ID、小队、仓库和连接名，单独发送返回的 [secure_input:…] 后结束本轮。禁止在聊天索取明文。取消或过期时保留小队并报告待授权。
            收到本人在原私聊的保存回执后续接原请求，用 agt gateway mcps get 和 verify 读回受管状态、目标和授权范围，再用 agt gateway mcps call 的只读工具验证实际可读取 $repo。通过后再用 agt gateway mcps bind 和 verify --worker 逐一绑定和验证本队四个 Worker。保持其他团队授权。只有验证后才按现有助手提醒设置巡检。
            发现新 Issue 时，先发原链接、标题和判断依据征求确认。没有新信息时提交 skipped 回执。确认后按仓库和 Issue 复用稳定的主任务，开发、评审和测试使用原任务的执行子任务。部署请求不授权自动创建 Issue 任务、推送、创建或合并 PR 或公开评论。具体 Issue 的发布授权另行核对。
            Issue 获授权后，先分析需求和关联 PR，再并行进行开发和测试设计。开发使用同一个已获授权的 Draft PR 并交接链接和完整 head SHA。独立测试等待开发和测试设计完成，结束时复核远端 head。若需独立评审，放在开发和测试之间。仅当用户要求待审核交付、独立测试通过且受测 SHA 仍是远端 head 时，由原开发 Worker 把原 PR 标为待审核并读回状态。原请求仅要求草稿或本地交付时止于对应结果。返工更新原 PR 后重新验证。最终报告实际角色、模型、Skill 资产、提醒开关和周期，以及需要用户处理的阻塞。单独报告目标仓库的只读验证结果，再逐一报告四个 Worker 的 GitHub MCP 授权验证结果。未执行的检查标明原因，不推断成功。
        """.trimIndent()
    }
}

object SquadCatalog {
    private val identifier = Regex("[a-z][a-z0-9-]{0,47}")
    private val developmentSkills = mapOf("leader" to "dev-squad-leader", "developer" to "dev-squad-developer",
        "reviewer" to "dev-squad-reviewer", "tester" to "dev-squad-tester")
    private val unauthenticated by lazy { ApiClient() }
    internal fun teamName(text: String) = text.matches(Regex("[a-z](?:[a-z0-9-]{0,8}[a-z0-9])?"))
    internal fun modelName(text: String) = text.matches(Regex("[A-Za-z0-9][A-Za-z0-9._:/-]{0,127}"))

    private val deploymentHeader = Regex(
        """请部署小队 ([a-z0-9-]+)，持久记录请求 [0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}。按官网清单 https://agentteams\.cloud/skills/[a-z0-9-]+/manifest\.json 版本 1\.\d+\.\d+ 的以下快照执行。"""
    )

    fun deploymentTeam(body: String): String? =
        deploymentHeader.matchEntire(body.substringBefore('\n').trim())?.groupValues?.get(1)?.takeIf(::teamName)

    fun repository(input: String): String? {
        val slug = input.trim().replaceFirst(Regex("^https://github\\.com/", RegexOption.IGNORE_CASE), "").removeSuffix("/")
        return slug.takeIf {
            it.matches(Regex("[A-Za-z0-9][A-Za-z0-9_.-]{0,99}/[A-Za-z0-9_.-]{1,100}")) &&
                !it.endsWith("/.") && !it.endsWith("/..")
        }
    }
    private fun JsonObject.copy(name: String, max: Int = 160): String =
        requireNotNull(text(name)?.trim()?.takeIf { it.isNotEmpty() && it.codePointCount(0,it.length) <= max && it.none(Char::isISOControl) })
    private fun JsonElement?.objectOf(vararg allowed: String): JsonObject {
        val result = requireNotNull(this as? JsonObject)
        require(result.keys.all { it in allowed })
        return result
    }
    private fun JsonObject.array(key: String) = requireNotNull(get(key) as? JsonArray)

    fun ids(source: String): List<String> {
        val root = json.parseToJsonElement(source).jsonObject
        require(root["version"] == JsonPrimitive(1))
        return root.array("squads").take(16).mapNotNull { value ->
            (value as? JsonPrimitive)?.takeIf { it.isString }?.content?.takeIf(identifier::matches)
        }.distinct()
    }

    fun parse(source: String, id: String): SquadTemplate {
        require(identifier.matches(id))
        val root = json.parseToJsonElement(source).objectOf("version","form","team","agents","mcps","skills")
        val version = requireNotNull(root.text("version")?.takeIf { it.matches(Regex("1\\.[0-9]+\\.[0-9]+")) })
        val team = requireNotNull(root["team"].objectOf("name").text("name")?.takeIf(::teamName))
        val form = root["form"].objectOf("title","description","submitLabel","fields")
        val development = id == "development-squad"
        val rawAgents = root.array("agents")
        val rawSkills = root.array("skills")
        val mcps = root.array("mcps")
        require(rawAgents.size in 1..12 && rawAgents.size == rawSkills.size)
        if (development) {
            require(rawAgents.size == 4 && mcps.size == 1)
            val mcp = mcps.single().objectOf("name","secureInput")
            require(mcp.text("name") == "github" && mcp["secureInput"].objectOf("provider").text("provider") == "github")
        } else require(mcps.isEmpty())
        val keys = mutableSetOf<String>()
        val fields = form.array("fields").map {
            val field = it.objectOf("key","label","options")
            val key = requireNotNull(field.text("key"))
            require(key in setOf("name","repository","model") && keys.add(key))
            val options = if ("options" in field) {
                require(key == "model")
                field.array("options").map { option ->
                    requireNotNull((option as? JsonPrimitive)?.takeIf { it.isString }?.content?.takeIf(::modelName))
                }.also { require(it.size in 1..64 && it.distinct().size == it.size) }
            } else emptyList()
            SquadTemplate.Field(key,field.copy("label",64),options)
        }
        require("name" in keys && ("repository" in keys) == development)
        val skills = mutableMapOf<String, Pair<String,String>>()
        for (raw in rawSkills) {
            val skill = raw.objectOf("role","name","path")
            val role = requireNotNull(skill.text("role"))
            val name = requireNotNull(skill.text("name")?.takeIf(identifier::matches))
            val path = requireNotNull(skill.text("path")?.takeIf { it.matches(Regex("v[1-9][0-9]*/$name/SKILL\\.md")) })
            require(skills.put(role,name to path) == null)
        }
        val roles = mutableSetOf<String>()
        val agents = rawAgents.map {
            val agent = it.objectOf("role","title","runtime")
            val role = requireNotNull(agent.text("role")?.takeIf { name -> name.matches(Regex("[a-z][a-z0-9-]{0,30}")) })
            require(agent.text("runtime") == "codex" && roles.add(role))
            val (skill,path) = requireNotNull(skills[role])
            require(!development || developmentSkills[role] == skill)
            SquadTemplate.Agent(role,agent.copy("title",64),skill,path)
        }
        require("leader" in roles)
        return SquadTemplate(id,version,form.copy("title"),form.copy("description"),form.copy("submitLabel",32),team,agents,fields)
    }

    suspend fun load(): List<SquadTemplate> = load(unauthenticated::squadManifest)

    internal suspend fun load(fetch: suspend (String,Long) -> String): List<SquadTemplate> {
        val root = "https://agentteams.cloud/skills/"
        val deadline = System.nanoTime() + 8_000_000_000L
        suspend fun <T> beforeDeadline(read: suspend (Long) -> T): T? {
            val remaining = (deadline - System.nanoTime()) / 1_000_000
            if (remaining <= 0) return null
            return withTimeoutOrNull(remaining) {
                try { read(remaining) } catch (error: CancellationException) { throw error } catch (_: Exception) { null }
            }
        }
        val entries = beforeDeadline { ids(fetch(root + "squads.json",it)) } ?: return emptyList()
        return coroutineScope {
            entries.map { id -> async { beforeDeadline { parse(fetch(root + id + "/manifest.json",it),id) } } }
                .awaitAll().filterNotNull()
        }
    }
}
