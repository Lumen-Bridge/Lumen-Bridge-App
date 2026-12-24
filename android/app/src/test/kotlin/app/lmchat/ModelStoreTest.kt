package app.lmchat

import java.io.File
import java.io.IOException
import java.io.InputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.file.Files
import java.security.MessageDigest
import org.junit.After
import org.junit.Assert.*
import org.junit.Test

class ModelStoreTest {
    private val dir = Files.createTempDirectory("litert-store").toFile()
    private val store = ModelStore(dir)
    // Synthetic container prefix, not executable weights.
    private val sample = ByteBuffer.allocate(600_000).order(ByteOrder.LITTLE_ENDIAN)
        .put("LITERTLM".toByteArray()).putInt(1).putLong(24, 64).putInt(32, 16).array()

    private fun load(bytes: ByteArray = sample, name: String = "Test.litertlm") =
        store.install(name, bytes.size.toLong(), { bytes.inputStream() }) {}

    private fun fails(code: String, action: () -> Unit) {
        assertEquals(code, assertThrows(ModelFailure::class.java, action).code)
    }

    @After fun cleanup() { dir.deleteRecursively() }

    @Test fun streamsAndDeduplicatesByContent() {
        val events = mutableListOf<Long>()
        val key = store.install("Test.litertlm", null, { sample.inputStream() }) { events.add(it) }
        assertEquals(sample.size.toLong(), events.last())
        assertTrue(events.size > 1 && events.zipWithNext().all { it.first < it.second })
        val digest = MessageDigest.getInstance("SHA-256").digest(sample)
        assertEquals(digest.joinToString("") { "%02x".format(it) }, key)
        assertEquals(key, load())
        assertEquals("Test", store.installed().single()["name"])
        assertArrayEquals(sample, File(dir, "$key.litertlm").readBytes())
        store.remove(key)
        assertTrue(dir.list()!!.isEmpty())
    }

    @Test fun rejectsBadInputBeforePublication() {
        fails("invalid") { load(byteArrayOf()) }
        fails("invalid") { load(name = "bad.txt") }
        fails("invalid") { load(ByteArray(100)) }
        fails("invalid") { load(sample.copyOf(64)) }
        fails("invalid") { load(sample.clone().apply { this[32] = 100 }) }
        fails("version") { load(sample.clone().apply { this[8] = 2 }) }
        fails("invalid") {
            store.install("Test.litertlm", 700_000, { sample.inputStream() }) {}
        }
        assertTrue(dir.list()!!.isEmpty())
    }

    @Test fun checksSpaceBeforeOpeningAndDuringUnknownSizeCopy() {
        val full = ModelStore(dir) { 0 }
        fails("space") { full.install("a.litertlm", 100, { error("opened") }) {} }
        fails("space") { full.install("a.litertlm", null, { sample.inputStream() }) {} }
        assertTrue(dir.list()!!.isEmpty())
    }

    @Test fun failuresKeepExistingModelAndAllowRetry() {
        val key = load()
        assertThrows(SecurityException::class.java) {
            store.install("a.litertlm", null, { throw SecurityException() }) {}
        }
        val broken = object : InputStream() {
            var index = 0
            override fun read(): Int {
                if (index >= 300_000) throw IOException()
                return sample[index++].toInt() and 255
            }
        }
        assertThrows(IOException::class.java) {
            store.install("a.litertlm", null, { broken }) {}
        }
        assertFalse(dir.list()!!.any { it.startsWith("import-") })
        assertEquals(key, store.installed().single()["key"])
        assertEquals(key, load())
    }

    @Test fun protectsActiveFileUntilReleasedAcrossReattachment() {
        val key = load()
        val second = ModelStore(dir)
        val file = store.acquire(key)
        try {
            store.checkHeader(file)
            fails("busy") { second.remove(key) }
            fails("busy") { second.acquire(key) }
            fails("busy") { load() }
            assertTrue(file.exists())
        } finally {
            store.release(file)
        }
        second.remove(key)
        fails("missing") { store.acquire(key) }
        fails("missing") { store.remove("../bad") }
    }

    @Test fun cleansOldStagingAndRepairsTruncatedFile() {
        val key = load()
        val file = File(dir, "$key.litertlm")
        file.writeBytes(sample.copyOf(12))
        fails("invalid") { store.checkHeader(file) }
        File(dir, "import-123.part").writeBytes(sample)
        File(dir, "import-old").mkdir()
        File(dir, "import-old/model").writeBytes(sample)
        File(dir, "other.txt").writeText("keep")
        assertEquals(key, store.installed().single()["key"])
        assertFalse(dir.list()!!.any { it.startsWith("import-") })
        assertTrue(File(dir, "other.txt").exists())
        assertEquals(key, load())
        store.checkHeader(file)
    }
}
