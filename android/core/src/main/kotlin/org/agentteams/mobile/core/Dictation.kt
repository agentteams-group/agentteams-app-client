package org.agentteams.mobile.core

import kotlinx.coroutines.*
import kotlinx.serialization.json.*

fun ChatRoom.dictationContext(user: String, task: String?): JsonObject? {
    if (encrypted) return null
    val reply = messages.takeLast(12).lastOrNull {
        it.sender != user && it.content.text("msgtype") == "m.text" &&
            "org.agentteams.coordination" !in it.content && it.body.isNotBlank()
    }?.body.orEmpty().takeLast(80)
    val terms = when {
        Regex("核验|复测|验收|测试|QA|回归").containsMatchIn(reply) -> "复验、回归、验证、复测"
        Regex("发布|上线|部署|镜像").containsMatchIn(reply) -> "部署、构建、回滚、镜像"
        Regex("提交|合并|分支|评审").containsMatchIn(reply) -> "提交、合并、分支、评审"
        else -> ""
    }
    return buildJsonObject {
        put("language", "zh")
        chineseSpeechContext(user, task)?.forEach { (key, value) -> put(key, value) }
        put("focus", if (terms.isEmpty()) reply else "上文：" + reply.takeLast(56) + " 相关术语：" + terms)
    }
}

suspend fun ApiClient.correctDictation(session: AccountSession, text: String, context: JsonObject): String {
    val body = buildJsonObject {
        put("text", text)
        put("page", "chat")
        put("mode", "dictation")
        put("context", context)
    }
    val response = json.decodeFromString<NavigationAction>(
        controller(session, listOf("navigation", "resolve"), method = "POST", body = body))
    return response.correctedText?.takeIf { response.action == "draft" && it.isNotBlank() } ?: text
}

// Confined to the composer's scope. Only reuse a correction while its original
// transcript still matches. A final recognition may revise earlier words.
class LiveDictation(private val scope: CoroutineScope, private val correct: suspend (String) -> String) {
    private val parts = mutableListOf<Pair<String, String>>()
    private var pending: Job? = null
    private fun split(text: String): Pair<String, String> {
        var offset = 0
        val fixed = StringBuilder()
        for ((source, value) in parts) {
            if (!text.startsWith(source, offset)) break
            offset += source.length
            fixed.append(value)
        }
        return fixed.toString() to text.substring(offset)
    }

    fun preview(text: String) = split(text).let { it.first + it.second }

    private fun budget(tail: String) = maxOf(1, (tail.codePointCount(0, tail.length) + 49) / 50) * 1000L

    private suspend fun process(text: String) {
        var rest = split(text).second
        val start = text.length - rest.length
        var size = parts.sumOf { it.first.length }
        while (size > start) size -= parts.removeAt(parts.lastIndex).first.length
        while (rest.isNotEmpty()) {
            val segment = rest.take(240).dropLastWhile { it.isHighSurrogate() }
            if (segment.isEmpty()) break
            val phrase = segment.trim()
            val fixed = if (phrase.contains("MCB") || phrase.count { it in '㐀'..'鿿' } >= 2) {
                val result = try { correct(phrase) } catch (e: CancellationException) {
                    currentCoroutineContext().ensureActive()
                    phrase
                } catch (_: Exception) { phrase }
                currentCoroutineContext().ensureActive()
                segment.replaceFirst(phrase, result.ifBlank { phrase })
            } else segment
            parts.add(segment to fixed)
            rest = rest.substring(segment.length)
        }
    }

    private val incomplete = Regex("""(?:价(?:格)?|里|利|皮|MC?|诺|杰(?:特(?:哈|姆)?|米)?|多|诶(?:金(?:特(?:提(?:姆)?)?)?)?)$""")

    fun tick(text: String, render: () -> Unit) {
        val ready = text.replace(incomplete, "")
        val tail = split(ready).second
        if (pending?.isActive == true || tail.isBlank()) return
        pending = scope.launch {
            withTimeoutOrNull(budget(tail)) { process(ready) }
            render()
        }
    }

    suspend fun finish(text: String): String {
        val work = scope.launch {
            pending?.join()
            process(text)
        }
        try {
            withTimeoutOrNull(budget(split(text).second)) { work.join() }
            return preview(text)
        } finally {
            work.cancel()
            cancel()
        }
    }

    fun cancel() { pending?.cancel() }
}
