package org.agentteams.mobile.core

import java.net.URI
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.*
import okhttp3.OkHttpClient
import okhttp3.Request

class ChatWebLink private constructor(val url: String, val host: String, val doi: String?) {
    companion object {
        private val client by lazy { OkHttpClient.Builder().callTimeout(15, TimeUnit.SECONDS).build() }

        fun parse(value: String): ChatWebLink? {
            val uri = runCatching { URI(value) }.getOrNull() ?: return null
            val host = uri.host?.lowercase() ?: return null
            if (uri.scheme?.lowercase() !in listOf("http","https") || uri.userInfo != null || host == "matrix.to") return null
            val doi = uri.rawPath.removePrefix("/").takeIf {
                host in listOf("doi.org","dx.doi.org") && Regex("""10\.\d{4,9}/.+""").matches(it)
            }
            return ChatWebLink(value, host, doi)
        }
    }

    data class Paper(val title: String, val authors: String, val publication: String, val summary: String?)

    suspend fun paper(): Paper = withContext(Dispatchers.IO) {
        val request = Request.Builder().url("https://api.crossref.org/works/" + requireNotNull(doi)).build()
        client.newCall(request).execute().use { response ->
            check(response.isSuccessful)
            val item = Json.parseToJsonElement(requireNotNull(response.body).string()).jsonObject.getValue("message").jsonObject
            val title = item.getValue("title").jsonArray.first().jsonPrimitive.content
            require(title.isNotBlank())
            val authors = item["author"]?.jsonArray.orEmpty().joinToString(", ") {
                val person = it.jsonObject
                person["name"]?.jsonPrimitive?.content ?: listOfNotNull(person["given"], person["family"]).joinToString(" ") { name -> name.jsonPrimitive.content }
            }
            val journal = item["container-title"]?.jsonArray?.firstOrNull()?.jsonPrimitive?.content
            val year = item["published"]?.jsonObject?.get("date-parts")?.jsonArray?.firstOrNull()?.jsonArray?.firstOrNull()?.jsonPrimitive?.content
            val text = item["abstract"]?.jsonPrimitive?.contentOrNull?.replace(Regex("<[^>]+>")," ")?.replace(Regex("""\s+""")," ")?.trim()
            Paper(title, authors, listOfNotNull(journal, year).joinToString(" · "), text?.takeIf { it.isNotEmpty() })
        }
    }
}
