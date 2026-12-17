package org.agentteams.mobile.core

data class TeamDirectory(val summary: String, val people: List<Entry>, val agents: List<Entry>) {
    data class Entry(val name: String, val userId: String?, val role: String, val runtime: String = "", val intro: String = "")
}

private val runtimeLabels = mapOf(
    "codex" to "Codex",
    "hermes" to "Hermes",
    "openclaw" to "OpenClaw",
    "qwenpaw" to "QwenPaw",
    "copaw" to "CoPaw",
    "claudecode" to "Claude Code",
    "deepseek-harness" to "DeepSeek Harness",
    "openhuman" to "OpenHuman",
    "opencode" to "OpenCode",
)

// Match assigned skills, never infer a job from the team's or worker's name.
private val skillRoles = mapOf(
    "debate-squad-host" to "主持辩论，安排正反方发言并总结交锋要点。",
    "debate-squad-pro" to "正方辩手，负责立论、反问和结辩。",
    "debate-squad-con" to "反方辩手，负责质询、反驳和结辩。",
    "dev-squad-leader" to "协调研发任务，分配工作并验收交付。",
    "dev-squad-developer" to "负责功能开发和问题修复。",
    "dev-squad-reviewer" to "分析 Issue，梳理需求和影响范围。",
    "dev-squad-tester" to "设计测试用例，验证交付结果。",
)

fun Team.directory(room: Map<String, String>, workers: List<Assistant>, userId: String? = null): TeamDirectory {
    val refs = (members + workerMembers).filter { it.role != "human" }
    val lead = leaderName.ifBlank { refs.firstOrNull { it.role == "team_leader" }?.name.orEmpty() }
    val assigned = workers.filter { it.team.isNullOrBlank() || matches(it.team) }
    val names = (listOf(lead) + refs.map { it.name } + workerNames).filter { it.isNotBlank() }.toMutableSet()
    if (refs.isEmpty() && workerNames.isEmpty()) {
        assigned.filter { matches(it.team) || it.matrixUserID in room }.forEach { names.add(it.name) }
    }
    val roles = mutableSetOf<String>()
    val agents = names.map { name ->
        val ref = refs.firstOrNull { it.name == name }
        val worker = assigned.firstOrNull { it.name == name }
        val skills = worker?.skills.orEmpty().ifEmpty { ref?.skills.orEmpty() }
        roles.addAll(skills)
        val runtime = worker?.runtime.orEmpty().ifBlank { ref?.runtime.orEmpty() }
        val leader = name == lead
        val intro = when {
            leader && leaderResponsibilities.isNotBlank() -> leaderResponsibilities.trim()
            skills.isNotEmpty() -> skills.joinToString("  ") { skillRoles[it] ?: "技能 · $it" }
            leader -> "协调团队分工，跟进进度并验收成果。"
            else -> "执行分配的任务，汇报进度并提交成果。"
        }
        TeamDirectory.Entry(name, worker?.matrixUserID?.ifBlank { null } ?: ref?.matrixUserID,
            if (leader) "Leader" else "Worker", runtimeLabels[runtime] ?: runtime.ifBlank { "运行时未知" }, intro)
    }
    val humans = humanMembers + members.filter { it.role == "human" }
    val people = (listOfNotNull(admin) + humans).distinctBy { it.name }.map { member ->
        val id = member.matrixUserId ?: member.matrixUserID ?: userId?.substringAfter(':')?.let { "@${member.name}:$it" }
        TeamDirectory.Entry(room[id]?.takeIf { it.isNotBlank() && it != id } ?: member.name, id,
            if (member == admin) "团队管理员" else "")
    }
    val summary = description.trim().ifEmpty {
        when {
            roles.containsAll(listOf("debate-squad-host", "debate-squad-pro", "debate-squad-con")) -> "按技能分工 · 主持人组织正反双方围绕辩题展开辩论。"
            roles.containsAll(listOf("dev-squad-leader", "dev-squad-developer", "dev-squad-tester")) -> "按技能分工 · 协作完成功能开发、测试和交付。"
            else -> "暂无团队描述"
        }
    }
    return TeamDirectory(summary, people, agents)
}
