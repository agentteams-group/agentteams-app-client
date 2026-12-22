package org.agentteams.mobile.core

import java.security.MessageDigest
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.MediaType.Companion.toMediaType

class FileEditor(private val api: ApiClient, private val session: AccountSession, owner: String,
                 private val team: String?, private val dashboard: DashboardSession?) {
    private val human = owner
    private val base = listOf("api","v1") + if (team == null) listOf("humans",owner,"files") else listOf("teams",team,"shared-files")

    private fun editable(path: List<String>) {
        require(path.isNotEmpty() && path.all { name ->
            name.isNotBlank() && name !in setOf(".", "..") && name.toByteArray().size <= 255 &&
                name.none { it == '/' || it == '\\' || it.isISOControl() }
        }) { "无效的文件路径" }
        require(if (team == null) path.first() != ".agent-exports" else path.first() !in setOf("tasks","projects")) { "目录只读" }
    }

    private suspend fun entries(path: List<String>) = if (team == null) api.workspaceFiles(session,human,path)
        else api.teamFiles(session,requireNotNull(dashboard),team,path,markers = true)

    private suspend fun read(path: List<String>): ByteArray = (if (team == null) api.workspaceFile(session,human,path)
        else api.teamFile(session,requireNotNull(dashboard),team,path)).bytes

    private suspend fun write(path: List<String>, bytes: ByteArray) {
        editable(path)
        require(bytes.size <= 64 shl 20) { "文件过大" }
        api.transfer(ServerAddress(session.controller),base + path,session.accessToken,"PUT",
            content = bytes.toRequestBody("application/octet-stream".toMediaType()),createOnly = true)
        check(read(path).contentEquals(bytes)) { "目标文件校验失败，原件已保留" }
    }

    private suspend fun available(path: List<String>) {
        editable(path)
        require(path.last() !in setOf(".keep",".agentteams-keep") && entries(path.dropLast(1)).none { it.name == path.last() }) {
            "目标名称不可用或已有同名项目"
        }
    }

    suspend fun create(path: List<String>, bytes: ByteArray? = null) {
        available(path)
        if (bytes == null) write(path + ".keep", byteArrayOf()) else write(path, bytes)
    }

    suspend fun transfer(source: List<String>, directory: Boolean, target: List<String>?, copy: Boolean) {
        editable(source)
        require(!copy || target != null)
        val dest = target?.let {
            require(it.take(source.size) != source && (copy || it != source.dropLast(1))) { "请选择其他目录" }
            val name = if (it == source.dropLast(1)) "副本-" + source.last() else source.last()
            (it + name).also { path -> available(path) }
        }
        val pending = mutableListOf<List<String>>()
        val paths = mutableListOf<List<String>>()
        if (directory) pending.add(source) else paths.add(source)
        while (pending.isNotEmpty()) {
            val dir = pending.removeAt(pending.lastIndex)
            val items = entries(dir)
            for (entry in items) {
                val path = dir + entry.name
                editable(path)
                if (entry.isDirectory) pending.add(path) else paths.add(path)
            }
            if (team == null && items.none { it.name == ".keep" }) paths.add(dir + ".keep")
        }
        val originals = mutableMapOf<List<String>,String>()
        for (path in paths) {
            val data = try { read(path) } catch (e: ApiException) {
                if (e.status == 404 && path.last() == ".keep") continue
                throw e
            }
            if (dest != null) write(dest + path.drop(source.size), data)
            if (!copy) originals[path] = MessageDigest.getInstance("SHA-256").digest(data).joinToString("") { "%02x".format(it) }
        }
        for ((path, digest) in originals) {
            api.transfer(ServerAddress(session.controller),base + path,session.accessToken,"DELETE",expectedDigest = digest)
        }
    }
}
