package org.agentteams.mobile.core

import java.util.UUID
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.runTest
import kotlin.test.assertTrue

import org.junit.Test
import kotlin.test.assertEquals
import kotlin.test.assertFails
import kotlin.test.assertFailsWith


class SquadProtocolTest {
    @Test fun directoryUsesItsFirstSixteenEntriesAndRejectsUnsafeIds() {
        val source = """{"version":1,"squads":["../bad","docs","docs","http://example.invalid","Dev","a","b","c","d","e","f","g","h","i","j","k","later"]}"""
        assertEquals(listOf("docs","a","b","c","d","e","f","g","h","i","j","k"), SquadCatalog.ids(source))
        assertFails { SquadCatalog.ids("""{"version":2,"squads":["docs"]}""") }
    }

    @Test fun catalogKeepsValidTemplatesInIndexOrderAfterAnIndependentFailure() = runTest {
        val entries = SquadCatalog.load { url, _ ->
            when (url) {
                "https://agentteams.cloud/skills/squads.json" -> """{"version":1,"squads":["first","missing","second","invalid"]}"""
                "https://agentteams.cloud/skills/first/manifest.json" -> { delay(30); manifest }
                "https://agentteams.cloud/skills/second/manifest.json" -> manifest
                "https://agentteams.cloud/skills/invalid/manifest.json" -> """{"version":"9.3.0"}"""
                else -> throw ApiException(404,"missing")
            }
        }
        assertEquals(listOf("first","second"),entries.map { it.id })
        assertTrue(SquadCatalog.load { _, _ -> throw ApiException(404,"missing") }.isEmpty())
    }

    @Test fun multiRoleDeploymentDoesNotTurnIntoIndentedCodeBlocks() {
        val template = SquadTemplate("debate-squad","1.0.1","辩论赛","","","debate-cup",
            listOf("leader","pro","con").map { SquadTemplate.Agent(it,it,it,"v1/$it/SKILL.md") }, emptyList())
        val prompt = template.deploymentPrompt("debate-cup","","",UUID.randomUUID())
        assertTrue(prompt.startsWith("请部署小队 debate-cup"))
        assertEquals("debate-cup", SquadCatalog.deploymentTeam(prompt))
        assertEquals("debate-cup", SquadCatalog.deploymentTeam("            $prompt"))
        assertEquals(null, SquadCatalog.deploymentTeam("请部署小队 debate-cup"))
        assertEquals(null, SquadCatalog.deploymentTeam(prompt.replace("agentteams.cloud", "example.com")))
        assertEquals(3, prompt.lines().count { it.startsWith("- debate-cup-") })
        assertTrue(prompt.lines().none { it.startsWith("    ") })
    }

    @Test fun ordinaryTemplateAllowsOnlyListedModelAndNoGitHubInstructions() {
        val template = SquadCatalog.parse(manifest,"docs")
        val id = UUID.fromString("00000000-0000-4000-8000-000000000001")
        val prompt = template.deploymentPrompt("team-1","","codex/gpt-5",id)
        assertTrue("team-1-leader · codex · docs-leader · https://agentteams.cloud/skills/docs/v1/docs-leader/SKILL.md" in prompt)
        assertTrue("github" !in prompt)
        assertTrue("### 模型连接" in prompt)
        assertTrue("agt get humans -o json" in prompt)
        assertTrue("agt create team --admin" in prompt)
        assertTrue("agt gateway models verify --worker" in prompt)
        assertTrue("source=shared" in prompt)
        assertTrue("--skills" in prompt)
        assertTrue("skillWarnings" in prompt)
        assertTrue("不得报告部署完成" in prompt)
        assertTrue("push-worker-skills.sh" !in prompt)
        assertFailsWith<IllegalArgumentException> { template.deploymentPrompt("team-1","","unlisted",id) }
        assertFailsWith<IllegalArgumentException> { SquadCatalog.parse(manifest.replace("v1/docs-leader","../docs-leader"),"docs") }
    }

    private val manifest = """
        {"version":"1.3.0","form":{"title":"部署文档小队","description":"发布文档","submitLabel":"部署","fields":[{"key":"name","label":"小队"},{"key":"model","label":"模型","options":["codex/gpt-5"]}]},"team":{"name":"docs"},"agents":[{"role":"leader","title":"负责人","runtime":"codex"}],"mcps":[],"skills":[{"role":"leader","name":"docs-leader","path":"v1/docs-leader/SKILL.md"}]}
    """.trimIndent()
}
