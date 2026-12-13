package org.agentteams.mobile.core

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*

private const val FILE_REFS = "com.agentteams.file_refs"
private const val MARKER = "\n\n引用的工作空间文件（请读取这些指定文件，不要重新选择文件）：\n"
const val MAX_FILE_REFS = 20

@Serializable data class FileReference(val name: String, val key: String, val size: Long? = null, val workspace: Scope? = null) {
    @Serializable data class Scope(val kind: String, val ownerName: String)

    fun belongsTo(team: Team?) = pathFor(team) != null

    fun pathFor(team: Team?): List<String>? {
        if (team == null || workspace != Scope("team", team.name)) return null
        val root = "teams/${team.title}/shared/"
        if (!key.startsWith(root) || name.length > 256 || key.substringAfterLast('/') != name) return null
        val path = key.removePrefix(root).split('/')
        return path.takeIf { parts -> parts.all {
            it.isNotBlank() && it != "." && it != ".." && '\\' !in it && it.none(Char::isISOControl)
        } }
    }
}

fun JsonObject.withReferences(refs: List<FileReference>): JsonObject {
    if (refs.isEmpty()) return this
    require(refs.size <= MAX_FILE_REFS)
    return JsonObject(this + (FILE_REFS to buildJsonObject { put("refs", json.encodeToJsonElement(refs)) }))
}

// Dashboard also appends a machine-readable suffix for runtimes that only consume Matrix body.
private fun List<FileReference>.suffix() = joinToString("\n", prefix = MARKER) { ref ->
    val scope = ref.workspace?.let {
        "${if (it.kind == "team") "团队" else "Worker"}工作空间 ${JsonPrimitive(it.ownerName)}；"
    }.orEmpty()
    "- 文件名：${JsonPrimitive(ref.name)}；${scope}文件键：${JsonPrimitive(ref.key)}"
}

fun referenceBody(text: String, refs: List<FileReference>) =
    if (refs.isEmpty()) text else text.ifBlank { "引用 ${refs.size} 个工作空间文件" } + refs.suffix()

private const val QUOTED = """("(?:[^"\\]++|\\.)*+")"""
private val legacyLine = Regex("""- 文件名：$QUOTED；(?:(Worker|团队)工作空间 $QUOTED；)?文件键：$QUOTED""")

private fun legacyReferences(body: String): List<FileReference> {
    val start = body.lastIndexOf(MARKER)
    if (start < 0) return emptyList()
    val lines = body.substring(start + MARKER.length).split('\n', limit = MAX_FILE_REFS + 1)
    if (lines.size > MAX_FILE_REFS) return emptyList()
    val refs = try {
        lines.map { line ->
            val (name, kind, owner, key) = legacyLine.matchEntire(line)?.destructured ?: return emptyList()
            val scope = if (kind.isEmpty()) null else FileReference.Scope(
                if (kind == "团队") "team" else "worker", json.decodeFromString<String>(owner))
            FileReference(json.decodeFromString<String>(name), json.decodeFromString<String>(key), workspace = scope)
        }
    } catch (_: IllegalArgumentException) { return emptyList() }
    return if (refs.suffix() == body.substring(start)) refs else emptyList()
}

fun JsonObject.fileReferences(body: String = ""): List<FileReference> {
    val payload = get(FILE_REFS)
    val rows = ((payload as? JsonObject)?.get("refs") ?: payload) as? JsonArray
    val refs = rows.orEmpty().asSequence().filterIsInstance<JsonObject>().mapNotNull { item ->
        val key = item.text("key")?.takeIf(String::isNotEmpty) ?: return@mapNotNull null
        val name = item.text("name")?.takeIf(String::isNotEmpty) ?: key.substringAfterLast('/').ifEmpty { key }
        val size = (item["size"] as? JsonPrimitive)?.takeUnless { it.isString }?.longOrNull
        val scope = item.obj("workspace")?.let {
            val kind = it.text("kind")
            val owner = it.text("ownerName")
            if ((kind == "worker" || kind == "team") && owner != null) FileReference.Scope(kind, owner) else null
        }
        FileReference(name.take(256), key, size, scope)
    }.take(MAX_FILE_REFS).toList()
    return refs.ifEmpty { legacyReferences(body) }
}

fun String.withoutReferenceSuffix(refs: List<FileReference>) =
    if (refs.isEmpty()) this else removeSuffix(refs.suffix())
