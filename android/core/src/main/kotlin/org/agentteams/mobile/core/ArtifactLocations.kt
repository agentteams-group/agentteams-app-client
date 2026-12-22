package org.agentteams.mobile.core

import java.io.OutputStream
import java.security.MessageDigest
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive

data class FileLocation(val team: Team?, val path: List<String>) {
    val space get() = team?.title ?: "个人文件"
}

data class ArtifactLocations(val matches: List<FileLocation>, val incomplete: List<String>)

// Consume the original stream without retaining preview bytes or writing a second file.
private class ContentDigest : OutputStream() {
    private val hash = MessageDigest.getInstance("SHA-256")
    var size = 0L
        private set
    override fun write(b: Int) { hash.update(b.toByte()); size++ }
    override fun write(b: ByteArray, off: Int, len: Int) { hash.update(b, off, len); size += len }
    fun finish() = hash.digest().joinToString("") { "%02x".format(it) }
}

suspend fun ApiClient.artifactLocations(s: AccountSession, human: String, teams: List<Team>,
                                        task: BoardTask, file: TaskFile): ArtifactLocations {
    return artifactLocations(s, human, teams, task, listOf(file)).getValue(file)
}

// Share directory traversal and candidate downloads across the task.
suspend fun ApiClient.artifactLocations(s: AccountSession, human: String, teams: List<Team>,
                                        task: BoardTask, files: List<TaskFile>): Map<TaskFile, ArtifactLocations> {
    if (files.isEmpty()) return emptyMap()
    val matches = files.associateWith { mutableListOf<FileLocation>() }
    val digests = mutableMapOf<TaskFile, String?>()
    val sizes = mutableMapOf<TaskFile, Long>()
    val incomplete = linkedSetOf<String>()
    suspend fun inspect(team: Team?, path: List<String>, entry: WorkspaceFile) {
        currentCoroutineContext().ensureActive()
        if (entry.isDirectory) return
        val source = "tasks/${task.taskId}/"
        val key = path.joinToString("/")
        val candidates = matches.keys.filter { file ->
            val size = file.size ?: sizes[file]
            (size == null || entry.size == null || size == entry.size) &&
                !(team != null && team.matches(task.teamId) &&
                    (key == source + file.name || key == source + "workspace/" + file.name))
        }
        if (candidates.isEmpty()) return
        for (file in candidates) {
            if (file in digests) continue
            digests[file] = file.version?.takeIf { file.size != null && artifactDigest.matches(it) && artifactDigest.matches(file.artifactId.orEmpty()) }
                ?: try {
                    val original = ContentDigest()
                    taskFile(s, task, file, original)
                    sizes[file] = original.size
                    original.finish()
                } catch (e: Exception) {
                    if (e is CancellationException) throw e
                    null
                }
        }
        if (candidates.none { digests[it] != null && (entry.size == null || (it.size ?: sizes[it]) == entry.size) }) return
        try {
            val sink = ContentDigest()
            if (team == null) workspaceFile(s, human, path, output = sink)
            else teamRequest(s, requireNotNull(s.dashboard), team.name, path, download = true, output = sink)
            val digest = sink.finish()
            for (file in candidates) if (digests[file] == digest) matches.getValue(file) += FileLocation(team, path)
        } catch (e: Exception) {
            if (e is CancellationException) throw e
            incomplete += team?.title ?: "个人文件"
        }
    }
    try {
        val cursors = mutableSetOf<String>()
        var cursor: String? = null
        do {
            currentCoroutineContext().ensureActive()
            val page = personalIndex(s, human, cursor?.let { FileIndex(emptyMap(), it) })
            for ((path, entry) in page.entries.values) inspect(null, path, entry)
            cursor = page.cursor
            if (cursor != null) check(cursors.add(cursor))
        } while (cursor != null)
    } catch (e: Exception) {
        if (e is CancellationException) throw e
        incomplete += "个人文件"
    }
    for (team in teams) {
        val folders = ArrayDeque<List<String>>()
        folders.add(emptyList())
        while (folders.isNotEmpty()) {
            currentCoroutineContext().ensureActive()
            val folder = folders.removeLast()
            try {
                val view = s.dashboard ?: throw StorageLoginRequired()
                for (entry in teamFiles(s, view, team.name, folder)) {
                    val path = folder + entry.name
                    if (entry.isDirectory) {
                        // Immutable task blobs are the source, not user-saved copies.
                        if (path.size == 3 && path.first() == "tasks" && entry.name == "artifacts") continue
                        folders.add(path)
                    } else inspect(team, path, entry)
                }
            } catch (e: Exception) {
                if (e is CancellationException) throw e
                incomplete += team.title
            }
        }
    }
    currentCoroutineContext().ensureActive()
    return matches.mapValues { (file, paths) ->
        val errors = if (file in digests && digests[file] == null) incomplete + "原始产物" else incomplete
        ArtifactLocations(paths, errors.toList())
    }
}
