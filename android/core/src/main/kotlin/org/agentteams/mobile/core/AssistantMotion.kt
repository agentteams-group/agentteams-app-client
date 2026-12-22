package org.agentteams.mobile.core

enum class AssistantMotion {
    STILL, WORKING, IDLE;

    // Dashboard poses-v2. Frames 3–5 belong exclusively to the idle cycle.
    fun step(tick: Int): Pair<Int, Long> {
        val index = tick % (idleSteps + yawn.size)
        return when {
            this == STILL -> 0 to 0L
            this == WORKING -> work[tick % work.size] to 135L
            index < idleSteps -> idle[index % idle.size] to idleTime[index % idle.size]
            else -> yawn[index-idleSteps] to yawnTime[index-idleSteps]
        }
    }

    companion object {
        private val work = intArrayOf(6,7,8,7,6,7,8,11,6,7,8,9,10,11)
        // Each 15s sequence looks left, settles, looks right and blinks.
        private val idle = intArrayOf(0,12,13,14,15,14,13,12,0,1,2,1,0,16,17,18,19,18,17,16,0,1,2,1,0,1,2,1)
        private val idleTime = longArrayOf(1500,55,45,55,940,80,60,85,700,60,85,65,2670,60,45,60,1260,75,60,85,2300,60,85,65,4235,60,85,65)
        private val idleSteps = idle.size * 3
        private val yawn = intArrayOf(1,2,3,4,5,4,3,2,1)
        private val yawnTime = longArrayOf(90,110,160,180,770,180,160,110,90)

        fun resolve(online: Boolean, agent: Assistant?, active: Boolean, waiting: Boolean) = when {
            !online || agent == null || waiting || agent.agentStatus in setOf("waiting_user", "disabled") -> STILL
            active || agent.agentStatus == "running" || (agent.runningTaskCount ?: 0) > 0 -> WORKING
            else -> IDLE
        }
    }
}

suspend fun ApiClient.assistantPoses(s: AccountSession, name: String): ByteArray? {
    require(name.isNotBlank() && name !in setOf(".", "..") && '/' !in name && '\\' !in name)
    val server = ServerAddress(s.controller)
    val cookie = s.dashboard?.takeIf { !s.unifiedAvatarGateway && it.userId == s.userId && it.controller == s.controller }?.cookie
    val token = s.accessToken.takeIf { cookie == null && server.base == ServerAddress(s.matrix).base }
    if (cookie == null && token == null) return null
    var supported = false
    val route = if (s.unifiedAvatarGateway) listOf("api","v1","avatars","agent",name)
        else listOf("dashboard","api","agentteams","avatars","agent",name,"")
    val response = transfer(server, route,
        token, query = mapOf("motion" to "poses-v2"), cookie = cookie, file = true, maxBytes = 524288) {
        supported = it["x-agentteams-avatar-motion"] == "poses-v2"
    }
    return response.bytes.takeIf { supported }
}
