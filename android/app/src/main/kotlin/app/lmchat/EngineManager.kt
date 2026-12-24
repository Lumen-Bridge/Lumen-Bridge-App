package app.lmchat

import android.app.ActivityManager
import android.content.Context
import android.content.pm.ApplicationInfo
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.os.SystemClock
import android.util.Log
import com.google.ai.edge.litertlm.*
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.ScheduledThreadPoolExecutor

/** The model stays leased through native session and engine cleanup. */
internal class EngineManager(
    private val context: Context,
    private val store: ModelStore,
    private val emit: (String, String) -> Unit,
) {
    private val main = Handler(Looper.getMainLooper())
    private val worker = ScheduledThreadPoolExecutor(1).apply {
        removeOnCancelPolicy = true
        setExecuteExistingDelayedTasksAfterShutdownPolicy(false)
    }
    private val cache = EngineCache(worker, store) { file ->
        Engine(EngineConfig(
            modelPath = file.absolutePath, backend = Backend.CPU(),
            cacheDir = context.cacheDir.absolutePath,
        )).apply { initialize() }
    }
    private val settings = context.getSharedPreferences("litert", Context.MODE_PRIVATE)
    private val memory = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
    private val debug = context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0
    @Volatile private var background = false
    @Volatile var enabled = settings.getBoolean("keepWarm", false)
        private set

    fun setCaching(value: Boolean) {
        enabled = value
        settings.edit().putBoolean("keepWarm", value).apply()
        if (!value) evict()
    }

    fun setHidden(hidden: Boolean) {
        background = hidden
        if (hidden) evict()
    }

    fun evict(unlessKey: String? = null) {
        if (!detached) worker.execute { cache.clear(unlessKey) }
    }

    // Called on the main thread. Only the storage worker waits for completion.
    fun beforeMutation() = if (active == null) worker.submit { cache.clear() } else null

    private fun canRetain(): Boolean {
        if (!enabled || background || memory.isLowRamDevice) return false
        return try {
            !ActivityManager.MemoryInfo().also { memory.getMemoryInfo(it) }.lowMemory
        } catch (_: RuntimeException) {
            false
        }
    }

    private var active: Request? = null
    private var detached = false

    fun cancel(id: String?) {
        active?.takeIf { it.id == id }?.cancel()
    }

    fun dispose() {
        detached = true
        active?.cancel()
        worker.execute {
            try {
                cache.clear()
            } finally {
                worker.shutdown()
            }
        }
    }

    fun start(call: MethodCall, result: MethodChannel.Result) {
        if (active != null) return result.error("busy", null, null)
        if (!Process.is64Bit()) return result.error("unsupported", null, null)
        val key = call.argument<String>("key").orEmpty()
        val request = Request(call)
        active = request
        worker.execute {
            val error = try {
                if (!request.cancelled) {
                    cache.run(key, { !request.cancelled && canRetain() }) { engine, warm ->
                        request.run(engine, warm)
                    }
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

        private val started = SystemClock.elapsedRealtime()
        private var firstMs = -1L

        fun run(engine: Engine, warm: Boolean) {
            val readyMs = SystemClock.elapsedRealtime() - started
            if (cancelled) return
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
            // Only weights are reused. Conversation state never crosses requests.
            engine.createConversation(config).use { session ->
                stream(session, last.getValue("content"))
            }
            if (debug && !cancelled) {
                val elapsed = SystemClock.elapsedRealtime() - started
                val usage = runCatching {
                    File("/proc/self/status").useLines { lines ->
                        lines.filter { it.startsWith("VmRSS:") || it.startsWith("VmHWM:") }
                            .joinToString(" ")
                    }
                }.getOrDefault("")
                Log.d("LiteRtMetrics", "warm=$warm readyMs=$readyMs firstMs=$firstMs totalMs=$elapsed $usage")
            }
        }

        private fun stream(session: Conversation, prompt: String) {
            val done = CountDownLatch(1)
            var failure: Throwable? = null
            val callback = object : MessageCallback {
                override fun onMessage(message: Message) {
                    val text = message.toString()
                    if (text.isEmpty()) return
                    if (firstMs < 0) firstMs = SystemClock.elapsedRealtime() - started
                    main.post {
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
