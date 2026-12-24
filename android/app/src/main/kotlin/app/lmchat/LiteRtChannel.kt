package app.lmchat

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

class LiteRtChannel(private val context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "lm_chat/litert")
    private val models = MethodChannel(messenger, "lm_chat/litert/models")
    private val store = ModelStore(File(context.filesDir, "litert"))
    private val engine = EngineManager(context, store, fallback = { id ->
        channel.invokeMethod("fallback", mapOf("id" to id))
    }) { id, text ->
        channel.invokeMethod("chunk", mapOf("id" to id, "text" to text))
    }
    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()
    private var detached = false

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "generate" -> engine.start(call, result)
                "cancel" -> {
                    engine.cancel(call.arguments as? String)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        models.setMethodCallHandler { call, result ->
            when (call.method) {
                "cacheEnabled" -> return@setMethodCallHandler result.success(engine.enabled)
                "setCacheEnabled" -> {
                    engine.setCaching(call.arguments == true)
                    return@setMethodCallHandler result.success(null)
                }
                "evict" -> {
                    engine.evict()
                    return@setMethodCallHandler result.success(null)
                }
                "select" -> {
                    engine.evict(unlessKey = call.arguments as String)
                    return@setMethodCallHandler result.success(null)
                }
            }
            val release = if (call.method == "remove" || call.method == "import") {
                engine.beforeMutation()
            } else null
            io.execute {
                try {
                    release?.get()
                    val value: Any? = when (call.method) {
                        "list" -> store.installed()
                        "import" -> importFile(call)
                        "remove" -> {
                            store.remove(call.arguments as String)
                            null
                        }
                        else -> throw ModelFailure("unsupported")
                    }
                    main.post { if (!detached) result.success(value) }
                } catch (error: Exception) {
                    val code = when (error) {
                        is ModelFailure -> error.code
                        is SecurityException -> "access"
                        else -> "io"
                    }
                    main.post { if (!detached) result.error(code, null, null) }
                }
            }
        }
    }

    private fun importFile(call: MethodCall): String {
        val uri = Uri.parse(call.argument<String>("uri"))
        if (uri.scheme != "content") throw ModelFailure("access")
        val id = call.argument<String>("id")
        var last = 0L
        return store.install(
            name = call.argument<String>("name").orEmpty(),
            expected = call.argument<Number>("bytes")?.toLong(),
            open = { context.contentResolver.openInputStream(uri) ?: throw ModelFailure("access") },
        ) { copied ->
            val now = SystemClock.elapsedRealtime()
            if (now - last >= 100) {
                last = now
                main.post {
                    if (!detached) models.invokeMethod("progress", mapOf("id" to id, "bytes" to copied))
                }
            }
        }
    }

    fun trimMemory() = engine.evict()
    fun setHidden(hidden: Boolean) = engine.setHidden(hidden)

    fun dispose() {
        detached = true
        channel.setMethodCallHandler(null)
        models.setMethodCallHandler(null)
        io.shutdownNow()
        engine.dispose()
    }
}
