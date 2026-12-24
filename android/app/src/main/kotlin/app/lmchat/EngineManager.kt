package app.lmchat

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.Process
import com.google.ai.edge.litertlm.*
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors

/** The model stays leased through native session and engine cleanup. */
internal class EngineManager(
    private val context: Context,
    private val store: ModelStore,
    private val emit: (String, String) -> Unit,
) {
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private var active: Request? = null
    private var detached = false

    fun cancel(id: String?) {
        active?.takeIf { it.id == id }?.cancel()
    }

    fun dispose() {
        detached = true
        active?.cancel()
        worker.shutdown()
    }

    fun start(call: MethodCall, result: MethodChannel.Result) {
        if (active != null) return result.error("busy", null, null)
        if (!Process.is64Bit()) return result.error("unsupported", null, null)
        val key = call.argument<String>("key").orEmpty()
        val request = Request(call)
        active = request
        worker.execute {
            val error = try {
                val file = store.acquire(key)
                try {
                    store.checkHeader(file)
                    request.run(file)
                } finally {
                    store.release(file)
                }
                null
            } catch (e: ModelFailure) {
                e.code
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
            try {
                conversation?.cancelProcess()
            } catch (_: IllegalStateException) {
                // Inference already completed while cancellation was queued.
            }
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
                            emit(id, text)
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
