package app.lmchat

import java.io.IOException
import java.util.concurrent.CancellationException

internal enum class Accelerator { CPU, GPU }

/** Never replay a partial answer, a cancelled request or a file error. */
internal fun generateWithFallback(
    preferred: Accelerator,
    cancelled: () -> Boolean,
    started: () -> Boolean,
    onFallback: () -> Unit,
    attempt: (Accelerator) -> Unit,
) {
    if (cancelled()) return
    try {
        attempt(preferred)
        return
    } catch (failure: Throwable) {
        if (preferred != Accelerator.GPU || started() || cancelled() ||
            failure is CancellationException || failure is InterruptedException ||
            failure is IOException || failure is SecurityException ||
            (failure !is Exception && failure !is LinkageError)
        ) throw failure
    }
    // The failed engine has already been closed by EngineCache.
    if (!cancelled()) {
        onFallback()
        if (!cancelled()) attempt(Accelerator.CPU)
    }
}
