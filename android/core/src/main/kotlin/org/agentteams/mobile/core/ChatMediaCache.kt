package org.agentteams.mobile.core

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.*
import java.security.MessageDigest

/** Immutable Matrix originals only. A thumbnail request here reads the same
 * download endpoint, with a smaller byte limit. */
class ChatMediaCache(private val root: File, private val budget: Long = 512L * 1024 * 1024) {
    private var generation = 0L
    private fun digest(value: String) = MessageDigest.getInstance("SHA-256")
        .digest(value.toByteArray()).joinToString("") { "%02x".format(it) }

    suspend fun clear(account: String?) = withContext(Dispatchers.IO) {
        synchronized(this@ChatMediaCache) {
            generation++
            val directory = if (account == null) root else File(root, digest(account))
            !directory.exists() || directory.deleteRecursively()
        }
    }

    suspend fun attachment(api: ApiClient, session: AccountSession, url: String, thumbnail: Boolean = false, expectedSize: Long? = null): FilePayload =
        withContext(Dispatchers.IO) {
            val expected = expectedSize?.takeIf { !thumbnail && it > 0 }
            val directory = File(root, digest(session.id))
            val target = File(directory, digest(listOf(session.matrix, session.userId, url).joinToString("\u0000")))
            val stamp = synchronized(this@ChatMediaCache) { generation }
            try {
                DataInputStream(target.inputStream().buffered()).use { input ->
                    val mime = input.readUTF()
                    val length = input.readInt()
                    if (length in 1..(if (thumbnail) 4 else 64) * 1024 * 1024) {
                        val bytes = ByteArray(length)
                        input.readFully(bytes)
                        if ((expected == null || expected == length.toLong()) && input.read() == -1) {
                            target.setLastModified(System.currentTimeMillis())
                            return@withContext FilePayload(bytes, mime)
                        }
                    }
                }
            } catch (_: IOException) { /* Missing or incomplete. */ }

            val payload = readOriginal(thumbnail) { api.attachment(session, url, thumbnail) }
            if (expected != null && payload.bytes.size.toLong() != expected) throw IOException("附件下载不完整，请重试")
            if (payload.bytes.isEmpty() || payload.bytes.size > budget) return@withContext payload
            try {
                directory.mkdirs()
                val temp = File.createTempFile("media", ".part", directory)
                try {
                    DataOutputStream(temp.outputStream().buffered()).use {
                        it.writeUTF(payload.mime)
                        it.writeInt(payload.bytes.size)
                        it.write(payload.bytes)
                    }
                    synchronized(this@ChatMediaCache) {
                        if (stamp == generation && temp.renameTo(target)) trim()
                    }
                } finally { temp.delete() }
            } catch (_: IOException) { /* Disk full or cache cleared during write. */ }
            payload
        }

    private fun trim() {
        var remaining = budget
        root.walkTopDown().filter { it.isFile && it.extension != "part" }
            .sortedByDescending { it.lastModified() }.forEachIndexed { index, file ->
                if (index >= 512 || file.length() > remaining) file.delete() else remaining -= file.length()
            }
    }
}

// Only replay immutable reads on transient transport errors. HTTP failures and cancellation propagate.
internal suspend fun readOriginal(thumbnail: Boolean, read: suspend () -> FilePayload): FilePayload {
    var attempt = 0
    while (true) {
        try {
            return read()
        } catch (failure: IOException) {
            if (thumbnail || attempt >= 2 || (failure !is java.net.SocketTimeoutException &&
                    failure !is java.net.SocketException && failure !is EOFException)) throw failure
            kotlinx.coroutines.delay(if (attempt++ == 0) 300L else 900L)
        }
    }
}
