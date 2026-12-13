package org.agentteams.mobile.core

import java.nio.file.Files
import kotlin.math.PI
import kotlin.math.sin
import kotlin.test.*
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer

class SpeechTest {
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
                assertFailsWith<java.io.IOException> { ApiClient().speechModel(s, dir) {} }
                val request = server.takeRequest()
                assertEquals("GET", request.method)
                assertTrue(request.path!!.startsWith("/prefix/dashboard/speech/ff41770/models/onnx-community/whisper-tiny/"))
                assertEquals(0L, request.bodySize)
                assertNull(request.getHeader("Cookie"))
                assertNull(request.getHeader("Authorization"))
                assertFalse(dir.walkTopDown().any { it.isFile })
            } finally { dir.deleteRecursively() }
        }
    }
}
