package org.agentteams.mobile.core

import okhttp3.HttpUrl.Companion.toHttpUrl
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

const val CODEX_DEVICE_PAGE = "https://auth.openai.com/codex/device"
enum class DeviceLoginProvider(val label: String) { CHATGPT("ChatGPT"), QODER("Qoder") }
enum class DeviceLoginAction(val path: String) { START("start"), STATUS("status"), LOGOUT("logout") }

sealed interface DeviceLoginState {
    class Authorization(val url: String) : DeviceLoginState
    class Challenge(val code: String) : DeviceLoginState
    data object Waiting : DeviceLoginState
    data object Connected : DeviceLoginState
    data object SignedOut : DeviceLoginState
}

// Only accept the Controller's Qoder device grant, never a callback or arbitrary link.
private fun qoderLink(raw: String): String {
    require(raw.toByteArray().size <= 4096 && raw.startsWith("https://qoder.com/device/selectAccounts?"))
    val url = raw.toHttpUrl()
    val keys = setOf("challenge", "challenge_method", "nonce", "machine_id", "client_id")
    require(url.toString() == raw && url.fragment == null && url.querySize == keys.size)
    require(url.queryParameterNames == keys && keys.all { !url.queryParameter(it).isNullOrEmpty() })
    require(url.queryParameter("challenge_method") == "S256")
    return raw
}

internal fun JsonObject.deviceLoginState(
    action: DeviceLoginAction,
    provider: DeviceLoginProvider = DeviceLoginProvider.CHATGPT,
): DeviceLoginState {
    val authenticated = when (get("authenticated")) {
        JsonPrimitive(true) -> true
        JsonPrimitive(false) -> false
        else -> throw IllegalArgumentException("无法确认登录状态")
    }
    if (action == DeviceLoginAction.START) {
        if (provider == DeviceLoginProvider.QODER) {
            val link = get("url") as? JsonPrimitive
            require(!authenticated && "deviceCode" !in this && link != null && link.isString)
            return DeviceLoginState.Authorization(qoderLink(link.content))
        }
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
