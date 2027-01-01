package org.agentteams.mobile.core

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.jsonObject
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody
import java.nio.ByteBuffer
import java.nio.ByteOrder
import org.jtransforms.fft.FloatFFT_1D
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import kotlin.math.*

internal fun speechWav(samples: ShortArray): ByteArray {
    require(samples.size in 1..16000 * 60)
    val size = samples.size * 2
    val buffer = ByteBuffer.allocate(44 + size).order(ByteOrder.LITTLE_ENDIAN)
    buffer.put("RIFF".toByteArray()).putInt(36 + size).put("WAVEfmt ".toByteArray())
        .putInt(16).putShort(1).putShort(1).putInt(16000).putInt(32000)
        .putShort(2).putShort(16).put("data".toByteArray()).putInt(size)
    buffer.asShortBuffer().put(samples)
    return buffer.array()
}

suspend fun ApiClient.transcribeSpeech(s: AccountSession, samples: ShortArray): String {
    val result = transfer(ServerAddress(s.controller), listOf("api","v1","speech"),
        s.accessToken, "POST", mapOf("language" to "zh"),
        speechWav(samples).toRequestBody("audio/wav".toMediaType()))
    return requireNotNull(json.parseToJsonElement(result.bytes.decodeToString()).jsonObject.text("text")).trim()
}

// Dashboard scripts/prepare-speech-assets.mjs pins multilingual Whisper tiny at ff41770.
private val assets = mapOf(
    "generation_config.json" to "f5c67e5a4f7102f8cb4d058bc95da276bbc19eeec997267c3bb0f25ef68facd1",
    "tokenizer.json" to "27fc476bfe7f17299480be2273fc0608e4d5a99aba2ab5dec5374b4482d1a566",
    "onnx/encoder_model_quantized.onnx" to "2af4a414ca47aa30f61246017e5fe82b0a8d229281d1255ba666a2a7f6b84d19",
    "onnx/decoder_model_merged_quantized.onnx" to "25e807a962b6349356d0ea5d0dfe530b7e5bf0e2a484aeca0359d03143faddd3",
)

private fun File.sha256(): String {
    val digest = MessageDigest.getInstance("SHA-256")
    inputStream().use { input ->
        val buffer = ByteArray(65536)
        while (true) {
            val size = input.read(buffer)
            if (size < 0) break
            digest.update(buffer, 0, size)
        }
    }
    return digest.digest().joinToString("") { "%02x".format(it) }
}

// Public model downloads have a separate client with no workspace credentials or trust overrides.
private val modelDownloads = okhttp3.OkHttpClient.Builder().followSslRedirects(false).build()

suspend fun ApiClient.speechModel(dir: File, loading: (Int) -> Unit) =
    downloadSpeechModel(ServerAddress("https://huggingface.co"), dir, loading)

internal suspend fun ApiClient.downloadSpeechModel(source: ServerAddress, dir: File, loading: (Int) -> Unit) = withContext(Dispatchers.IO) {
    val root = listOf("onnx-community", "whisper-tiny", "resolve", "ff41770")
    for ((i, item) in assets.entries.withIndex()) {
        val (name, hash) = item
        val file = dir.resolve(name.substringAfterLast('/'))
        if (file.isFile && file.sha256() == hash) continue
        loading(i + 1)
        dir.mkdirs()
        val temp = File.createTempFile("speech", ".part", dir)
        try {
            temp.outputStream().use { output ->
                transfer(source, root + name.split('/'), null, file = true, output = output,
                    transport = modelDownloads, maxBytes = 32 * 1024 * 1024L)
            }
            if (temp.sha256() != hash) throw IOException("语音模型校验失败")
            if (!temp.renameTo(file)) throw IOException("无法缓存语音模型")
        } finally { temp.delete() }
    }
}

// 16 kHz mono PCM. Split near a quiet boundary so speech past 30 s is not discarded.
fun speechChunks(samples: ShortArray): List<ShortArray> = buildList {
    var start = 0
    while (samples.size - start > 480000) {
        val end = (start + 448000..start + 480000 step 320).minBy { boundary ->
            (boundary - 320 until boundary).sumOf { abs(samples[it].toInt()) }
        }
        add(samples.copyOfRange(start, end))
        start = end
    }
    add(samples.copyOfRange(start, samples.size))
}

// WhisperFeatureExtractor: periodic Hann, centered windows, Slaney normalization.
fun whisperFeatures(samples: ShortArray): FloatArray {
    val fft = FloatFFT_1D(400)
    val window = FloatArray(400) { ((.5 - .5 * cos(2 * PI * it / 400)) / 32768).toFloat() }
    val step = ln(6.4) / 27
    val hz = DoubleArray(82) {
        val mel = (15 + ln(8.0) / step) * it / 81
        if (mel < 15) mel * 200 / 3 else 1000 * exp((mel - 15) * step)
    }
    val filters = Array(80) { i ->
        val low = hz[i]
        val mid = hz[i + 1]
        val high = hz[i + 2]
        (ceil(low / 40).toInt()..floor(high / 40).toInt()).map { bin ->
            val freq = bin * 40
            bin to (min((freq - low) / (mid - low), (high - freq) / (high - mid)) * 2 / (high - low)).toFloat()
        }
    }
    val frame = FloatArray(400)
    val power = FloatArray(201)
    val values = FloatArray(80 * 3000) { -10f }
    for (i in 0 until min(3000, (samples.size + 359) / 160)) {
        for (j in frame.indices) {
            val position = abs(i * 160 + j - 200)
            frame[j] = if (position < samples.size) samples[position] * window[j] else 0f
        }
        fft.realForward(frame)
        power[0] = frame[0] * frame[0]
        power[200] = frame[1] * frame[1]
        for (j in 1..199) power[j] = frame[j*2] * frame[j*2] + frame[j*2+1] * frame[j*2+1]
        for (band in filters.indices) {
            var energy = 0f
            for ((bin, weight) in filters[band]) energy += power[bin] * weight
            values[band * 3000 + i] = log10(max(1e-10f, energy))
        }
    }
    val floor = values.max() - 8f
    for (i in values.indices) values[i] = (max(values[i], floor) + 4f) / 4f
    return values
}


// Device callbacks are revised snapshots. Only a final result may trigger send or navigation.
data class DeviceDictation(val partial: String = "") {
    fun update(text: String?) = if (text.isNullOrBlank()) this else DeviceDictation(text)

    fun finish(finalText: String?, navigation: Boolean, send: Boolean): Pair<String, Boolean>? =
        when {
            !finalText.isNullOrBlank() -> finalText to send
            !navigation && partial.isNotBlank() -> partial to false
            else -> null
        }
}
