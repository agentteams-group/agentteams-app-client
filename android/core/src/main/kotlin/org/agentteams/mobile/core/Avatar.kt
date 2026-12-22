package org.agentteams.mobile.core

import java.io.IOException

val AccountSession.unifiedAvatarGateway: Boolean
    get() = ServerAddress(controller).base == ServerAddress(matrix).base

data class AvatarKey(val kind: String, val name: String, val mxc: String? = null) {
    init {
        require(kind in setOf("agent", "human") && name.isNotBlank() && name != "." && name != "..")
    }

    // Dashboard src/lib/avatars.ts hashes Unicode code points with unsigned FNV-1a.
    fun preset(): String {
        if (kind == "agent" && name == "default") return "agentteams"
        var hash = 2166136261u
        name.codePoints().forEach { hash = (hash xor it.toUInt()) * 16777619u }
        return if (kind == "agent") "animal-${hash % 16u + 1u}" else "open-peeps-${hash % 6u + 1u}"
    }
}

fun Team.memberAvatar(name: String): AvatarKey? {
    if (name.isBlank() || name == "." || name == ".." || ':' in name || '@' in name) return null
    val worker = name == leaderName || workerMembers.any { it.name == name } ||
        members.any { it.name == name && (it.role == "worker" || it.role == "team_leader") }
    val human = name == admin?.name || humanMembers.any { it.name == name } ||
        members.any { it.name == name && it.role == "human" }
    if (worker == human) return null
    return AvatarKey(if (worker) "agent" else "human", name)
}

suspend fun ApiClient.avatar(s: AccountSession, key: AvatarKey, expired: () -> Unit = {}): ByteArray {
    if (key.mxc?.startsWith("mxc://") == true) {
        try {
            return attachment(s, key.mxc, thumbnail = true).bytes
        } catch (_: IOException) {
            // Older servers may no longer have the media.
        } catch (_: IllegalArgumentException) {
            // Invalid media ID in a member event.
        }
    }
    val server = ServerAddress(s.controller)
    if (s.unifiedAvatarGateway) {
        return transfer(server, listOf("api", "v1", "avatars", key.kind, key.name), s.accessToken, file = true).bytes
    }
    val view = s.dashboard
    if (view != null && view.userId == s.userId && view.controller == s.controller) {
        try {
            val route = listOf("dashboard", "api", "agentteams", "avatars", key.kind, key.name, "")
            return transfer(server, route, null, file = true, cookie = view.cookie).bytes
        } catch (failure: IOException) {
            if (failure is ApiException && failure.status == 401) expired()
        }
    }
    return transfer(server, listOf("dashboard", "avatars", key.preset() + ".png"), null, file = true).bytes
}
