package org.agentteams.mobile

import android.content.ContextWrapper
import androidx.compose.foundation.layout.Column
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.*
import org.agentteams.mobile.core.*
import org.junit.Rule
import org.junit.Test

class ArtifactLocationTest {
    @get:Rule val compose = createComposeRule()

    @Test fun opensRenamedCopyFromTaskList() {
        val context = object : ContextWrapper(InstrumentationRegistry.getInstrumentation().targetContext) {
            override fun getApplicationContext() = this
            override fun getNoBackupFilesDir() = cacheDir.resolve("location-test")
        }
        MockWebServer().use { server ->
            val version = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
            server.dispatcher = object : Dispatcher() {
                override fun dispatch(request: RecordedRequest): MockResponse {
                    val path = request.requestUrl!!.encodedPath
                    return MockResponse().setBody(when {
                        path.endsWith("/tasks/t/files") -> """{"files":[{"name":"result.txt","size":3,"version":"$version","artifactId":"${"1".repeat(64)}"}]}"""
                        path.endsWith("/me") -> """{"name":"alice","permissionLevel":1}"""
                        path.endsWith("/alice/files") -> """{"entries":[{"path":"files/archive/new.txt","size":3}]}"""
                        path.endsWith("/archive/new.txt") -> return MockResponse().setHeader("Content-Type","text/plain").setBody("abc")
                        else -> return MockResponse().setResponseCode(404)
                    })
                }
            }
            server.start()
            val base = server.url("/").toString()
            val session = AccountSession(base, base, "test", "@alice:s")
            val vault = SessionVault(context)
            runBlocking { vault.save(session) }
            val model = AppViewModel(vault)
            compose.waitUntil(5000) { model.state.value.session != null }
            val task = BoardTask("dev//t", "t", "", "dev", "任务", "", "completed", "qa", null, null)
            compose.setContent { AppTheme { Column { ArtifactOrganizer(session, task, model, false) } } }
            fun awaitText(text: String) {
                compose.waitUntil(8000) { compose.onAllNodesWithText(text).fetchSemanticsNodes().isNotEmpty() }
            }
            val badge = "已保存，查看文件位置"
            compose.waitUntil(8000) { compose.onAllNodesWithContentDescription(badge).fetchSemanticsNodes().isNotEmpty() }
            compose.onNodeWithText("查找文件位置").assertDoesNotExist()
            compose.onNodeWithContentDescription(badge).performClick()
            awaitText("archive / new.txt")
            compose.onNodeWithText("archive / new.txt").performClick()
            awaitText("abc")
        }
    }
}
