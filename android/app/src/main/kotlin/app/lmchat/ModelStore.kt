package app.lmchat

import java.io.DataInputStream
import java.io.EOFException
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest

internal class ModelFailure(val code: String) : IOException(code)

/** Private storage. The existing SHA-256 filenames remain stable across upgrades. */
internal class ModelStore(
    private val root: File,
    private val available: () -> Long = { root.usableSpace },
) {
    companion object {
        private val keyPattern = Regex("[a-f0-9]{64}")
        // Flutter can reattach while a previous engine is still closing.
        private val files = Any()
        private val imports = Any()
        private var active: File? = null
    }

    private fun model(key: String): File {
        if (!keyPattern.matches(key)) throw ModelFailure("missing")
        return File(root, "$key.litertlm")
    }

    fun acquire(key: String): File = synchronized(files) {
        if (active != null) throw ModelFailure("busy")
        val file = model(key)
        if (!file.isFile) throw ModelFailure("missing")
        active = file
        file
    }

    fun release(file: File) = synchronized(files) {
        if (active === file) active = null
    }

    fun remove(key: String) = synchronized(files) {
        val file = model(key)
        if (active == file) throw ModelFailure("busy")
        for (entry in listOf(File(root, "$key.txt"), file)) {
            if (entry.exists() && !entry.delete()) throw IOException()
        }
    }

    private fun prepare() {
        if (!root.isDirectory && !root.mkdirs()) throw IOException()
        // Only this store creates import-* entries, including the previous
        // Dart implementation's private staging directories.
        root.listFiles()?.filter { it.name.startsWith("import-") }?.forEach {
            it.deleteRecursively()
        }
    }

    fun installed(): List<Map<String, Any>> = synchronized(imports) {
        prepare()
        synchronized(files) {
            (root.listFiles() ?: throw IOException()).mapNotNull { file ->
                val key = file.nameWithoutExtension
                if (!file.isFile || file.extension != "litertlm" || !keyPattern.matches(key)) {
                    return@mapNotNull null
                }
                val name = try {
                    File(root, "$key.txt").readText().trim().ifEmpty { key.take(8) }
                } catch (_: IOException) {
                    key.take(8)
                }
                mapOf("name" to name, "key" to key, "bytes" to file.length(),
                    "busy" to (active == file))
            }.sortedBy { it["name"].toString() }
        }
    }

    // LiteRT-LM 0.21.0 schema/core/litertlm_header.h and litertlm_read.cc.
    // The SDK validates the complete metadata and tensors at initialization.
    private fun readPrefix(input: DataInputStream): Pair<ByteArray, Long> {
        val bytes = ByteArray(36)
        try {
            input.readFully(bytes)
        } catch (_: EOFException) {
            throw ModelFailure("invalid")
        }
        val header = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
        val end = header.getLong(24)
        val table = header.getInt(32)
        if (String(bytes, 0, 8, Charsets.US_ASCII) != "LITERTLM" ||
            end < 40 || table < 4 || table.toLong() + 36 > end
        ) throw ModelFailure("invalid")
        if (header.getInt(8) != 1) throw ModelFailure("version")
        return bytes to end
    }

    fun checkHeader(file: File) {
        val (_, end) = file.inputStream().use { readPrefix(DataInputStream(it)) }
        if (end >= file.length()) throw ModelFailure("invalid")
    }

    private fun checkSpace(count: Long) {
        if (available() - 1024 * 1024 < count) throw ModelFailure("space")
    }

    fun install(
        name: String,
        expected: Long?,
        open: () -> InputStream,
        progress: (Long) -> Unit,
    ): String = synchronized(imports) {
        if (!name.endsWith(".litertlm", ignoreCase = true)) throw ModelFailure("invalid")
        val label = name.substringBeforeLast('.').trim().ifEmpty { "LiteRT-LM" }
        prepare()
        val size = expected?.takeIf { it > 0 }
        if (size != null) checkSpace(size)
        val stage = File.createTempFile("import-", ".part", root)
        try {
            val digest = MessageDigest.getInstance("SHA-256")
            DataInputStream(open()).use { input ->
                val (prefix, end) = readPrefix(input)
                if (size != null && end >= size) throw ModelFailure("invalid")
                var copied = prefix.size.toLong()
                stage.outputStream().use { output ->
                    output.write(prefix)
                    digest.update(prefix)
                    val block = ByteArray(256 * 1024)
                    var nextCheck = 0L
                    while (true) {
                        if (Thread.currentThread().isInterrupted) throw ModelFailure("cancelled")
                        val n = input.read(block)
                        if (n < 0) break
                        if (size != null && copied + n > size) throw ModelFailure("invalid")
                        if (copied >= nextCheck) {
                            checkSpace(n.toLong())
                            nextCheck = copied + 4 * 1024 * 1024
                        }
                        digest.update(block, 0, n)
                        output.write(block, 0, n)
                        copied += n
                        progress(copied)
                    }
                    if (copied <= end || (size != null && copied != size)) {
                        throw ModelFailure("invalid")
                    }
                    output.fd.sync()
                }
            }
            val key = digest.digest().joinToString("") { "%02x".format(it) }
            val metadata = File(root, "${stage.name}.txt")
            try {
                metadata.writeText(label)
                synchronized(files) {
                    val target = model(key)
                    if (target == active) throw ModelFailure("busy")
                    // Publish only a fully copied file, on the same filesystem.
                    if (!stage.renameTo(target)) throw IOException()
                    if (!metadata.renameTo(File(root, "$key.txt"))) throw IOException()
                }
            } finally {
                metadata.delete()
            }
            key
        } catch (e: IOException) {
            if (e !is ModelFailure && available() < 1024 * 1024) throw ModelFailure("space")
            throw e
        } finally {
            stage.delete()
        }
    }
}
