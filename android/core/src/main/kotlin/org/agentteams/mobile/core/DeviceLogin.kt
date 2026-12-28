package org.agentteams.mobile.core

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

const val CODEX_DEVICE_PAGE = "https://auth.openai.com/codex/device"
enum class DeviceLoginAction(val path: String) { START("start"), STATUS("status"), LOGOUT("logout") }

sealed interface DeviceLoginState {
    class Challenge(val code: String) : DeviceLoginState
    data object Waiting : DeviceLoginState
    data object Connected : DeviceLoginState
    data object SignedOut : DeviceLoginState
}

internal fun JsonObject.deviceLoginState(action: DeviceLoginAction): DeviceLoginState {
    val authenticated = when (get("authenticated")) {
        JsonPrimitive(true) -> true
        JsonPrimitive(false) -> false
        else -> throw IllegalArgumentException("无法确认登录状态")
    }
    if (action == DeviceLoginAction.START) {
        require(!authenticated && get("url") == JsonPrimitive(CODEX_DEVICE_PAGE))
        val code = get("deviceCode") as? JsonPrimitive
        require(code != null && code.isString && code.content.matches(Regex("[A-Z0-9]{4}-[A-Z0-9]{4,5}")))
        return DeviceLoginState.Challenge(code.content)
    }
    require("url" !in this && "deviceCode" !in this)
    require(action != DeviceLoginAction.LOGOUT || !authenticated)
    return when {
        authenticated -> DeviceLoginState.Connected
        action == DeviceLoginAction.STATUS && get("reason") == JsonPrimitive("pending") -> DeviceLoginState.Waiting
        else -> DeviceLoginState.SignedOut
    }
}
