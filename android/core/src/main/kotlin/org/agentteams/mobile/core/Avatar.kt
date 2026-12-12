package org.agentteams.mobile.core

import java.io.IOException

data class AvatarKey(val kind: String, val name: String) {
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

suspend fun ApiClient.avatar(s: AccountSession, key: AvatarKey, expired: () -> Unit = {}): ByteArray {
    val server = ServerAddress(s.controller)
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
