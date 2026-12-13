package org.agentteams.mobile

import android.util.AtomicFile
import java.io.File
import java.security.MessageDigest
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.agentteams.mobile.core.MessageHistory
import org.agentteams.mobile.core.json

class MessageCache(private val directory: File) {
    private val lock = Mutex()
    private fun roomKey(room: String) = MessageDigest.getInstance("SHA-256").digest(room.toByteArray())
        .joinToString("") { "%02x".format(it.toInt() and 255) }

    suspend fun read(account: String, rooms: Set<String>): List<MessageHistory> = withContext(Dispatchers.IO) {
        lock.withLock {
            directory.resolve(account).listFiles().orEmpty().filter { it.name.length == 64 }.mapNotNull { file ->
                val history = runCatching { json.decodeFromString<MessageHistory>(AtomicFile(file).readFully().decodeToString()) }.getOrNull()
                if (history == null || history.room !in rooms || roomKey(history.room) != file.name) {
                    file.delete()
                    null
                } else history
            }
        }
    }

    suspend fun write(account: String, id: String, history: MessageHistory?) = withContext(Dispatchers.IO) {
        lock.withLock {
            val file = AtomicFile(directory.resolve(account).resolve(roomKey(id)))
            if (history == null) file.delete()
            else {
                file.baseFile.parentFile?.mkdirs()
                runCatching {
                    val stream = file.startWrite()
                    try {
                        stream.write(json.encodeToString(MessageHistory.serializer(), history).toByteArray())
                        file.finishWrite(stream)
                    } catch (error: Exception) {
                        file.failWrite(stream)
                        throw error
                    }
                }
            }
        }
    }

    suspend fun clear(account: String? = null): Boolean = withContext(Dispatchers.IO) {
        lock.withLock { (account?.let(directory::resolve) ?: directory).deleteRecursively() }
    }
}
