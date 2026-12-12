package org.agentteams.mobile

import android.os.Build
import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import org.agentteams.mobile.core.speechChunks
import org.agentteams.mobile.core.whisperFeatures
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.FloatBuffer
import kotlin.coroutines.coroutineContext

// Only the pinned ff41770 model is accepted. Whisper's byte BPE may split a UTF-8 character across tokens.
private fun vocabulary(dir: File): Array<ByteArray?> {
    val vocab = JSONObject(dir.resolve("tokenizer.json").readText()).getJSONObject("model").getJSONObject("vocab")
    val bytes = IntArray(512)
    var next = 256
    for (i in 0..255) bytes[if (i in 33..126 || i in 161..172 || i in 174..255) i else next++] = i
    val result = arrayOfNulls<ByteArray>(vocab.length())
    for (key in vocab.keys()) result[vocab.getInt(key)] = ByteArray(key.length) { bytes[key[it].code].toByte() }
    return result
}

internal suspend fun transcribe(dir: File, samples: ShortArray): String = withContext(Dispatchers.Default) {
    val env = OrtEnvironment.getEnvironment()
    val config = JSONObject(dir.resolve("generation_config.json").readText())
    val vocab = vocabulary(dir)
    val text = StringBuilder()
    OrtSession.SessionOptions().use { options ->
        options.setIntraOpNumThreads(2)
        options.setInterOpNumThreads(1)
        env.createSession(dir.resolve("encoder_model_quantized.onnx").path, options).use { encoder ->
            env.createSession(dir.resolve("decoder_model_merged_quantized.onnx").path, options).use { decoder ->
                for (chunk in speechChunks(samples)) {
                    ensureActive()
                    if (chunk.none { it > 128 || it < -128 }) continue
                    val features = FloatBuffer.wrap(whisperFeatures(chunk))
                    OnnxTensor.createTensor(env, features, longArrayOf(1, 80, 3000)).use { input ->
                        encoder.run(mapOf("input_features" to input)).use { encoded ->
                            val result = decode(env, decoder, encoded[0] as OnnxTensor, config, vocab)
                            text.append(result)
                        }
                    }
                }
            }
        }
    }
    val raw = text.toString().trim()
    if (Build.VERSION.SDK_INT >= 29 && raw.isNotEmpty()) {
        android.icu.text.Transliterator.getInstance("Traditional-Simplified").transliterate(raw)
    } else raw
}

private suspend fun decode(env: OrtEnvironment, decoder: OrtSession, hidden: OnnxTensor,
                           config: JSONObject, vocab: Array<ByteArray?>): String {
    val output = ByteArrayOutputStream()
    val eos = config.getInt("eos_token_id")
    val suppressed = BooleanArray(eos + 1)
    val excluded = config.getJSONArray("suppress_tokens")
    for (i in 0 until excluded.length()) excluded.getInt(i).takeIf { it <= eos }?.let { suppressed[it] = true }
    var ids = longArrayOf(config.getLong("decoder_start_token_id"), config.getJSONObject("lang_to_id").getLong("<|zh|>"),
        config.getJSONObject("task_to_id").getLong("transcribe"), config.getLong("no_timestamps_token_id"))
    val cacheNames = decoder.inputNames.filter { it.startsWith("past_key_values.") }
    // The first pass owns the encoder cache. Later passes only return new decoder keys and values.
    var first: OrtSession.Result? = null
    var previous: OrtSession.Result? = null
    try {
        OnnxTensor.createTensor(env, FloatBuffer.allocate(0), longArrayOf(1, 6, 0, 64)).use { empty ->
            for (step in ids.size until config.getInt("max_length")) {
                coroutineContext.ensureActive()
                val inputs = mutableMapOf("encoder_hidden_states" to hidden)
                for (key in cacheNames) {
                    val pass = if (".encoder." in key) first else previous
                    inputs[key] = pass?.get(key.replace("past_key_values.", "present."))?.get() as? OnnxTensor ?: empty
                }
                val pass = OnnxTensor.createTensor(env, arrayOf(ids)).use { tokens ->
                    OnnxTensor.createTensor(env, booleanArrayOf(first != null)).use { useCache ->
                        inputs["input_ids"] = tokens
                        inputs["use_cache_branch"] = useCache
                        decoder.run(inputs)
                    }
                }
                if (first == null) first = pass
                if (previous !== first) previous?.close()
                previous = pass
                val logits = (pass.get("logits").get() as OnnxTensor).floatBuffer
                val offset = logits.limit() - 51865
                var best = eos
                var max = Float.NEGATIVE_INFINITY
                for (i in 0..eos) {
                    if (suppressed[i] || i == 50256 || (output.size() == 0 && (i == 220 || i == eos))) continue
                    val score = logits[offset + i]
                    if (score > max) { best = i; max = score }
                }
                if (best == eos) break
                output.write(requireNotNull(vocab[best]))
                ids = longArrayOf(best.toLong())
            }
        }
    } finally {
        if (previous !== first) previous?.close()
        first?.close()
    }
    return output.toByteArray().decodeToString().trim()
}
