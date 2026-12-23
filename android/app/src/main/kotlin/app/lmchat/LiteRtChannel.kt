package app.lmchat

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.Process
import com.google.ai.edge.litertlm.*
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors

/** Each request owns its engine and reconstructs context from visible turns. */
class LiteRtChannel(private val context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "lm_chat/litert")
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private var active: Request? = null
    private var detached = false

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "generate" -> start(call, result)
                "cancel" -> {
                    active?.takeIf { it.id == call.arguments }?.cancel()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    fun dispose() {
        detached = true
        channel.setMethodCallHandler(null)
        active?.cancel()
        worker.shutdown()
    }

    private fun start(call: MethodCall, result: MethodChannel.Result) {
        if (active != null) return result.error("busy", null, null)
        if (!Process.is64Bit()) return result.error("unsupported", null, null)
        val key = call.argument<String>("key").orEmpty()
        if (!key.matches(Regex("[a-f0-9]{64}"))) return result.error("missing", null, null)
        val file = File(context.filesDir, "litert/$key.litertlm")
        if (!file.isFile) return result.error("missing", null, null)
        val request = Request(call)
        active = request
        worker.execute {
            val error = try {
                request.run(file)
                null
            } catch (_: LinkageError) {
                "unsupported"
            } catch (_: OutOfMemoryError) {
                "memory"
            } catch (_: Exception) {
                "inference"
            }
            main.post {
                active = null
                if (!detached) {
                    if (error == null || request.cancelled) result.success(null)
                    else result.error(error, null, null)
                }
            }
        }
    }

    private inner class Request(private val call: MethodCall) {
        val id = call.argument<String>("id")!!
        @Volatile var cancelled = false
        private var conversation: Conversation? = null

        @Synchronized fun cancel() {
            cancelled = true
            conversation?.cancelProcess()
        }

        fun run(file: File) {
            val turns = call.argument<List<Map<String, String>>>("history")!!
            val last = turns.last()
            require(last["role"] == "user")
            val system = turns.firstOrNull()?.takeIf { it["role"] == "system" }?.get("content")
            val history = turns.dropLast(1).filter { it["role"] != "system" }.map {
                val text = it.getValue("content")
                if (it["role"] == "assistant") Message.model(text) else Message.user(text)
            }
            val config = ConversationConfig(
                systemInstruction = system?.let { Contents.of(it) },
                initialMessages = history,
                samplerConfig = SamplerConfig(
                    topK = call.argument<Int>("topK")!!.takeIf { it > 0 } ?: 40,
                    topP = call.argument<Double>("topP")!!,
                    temperature = call.argument<Double>("temperature")!!,
                ),
                maxOutputToken = call.argument<Int>("maxTokens")!!.takeIf { it > 0 },
            )
            if (cancelled) return
            val engine = Engine(EngineConfig(
                modelPath = file.absolutePath, backend = Backend.CPU(),
                cacheDir = context.cacheDir.absolutePath,
            ))
            engine.initialize()
            engine.use {
                if (cancelled) return
                engine.createConversation(config).use { session ->
                    stream(session, last.getValue("content"))
                }
            }
        }

        private fun stream(session: Conversation, prompt: String) {
            val done = CountDownLatch(1)
            var failure: Throwable? = null
            val callback = object : MessageCallback {
                override fun onMessage(message: Message) {
                    val text = message.toString()
                    if (text.isNotEmpty()) main.post {
                        if (!detached && !cancelled && active === this@Request) {
                            channel.invokeMethod("chunk", mapOf("id" to id, "text" to text))
                        }
                    }
                }
                override fun onDone() = done.countDown()
                override fun onError(throwable: Throwable) {
                    failure = throwable
                    done.countDown()
                }
            }
            // Serialize start/cancel/close. Never release the engine while JNI
            // is still delivering callbacks, even when Flutter detaches.
            try {
                synchronized(this) {
                    if (cancelled) return
                    conversation = session
                    session.sendMessageStream(
                        prompt, callback,
                        repetitionPenaltyConfig = RepetitionPenaltyConfig(
                            repetitionPenalty = call.argument<Double>("penalty")!!.toFloat(),
                        ),
                    )
                }
                done.await()
                failure?.let { throw IllegalStateException(it) }
            } finally {
                synchronized(this) { conversation = null }
            }
        }
    }
}
