package org.agentteams.mobile

import android.graphics.BitmapFactory
import android.os.SystemClock
import android.util.LruCache
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.agentteams.mobile.core.*

internal val LocalImages = compositionLocalOf<AccountImages?> { null }

internal class AccountImages(private val session: AccountSession, private val api: ApiClient, private val expired: () -> Unit) {
    private data class Cached(val loaded: Long, val bitmap: ImageBitmap?)
    private val images = LruCache<AvatarKey, Cached>(64)
    private val locks = Array(8) { Mutex() }

    suspend fun get(key: AvatarKey): ImageBitmap? = locks[key.hashCode().and(7)].withLock {
        val cached = images[key]
        if (cached != null && SystemClock.elapsedRealtime() - cached.loaded < 60_000) return@withLock cached.bitmap
        val bitmap = try {
            val bytes = api.avatar(session, key, expired)
            withContext(Dispatchers.Default) {
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
                if (bounds.outWidth in 1..1024 && bounds.outHeight in 1..1024)
                    BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.asImageBitmap() else null
            }
        } catch (e: Exception) {
            if (e is CancellationException) throw e
            cached?.bitmap
        }
        images.put(key, Cached(SystemClock.elapsedRealtime(), bitmap))
        bitmap
    }
}

internal fun AppState.avatarKey(user: String?, room: ChatRoom? = null): AvatarKey? {
    val account = session ?: return null
    if (user == null) return null
    val mxc = room?.memberAvatars?.get(user) ?: profileAvatar?.takeIf { user == account.userId }
    val agent = assistants.find { it.matrixUserID == user }
    if (agent != null) return agent.name.takeUnless { it.isBlank() || it == "." || it == ".." }?.let { AvatarKey("agent", it, mxc) }
    if (user.substringAfter(':') != account.userId.substringAfter(':')) return null
    val name = if (user == account.userId && profile != null) profile.name else user.removePrefix("@").substringBefore(':')
    return if (name.isBlank() || name == "." || name == "..") null else AvatarKey("human", name, mxc)
}

internal val Team.icon: AvatarKey? get() = leaderName.takeIf { it.isNotBlank() && it != "." && it != ".." }?.let { AvatarKey("agent", it) }

internal fun AppState.roomAvatar(room: String): AvatarKey? {
    teams.singleOrNull { it.teamRoomID == room }?.let { return it.icon }
    val owner = tasks.filter { it.executionRoomId == room }.map { it.teamId }.distinct().singleOrNull() ?: return null
    return teams.singleOrNull { it.matches(owner) }?.icon
}

internal fun AppState.taskAvatar(task: BoardTask): AvatarKey? {
    if (':' in task.assignee) return avatarKey(task.assignee)
    return teams.singleOrNull { it.name == task.teamId }?.memberAvatar(task.assignee)
}

internal fun AppState.groupAvatars(team: Team): List<AvatarKey> {
    val members = matrix.rooms[team.teamRoomID]?.members.orEmpty()
    val ids = members.keys.sorted().take(4)
    val known = ids.mapNotNull { avatarKey(it, matrix.rooms[team.teamRoomID]) }
    if (known.size > 1) return known
    return (listOfNotNull(team.icon) + (team.workerMembers + team.members).mapNotNull {
        val id = it.matrixUserID ?: it.matrixUserId
        if (id.isNullOrBlank()) team.memberAvatar(it.name) else avatarKey(id)
    }).distinct().take(4)
}
