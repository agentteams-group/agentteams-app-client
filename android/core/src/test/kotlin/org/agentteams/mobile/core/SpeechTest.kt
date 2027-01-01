package org.agentteams.mobile.core

import java.nio.file.Files
import kotlin.math.PI
import kotlin.math.sin
import kotlin.test.*
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer

class SpeechTest {
    @Test fun deviceSnapshotsKeepInterruptedChatAsDraftOnly() {
        val progress = DeviceDictation().update("第一").update("第一段").update(null).update(" ")
        assertEquals("第一段" to false, progress.finish(null, false, true))
        assertEquals("第一段" to false, progress.finish("", false, true))
        assertNull(progress.finish(null, true, true))
        assertNull(DeviceDictation().finish(null, false, true))
        assertEquals("第一段完成" to true, progress.finish("第一段完成", false, true))
    }

    @Test fun cloudSpeechUsesAccountAuthAndMonoPcm() = runBlocking {
        MockWebServer().use { server ->
            val host = server.url("/").toString()
            val session = AccountSession(host,host,"fixture","@me:s")
            val api = ApiClient()
            server.enqueue(MockResponse().setBody("""{"text":"  调整第三页  "}"""))
            val audio = ShortArray(16000) { 513 }
            assertEquals("调整第三页",api.transcribeSpeech(session,audio))
            val request = server.takeRequest()
            assertEquals("/api/v1/speech?language=zh",request.path)
            assertEquals("Bearer fixture",request.getHeader("Authorization"))
            assertEquals("audio/wav",request.getHeader("Content-Type"))
            val body = request.body.readByteArray()
            assertEquals(32044,body.size)
            assertEquals("RIFF",body.decodeToString(0,4))
            assertEquals("data",body.decodeToString(36,40))
            assertContentEquals(byteArrayOf(1,2),body.copyOfRange(44,46))
            assertFailsWith<IllegalArgumentException> { speechWav(ShortArray(960001)) }
            server.enqueue(MockResponse().setBody("""{"text":"ok"}"""))
            api.transcribeSpeech(session.copy(matrix = "https://matrix.example.org"),audio)
            val split = server.takeRequest()
            assertEquals("Bearer fixture",split.getHeader("Authorization"))
            assertNull(split.getHeader("Cookie"))
        }
    }

    @Test fun featuresMatchDashboardWhisperExtractor() {
        val tone = ShortArray(16000) { (16384 * sin(2 * PI * it * 440 / 16000)).toInt().toShort() }
        val values = whisperFeatures(tone)
        assertEquals(80 * 3000, values.size)
        // Dashboard Transformers.js, Hann window, Slaney filters and 30 s zero padding.
        assertEquals(.98328f, values[0], .001f)
        assertEquals(.47127f, values[1], .001f)
        assertEquals(1.43820f, values[11 * 3000 + 9], .001f)
        assertEquals(1.29352f, values[12 * 3000 + 9], .001f)
        assertEquals(-.5618f, values.last(), .001f)
        assertTrue(whisperFeatures(ShortArray(8000)).all { it == -1.5f })
    }

    @Test fun transcriptionSegmentsKeepShortRecordingsAndSplitAtPauses() {
        val audio = ShortArray(960000) { 5000 }
        audio.fill(0, 460000, 470000)
        val parts = speechChunks(audio)
        assertTrue(parts.all { it.size <= 480000 })
        assertTrue(parts[0].size in 460000..470000)
        assertContentEquals(audio, parts.reduce { a, b -> a + b })
        assertEquals(1, speechChunks(ShortArray(480000)).size)
    }

    @Test fun modelDownloadHasNoCredentialsAndRejectsCorruptData() = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(MockResponse().setBody("not a model"))
            val s = AccountSession(server.url("/").toString(), server.url("/prefix/").toString(), "private", "@alice:s")
            val dir = Files.createTempDirectory("whisper").toFile()
            try {
                assertFailsWith<java.io.IOException> { ApiClient().downloadSpeechModel(ServerAddress(s.controller), dir) {} }
                val request = server.takeRequest()
                assertEquals("GET", request.method)
                assertTrue(request.path!!.startsWith("/prefix/onnx-community/whisper-tiny/resolve/ff41770/"))
                assertEquals(0L, request.bodySize)
                assertNull(request.getHeader("Cookie"))
                assertNull(request.getHeader("Authorization"))
                assertFalse(dir.walkTopDown().any { it.isFile })
            } finally { dir.deleteRecursively() }
        }
    }
}
