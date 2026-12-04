package com.hermesagent.ares.localruntime

import com.sun.net.httpserver.HttpServer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.net.InetSocketAddress
import java.security.MessageDigest
import java.util.concurrent.atomic.AtomicInteger

class LocalModelDownloaderTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    private fun sha256Hex(bytes: ByteArray): String =
        MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }

    private fun makeModel(payload: ByteArray, url: String, shaOverride: String? = null, sizeOverride: Long? = null) =
        PinnedLocalModel(
            id = "test-model",
            displayName = "Test Model",
            filename = "test-model.gguf",
            repository = "https://example.invalid/test",
            revision = "0000000000000000000000000000000000000000",
            downloadUrl = url,
            expectedBytes = sizeOverride ?: payload.size.toLong(),
            expectedSha256 = shaOverride ?: sha256Hex(payload),
            license = "Apache-2.0",
            fp16KvBytesAt4096 = 1024L,
            estimatedMinRuntimeRamBytes = 1024L,
        )

    @Test
    fun downloadsVerifiesSha256AndPublishesAtomically() {
        val payload = ByteArray(128 * 1024) { (it % 251).toByte() }
        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/model.gguf") { ex ->
            ex.responseHeaders.add("ETag", "\"etag-v1\"")
            ex.sendResponseHeaders(200, payload.size.toLong())
            ex.responseBody.use { it.write(payload) }
        }
        server.start()
        try {
            val paths = LocalRuntimePaths(tempFolder.newFolder("files"))
            val downloader = LocalModelDownloader(paths, allowLoopbackHttpForTests = true)
            val url = "http://127.0.0.1:${server.address.port}/model.gguf"
            val model = makeModel(payload, url)

            val snap = downloader.downloadBlocking(model)
            assertEquals(LocalModelDownloader.State.READY, snap.state)
            assertEquals(payload.size.toLong(), snap.downloadedBytes)
            assertTrue(paths.modelFile(model).isFile)
            assertFalse(paths.modelPartialFile(model).exists())
            assertTrue(downloader.verifyInstalledModel(model))
        } finally {
            server.stop(0)
        }
    }

    @Test
    fun rejectsSha256MismatchAndNeverClaimsReady() {
        val payload = "corrupted-model-bytes".toByteArray()
        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/bad.gguf") { ex ->
            ex.sendResponseHeaders(200, payload.size.toLong())
            ex.responseBody.use { it.write(payload) }
        }
        server.start()
        try {
            val paths = LocalRuntimePaths(tempFolder.newFolder("files-sha"))
            val downloader = LocalModelDownloader(paths, allowLoopbackHttpForTests = true)
            val model = makeModel(
                payload,
                "http://127.0.0.1:${server.address.port}/bad.gguf",
                shaOverride = "0".repeat(64),
            )

            val snap = downloader.downloadBlocking(model)
            assertEquals(LocalModelDownloader.State.ERROR, snap.state)
            assertEquals("sha256_mismatch", snap.errorCode)
            assertFalse(paths.modelFile(model).exists())
            assertFalse(paths.modelPartialFile(model).exists())
            assertFalse(downloader.verifyInstalledModel(model))
        } finally {
            server.stop(0)
        }
    }

    @Test
    fun resumesFromPartialWith206AndMatchingEtag() {
        val payload = ByteArray(96 * 1024) { ((it * 7) % 256).toByte() }
        val requests = AtomicInteger(0)
        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/resume.gguf") { ex ->
            requests.incrementAndGet()
            val range = ex.requestHeaders.getFirst("Range")
            ex.responseHeaders.add("ETag", "\"strong-1\"")
            if (range != null && range.startsWith("bytes=")) {
                val start = range.removePrefix("bytes=").removeSuffix("-").toInt()
                val slice = payload.copyOfRange(start, payload.size)
                ex.responseHeaders.add("Content-Range", "bytes $start-${payload.size - 1}/${payload.size}")
                ex.sendResponseHeaders(206, slice.size.toLong())
                ex.responseBody.use { it.write(slice) }
            } else {
                ex.sendResponseHeaders(200, payload.size.toLong())
                ex.responseBody.use { it.write(payload) }
            }
        }
        server.start()
        try {
            val paths = LocalRuntimePaths(tempFolder.newFolder("files-resume"))
            val downloader = LocalModelDownloader(paths, allowLoopbackHttpForTests = true)
            val model = makeModel(payload, "http://127.0.0.1:${server.address.port}/resume.gguf")

            // Seed a durable partial + matching ETag metadata (simulating a prior pause).
            paths.modelsDir.mkdirs()
            val half = payload.size / 2
            paths.modelPartialFile(model).writeBytes(payload.copyOfRange(0, half))
            paths.modelMetaFile(model).writeText(
                """{"model_id":"test-model","etag":"\"strong-1\"","total_bytes":${payload.size}}""",
            )

            val snap = downloader.downloadBlocking(model)
            assertEquals(LocalModelDownloader.State.READY, snap.state)
            assertEquals(1, requests.get())
            assertTrue(paths.modelFile(model).readBytes().contentEquals(payload))
        } finally {
            server.stop(0)
        }
    }

    @Test
    fun restartsCleanlyFromZeroOnEtagMismatchOrMalformedRange() {
        val payload = ByteArray(64 * 1024) { ((it * 13) % 256).toByte() }
        val requests = AtomicInteger(0)
        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/etag-change.gguf") { ex ->
            val call = requests.incrementAndGet()
            val range = ex.requestHeaders.getFirst("Range")
            ex.responseHeaders.add("ETag", "\"new-etag-v2\"")
            if (call == 1 && range != null) {
                // Return malformed Content-Range + changed ETag -> must restart from 0!
                ex.responseHeaders.add("Content-Range", "bytes 0-10/999999")
                ex.sendResponseHeaders(206, 11)
                ex.responseBody.use { it.write(ByteArray(11)) }
            } else {
                ex.sendResponseHeaders(200, payload.size.toLong())
                ex.responseBody.use { it.write(payload) }
            }
        }
        server.start()
        try {
            val paths = LocalRuntimePaths(tempFolder.newFolder("files-etag"))
            val downloader = LocalModelDownloader(paths, allowLoopbackHttpForTests = true)
            val model = makeModel(payload, "http://127.0.0.1:${server.address.port}/etag-change.gguf")

            // Seed stale partial from old ETag.
            paths.modelsDir.mkdirs()
            paths.modelPartialFile(model).writeBytes(ByteArray(1024) { 0x55 })
            paths.modelMetaFile(model).writeText(
                """{"model_id":"test-model","etag":"\"old-etag-v1\"","total_bytes":${payload.size}}""",
            )

            val snap = downloader.downloadBlocking(model)
            assertEquals(LocalModelDownloader.State.READY, snap.state)
            assertEquals(2, requests.get())
            assertTrue(paths.modelFile(model).readBytes().contentEquals(payload))
        } finally {
            server.stop(0)
        }
    }

    @Test
    fun refusesNonHttpsUrlWhenLoopbackTestOverrideDisabled() {
        val payload = "hello".toByteArray()
        val paths = LocalRuntimePaths(tempFolder.newFolder("files-https"))
        val downloader = LocalModelDownloader(paths, allowLoopbackHttpForTests = false)
        val model = makeModel(payload, "http://127.0.0.1:8080/model.gguf")

        val snap = downloader.downloadBlocking(model)
        assertEquals(LocalModelDownloader.State.ERROR, snap.state)
        assertEquals("insecure_url", snap.errorCode)
        assertFalse(paths.modelFile(model).exists())
    }
}
