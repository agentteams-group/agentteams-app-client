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
        val roles = agents.joinToString("\n") { "$name-" + it.role + " · codex · " + it.skill + " · " + folder + it.path }
        val modelName = chosen.ifEmpty { "当前集群默认模型" }
        val base = """
            请部署小队 $name，持久记录请求 $requestId。按官网清单 $manifestUrl 版本 $version 的以下快照执行。
            $roles
            统一模型：$modelName。验证模型可用性，失败时报告，不改默认模型。
            先核对现有资源，只补齐缺项。同名配置不同则保留原配置并报告。按快照从官网地址下载缺失的角色技能，先用 agt skill publish 发布到部署级资产，核对 scope=deployment 并读回 SKILL.md。再用 worker-management 的 push-worker-skills.sh 向缺少对应技能的 Worker 分发并登记，检查 Worker 的 skills 和工作区文件。最后创建 Team，以 $name-leader 为负责人。逐项读回资产、角色、模型和技能，报告实际结果。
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
