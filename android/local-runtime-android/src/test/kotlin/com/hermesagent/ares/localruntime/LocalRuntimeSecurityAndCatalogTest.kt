package com.hermesagent.ares.localruntime

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class LocalRuntimeSecurityAndCatalogTest {

    @Test
    fun messengerSenderUidAuthenticationRejectsForeignAndUnknownUids() {
        assertTrue(LocalRuntimeService.isAuthorizedCaller(sendingUid = 10245, myUid = 10245))
        assertFalse(LocalRuntimeService.isAuthorizedCaller(sendingUid = 10246, myUid = 10245))
        assertFalse(LocalRuntimeService.isAuthorizedCaller(sendingUid = -1, myUid = 10245))
        assertFalse(LocalRuntimeService.isAuthorizedCaller(sendingUid = 0, myUid = 10245))
    }

    @Test
    fun catalogRejectsArbitraryModelIdsAndPaths() {
        assertNotNull(LocalRuntimeCatalog.modelById(LocalRuntimeCatalog.DEFAULT_MODEL_ID))
        assertNotNull(LocalRuntimeCatalog.modelById(null))
        assertNull(LocalRuntimeCatalog.modelById("../../etc/passwd"))
        assertNull(LocalRuntimeCatalog.modelById("https://evil.example/model.gguf"))
        assertNull(LocalRuntimeCatalog.modelById("other-model"))
    }

    @Test
    fun contextLengthDefaultsTo2048OnLowerMemoryAnd4096OnHighMemory() {
        val gib = 1024L * 1024L * 1024L
        // 2.5 GiB emulator / 4 GiB phone -> safe 2048 context.
        assertEquals(2048, LocalRuntimeCatalog.recommendedContextLength(3L * gib, 1500L * 1024L * 1024L))
        assertEquals(2048, LocalRuntimeCatalog.recommendedContextLength(4L * gib, 2L * gib))
        // 8 GiB phone with plenty of available RAM -> 4096 context from proof.
        assertEquals(4096, LocalRuntimeCatalog.recommendedContextLength(8L * gib, 4L * gib))
    }

    @Test
    fun nativePathsStayStrictlyInsideAppPrivateFilesDir() {
        val filesDir = File("/data/user/0/com.hermesagent.ares.localdebug/files")
        val paths = LocalRuntimePaths(filesDir)
        val model = LocalRuntimeCatalog.QWEN3_0_6B_Q8_0
        assertTrue(paths.modelFile(model).path.startsWith(filesDir.path))
        assertTrue(paths.hermesHomeDir.path.startsWith(filesDir.path))
        assertTrue(paths.snapshotsDir.path.startsWith(filesDir.path))
    }

    @Test
    fun contentRangeValidatorRejectsMalformedOrMismatchedRanges() {
        assertTrue(LocalModelDownloader.validateContentRange("bytes 100-199/200", 100, 200, "100"))
        assertFalse(LocalModelDownloader.validateContentRange("bytes 50-199/200", 100, 200, "150"))
        assertFalse(LocalModelDownloader.validateContentRange("bytes 100-199/201", 100, 200, "100"))
        assertFalse(LocalModelDownloader.validateContentRange("bytes 100-199/200", 100, 200, "99"))
        assertFalse(LocalModelDownloader.validateContentRange("invalid", 100, 200, "100"))
    }
}
