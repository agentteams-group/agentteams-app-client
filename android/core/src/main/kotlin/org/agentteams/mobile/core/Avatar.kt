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

suspend fun ApiClient.avatar(s: AccountSession, key: AvatarKey): ByteArray {
    val server = ServerAddress(s.controller)
    val view = s.dashboard
    if (view != null && view.userId == s.userId && view.controller == s.controller) {
        try {
            val route = listOf("dashboard", "api", "agentteams", "avatars", key.kind, key.name, "")
            return transfer(server, route, null, file = true, cookie = view.cookie).bytes
        } catch (_: IOException) {
            // An expired Dashboard session can still use the deployment's public presets.
        }
    }
    return transfer(server, listOf("dashboard", "avatars", key.preset() + ".png"), null, file = true).bytes
}
