package org.agentteams.mobile

import android.text.SpannableStringBuilder
import android.text.Spanned
import android.text.TextPaint
import android.text.style.ClickableSpan
import android.text.style.URLSpan
import android.view.View
import androidx.compose.runtime.staticCompositionLocalOf
import io.noties.markwon.core.spans.CodeBlockSpan
import io.noties.markwon.core.spans.CodeSpan
import org.agentteams.mobile.core.ChatMessage
import org.agentteams.mobile.core.obj
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonPrimitive

internal val LocalMessageMentions = staticCompositionLocalOf<MessageMentions?> { null }

internal class MessageMentions(
    private val members: Map<String, String>,
    message: ChatMessage,
    val open: (String) -> Unit,
) {
    private val explicit = (message.content.obj("m.mentions")?.get("user_ids") as? JsonArray).orEmpty()
        .mapNotNull { (it as? JsonPrimitive)?.takeIf(JsonPrimitive::isString)?.content }
        .toSet()

    private fun resolve(token: String): String? {
        if (':' in token) return token.takeIf { it in members || it in explicit }
        fun matches(id: String) = id.startsWith("$token:") || members[id] == token.removePrefix("@")
        return explicit.filter(::matches).ifEmpty { members.keys.filter(::matches) }.singleOrNull()
    }

    fun hasMention(text: String): Boolean = pattern.findAll(text).any { resolve(it.value) != null }

    fun render(source: Spanned, blue: Int): Spanned {
        val result = SpannableStringBuilder(source)
        for (match in pattern.findAll(source).toList().asReversed()) {
            val (start, end) = match.range.first to match.range.last + 1
            val word = source.subSequence(0, start).takeLastWhile { !it.isWhitespace() }
            if ("://" in word || source.getSpans(start, end, Any::class.java).any {
                    it is ClickableSpan || it is URLSpan || it is CodeSpan || it is CodeBlockSpan
                }) continue
            val id = resolve(match.value) ?: continue
            val name = members[id]?.takeIf { it.isNotBlank() && it != id } ?: id.substringAfter('@').substringBefore(':')
            val label = "@" + name.trimStart('@')
            result.replace(start, end, label)
            result.setSpan(object : ClickableSpan() {
                override fun onClick(widget: View) = open(id)
                override fun updateDrawState(ds: TextPaint) {
                    ds.color = blue
                    ds.isUnderlineText = false
                }
            }, start, start + label.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        }
        return result
    }

    private companion object {
        val pattern = Regex("""(?<![\p{L}\p{N}._/])@[\w.=+/\-]*[\w=+/\-](?::(?:\[[0-9A-Fa-f:]+\]|[a-zA-Z0-9.-]*[a-zA-Z0-9])(?::[0-9]+)?)?(?![\w:=+/\-]|\.\w)""")
    }
}
