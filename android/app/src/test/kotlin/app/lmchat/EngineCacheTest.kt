package app.lmchat

import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.file.Files
import java.util.concurrent.CountDownLatch
import java.util.concurrent.ScheduledThreadPoolExecutor
import java.util.concurrent.TimeUnit
import org.junit.After
import org.junit.Assert.*
import org.junit.Test

class EngineCacheTest {
    private val dir = Files.createTempDirectory("engine-cache").toFile()
    private val store = ModelStore(dir)
    private val worker = ScheduledThreadPoolExecutor(1).apply { removeOnCancelPolicy = true }
    private var loads = 0
    private var closes = 0
    private val released = CountDownLatch(1)
    private var enabled = true
    private var failLoad = false

    private inner class FakeEngine : AutoCloseable {
        var running = false
        var closed = false
        override fun close() {
            check(!running && !closed)
            closed = true
            closes++
            released.countDown()
        }
    }

    private fun cache(timeout: Long) = EngineCache(worker, store, timeout) { _, _ ->
        if (failLoad) error("init failed")
        check(loads == closes)
        loads++
        FakeEngine()
    }

    private var cache = cache(120_000)
    private fun install(marker: Int): String {
        val bytes = ByteBuffer.allocate(100).order(ByteOrder.LITTLE_ENDIAN)
            .put("LITERTLM".toByteArray()).putInt(1).putLong(24, 64)
            .putInt(32, 16).putInt(80, marker).array()
        return store.install("model.litertlm", 100, { bytes.inputStream() }) {}
    }

    private val key = install(1)
    private fun onWorker(action: () -> Unit) {
        worker.submit(action).get(5, TimeUnit.SECONDS)
    }

    @After fun finish() {
        try {
            onWorker { cache.clear() }
            assertEquals(loads, closes)
        } finally {
            worker.shutdownNow()
            dir.deleteRecursively()
        }
    }

    @Test fun tenRequestsUseOneEngineAndKeepFileLockedUntilEviction() {
        onWorker {
            repeat(10) { index ->
                cache.run(key, { enabled }) { engine, warm ->
                    assertEquals(index != 0, warm)
                    assertFalse(engine.closed)
                }
            }
            assertEquals(1, loads)
            assertEquals(0, closes)
            assertEquals("busy", assertThrows(ModelFailure::class.java) { store.remove(key) }.code)
            cache.clear()
            cache.clear()
            store.remove(key)
            assertEquals(1, closes)
        }
    }

    @Test fun disabledModeReleasesWeightsAfterEveryRequest() {
        enabled = false
        onWorker {
            repeat(10) {
                cache.run(key, { enabled }) { _, warm -> assertFalse(warm) }
                assertEquals(it + 1, closes)
            }
        }
    }

    @Test fun expiryReleasesFileAndNextRequestIsCold() {
        cache = cache(25)
        onWorker { cache.run(key, { true }) { _, _ -> } }
        assertTrue(released.await(5, TimeUnit.SECONDS))
        onWorker {
            cache.run(key, { true }) { _, warm -> assertFalse(warm) }
            assertEquals(2, loads)
        }
    }

    @Test fun sameModelDifferentBackendRequiresColdStart() {
        onWorker {
            cache.run(key, { true }, Accelerator.CPU) { _, warm -> assertFalse(warm) }
            cache.run(key, { true }, Accelerator.GPU) { _, warm -> assertFalse(warm) }
            cache.run(key, { true }, Accelerator.GPU) { _, warm -> assertTrue(warm) }
            cache.run(key, { true }, Accelerator.CPU) { _, warm -> assertFalse(warm) }
            assertEquals(3, loads)
            assertEquals(2, closes)
        }
    }

    @Test fun switchingModelsNeverHoldsTwoEngines() {
        val other = install(2)
        onWorker {
            cache.run(key, { true }) { _, _ -> }
            cache.clear(unlessKey = key)
            assertEquals(0, closes)
            cache.run(other, { true }) { _, warm -> assertFalse(warm) }
            assertEquals(1, closes)
            cache.clear(unlessKey = key)
            assertEquals(2, closes)
        }
    }

    @Test fun failedStartupAndFailedStreamBothReleaseLease() {
        onWorker {
            failLoad = true
            assertThrows(IllegalStateException::class.java) {
                cache.run(key, { true }) { _, _ -> }
            }
            failLoad = false
            cache.run(key, { true }) { _, _ -> }
            assertThrows(IllegalStateException::class.java) {
                cache.run(key, { true }) { _, warm -> assertTrue(warm); error("failed stream") }
            }
            assertEquals(1, closes)
            cache.run(key, { true }) { _, warm -> assertFalse(warm) }
        }
    }

    @Test fun cancellationDuringGenerationDiscardsEngine() {
        onWorker {
            cache.run(key, { enabled }) { _, _ -> enabled = false }
            assertEquals(1, closes)
            enabled = true
            cache.run(key, { enabled }) { _, warm -> assertFalse(warm) }
        }
    }

    @Test fun pressureDuringStreamEvictsOnlyAfterCallbackReturns() {
        onWorker {
            cache.run(key, { true }) { engine, _ ->
                engine.running = true
                worker.execute { cache.clear() }
                assertFalse(engine.closed)
                engine.running = false
            }
        }
        onWorker {
            assertEquals(1, closes)
            cache.run(key, { true }) { _, warm -> assertFalse(warm) }
        }
    }
}
