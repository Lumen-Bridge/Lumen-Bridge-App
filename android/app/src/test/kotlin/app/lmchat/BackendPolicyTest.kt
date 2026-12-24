package app.lmchat

import java.util.concurrent.CancellationException
import org.junit.Assert.*
import org.junit.Test

class BackendPolicyTest {
    private val attempts = mutableListOf<Accelerator>()
    private var notices = 0
    private var cancelled = false
    private var started = false

    private fun run(preferred: Accelerator = Accelerator.GPU, generate: (Accelerator) -> Unit) {
        generateWithFallback(preferred, { cancelled }, { started }, { notices++ }) {
            attempts.add(it)
            generate(it)
        }
    }

    @Test fun gpuSuccessDoesNotInvokeCpu() {
        run { started = true }
        assertEquals(listOf(Accelerator.GPU), attempts)
        assertEquals(0, notices)
    }

    @Test fun missingDriverRetriesOnceBeforeText() {
        run { if (it == Accelerator.GPU) throw UnsatisfiedLinkError() }
        assertEquals(listOf(Accelerator.GPU, Accelerator.CPU), attempts)
        assertEquals(1, notices)
    }

    @Test fun noRetryAfterFirstFragment() {
        assertThrows(IllegalStateException::class.java) {
            run {
                started = true
                error("stream")
            }
        }
        assertEquals(listOf(Accelerator.GPU), attempts)
        assertEquals(0, notices)
    }

    @Test fun cancelDuringLoadPreventsFallback() {
        assertThrows(IllegalStateException::class.java) {
            run {
                cancelled = true
                error("stopped")
            }
        }
        run { error("must not start") }
        assertEquals(listOf(Accelerator.GPU), attempts)
        assertEquals(0, notices)
    }

    @Test fun fileAndCancellationErrorsAreNotRetried() {
        for (error in listOf(ModelFailure("missing"), ModelFailure("busy"),
            ModelFailure("invalid"), CancellationException(), SecurityException())) {
            assertSame(error, assertThrows(Exception::class.java) { run { throw error } })
        }
        assertEquals(0, notices)
        assertFalse(attempts.contains(Accelerator.CPU))
    }

    @Test fun cpuFailureDoesNotLoop() {
        assertThrows(IllegalStateException::class.java) { run { error("both failed") } }
        assertEquals(listOf(Accelerator.GPU, Accelerator.CPU), attempts)
        assertEquals(1, notices)
        attempts.clear()
        assertThrows(IllegalStateException::class.java) {
            run(Accelerator.CPU) { error("CPU failed") }
        }
        assertEquals(listOf(Accelerator.CPU), attempts)
    }
}
