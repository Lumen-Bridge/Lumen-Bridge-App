package app.lmchat

import java.io.File
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

/**
 * All operations, including expiry, run on the same single worker. A queued
 * eviction can never close an engine in the middle of a native callback.
 */
internal class EngineCache<E : AutoCloseable>(
    private val worker: ScheduledExecutorService,
    private val store: ModelStore,
    private val idleMillis: Long = 120_000L,
    private val load: (File) -> E,
) {
    private class Entry<E>(val key: String, val file: File, val engine: E)
    private var resident: Entry<E>? = null
    private var expiry: ScheduledFuture<*>? = null

    fun clear(unlessKey: String? = null) {
        val old = resident ?: return
        if (old.key == unlessKey) return
        expiry?.cancel(false)
        expiry = null
        resident = null
        try {
            old.engine.close()
        } finally {
            store.release(old.file)
        }
    }

    private fun open(key: String): Entry<E> {
        val file = store.acquire(key)
        try {
            store.checkHeader(file)
            return Entry(key, file, load(file))
        } catch (failure: Throwable) {
            store.release(file)
            throw failure
        }
    }

    fun run(key: String, retain: () -> Boolean, request: (E, Boolean) -> Unit) {
        expiry?.cancel(false)
        expiry = null
        clear(unlessKey = key.takeIf { retain() })
        val warm = resident != null
        val current = resident ?: open(key).also { resident = it }
        var retained = false
        try {
            request(current.engine, warm)
            if (retain() && !worker.isShutdown) {
                expiry = worker.schedule({ clear() }, idleMillis, TimeUnit.MILLISECONDS)
                retained = true
            }
        } finally {
            // Cancellation, inference failures and shutdown invalidate the engine.
            if (!retained) clear()
        }
    }
}
