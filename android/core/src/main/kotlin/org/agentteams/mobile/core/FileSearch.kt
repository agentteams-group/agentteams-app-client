package org.agentteams.mobile.core

import kotlinx.serialization.json.*

class FileIndex internal constructor(
    internal val entries: Map<String, Pair<List<String>, WorkspaceFile>>,
    internal val cursor: String? = null,
    internal val pending: List<List<String>> = emptyList(),
) {
    val hasMore get() = cursor != null || pending.isNotEmpty()

    fun matches(query: String): List<Pair<List<String>, WorkspaceFile>> {
        val term = query.trim()
        return entries.filterKeys { it.contains(term, ignoreCase = true) }.values
            .sortedWith(compareBy({ (_, file) ->
                when {
                    file.name.startsWith(term, true) -> 0
                    file.name.contains(term, true) -> 1
                    else -> 2
                }
            }, { !it.second.isDirectory }, { it.second.name.lowercase() }, { it.first.joinToString("/") }))
    }
}

suspend fun ApiClient.personalIndex(s: AccountSession, human: String, previous: FileIndex? = null): FileIndex {
    val query = mutableMapOf("recursive" to "1", "limit" to "1000")
    previous?.cursor?.let { query["cursor"] = it }
    val page = json.parseToJsonElement(controller(s, listOf("humans", human, "files"), query)).jsonObject
    val next = page.text("nextKey")?.takeIf { it.isNotEmpty() }
    check(next == null || next != previous?.cursor) { "文件列表分页未前进，请刷新" }
    val results = previous?.entries.orEmpty().toMutableMap()
    for (item in page.getValue("entries").jsonArray) {
        val entry = item.jsonObject
        val key = entry.text("path")?.takeIf { it.startsWith("files/") }?.removePrefix("files/") ?: continue
        val path = key.split('/')
        if (path.any { it.isBlank() || it == "." || it == ".." }) continue
        // The Controller's recursive listing only returns files.
        for (i in 1 until path.size) {
            val dir = path.take(i)
            results[dir.joinToString("/") + "/"] = dir to WorkspaceFile(dir.last(), "directory")
        }
        results[key] = path to WorkspaceFile(path.last(), size = (entry["size"] as? JsonPrimitive)?.longOrNull)
    }
    return FileIndex(results, cursor = next)
}

suspend fun ApiClient.teamIndex(s: AccountSession, view: DashboardSession, team: String, previous: FileIndex? = null): FileIndex {
    val results = previous?.entries.orEmpty().toMutableMap()
    val remaining = ArrayDeque(previous?.pending ?: listOf(emptyList()))
    // Dashboard only lists direct children. Bound requests until the user asks for more.
    repeat(8) {
        val directory = remaining.removeFirstOrNull() ?: return FileIndex(results)
        for (entry in teamFiles(s, view, team, directory)) {
            val path = directory + entry.name
            val key = path.joinToString("/") + if (entry.isDirectory) "/" else ""
            if (results.put(key, path to entry) == null && entry.isDirectory) remaining.addLast(path)
        }
    }
    return FileIndex(results, pending = remaining)
}
