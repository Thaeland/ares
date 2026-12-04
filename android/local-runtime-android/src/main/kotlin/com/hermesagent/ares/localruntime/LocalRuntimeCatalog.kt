package com.hermesagent.ares.localruntime

import android.app.ActivityManager
import android.content.Context
import android.os.Build
import android.os.StatFs
import java.io.File

/**
 * Single pinned on-device model specification and verified runtime provenance.
 *
 * All filesystem paths are derived natively from [Context.getFilesDir]; Dart
 * never supplies filesystem paths, URLs, or commands.
 */
data class PinnedLocalModel(
    val id: String,
    val displayName: String,
    val filename: String,
    val repository: String,
    val revision: String,
    val downloadUrl: String,
    val expectedBytes: Long,
    val expectedSha256: String,
    val license: String,
    val fp16KvBytesAt4096: Long,
    val estimatedMinRuntimeRamBytes: Long,
)

object LocalRuntimeCatalog {
    const val HERMES_FORK_COMMIT = "838c44a941ce2cbbfb93cb51265d9e40d0e4e585"
    const val HERMES_FORK_SHORT = "838c44a9"
    const val HERMES_UPSTREAM_BASE_COMMIT = "13bed071c448c7b2d63a89cc1db1eae2005aaf35"
    const val HERMES_UPSTREAM_BASE_SHORT = "13bed071"
    const val HERMES_FORK_BRANCH = "mobile-runtime/android-portability"
    const val LLAMA_CPP_COMMIT = "1579b02545274244eb159d204218d8dfab37baf0"

    const val DEFAULT_MODEL_ID = "qwen3-0.6b-q8_0"

    // Exact verified pin from android/local-runtime/llama.lock.json.
    val QWEN3_0_6B_Q8_0 = PinnedLocalModel(
        id = DEFAULT_MODEL_ID,
        displayName = "Qwen3 0.6B (Q8_0)",
        filename = "Qwen3-0.6B-Q8_0.gguf",
        repository = "https://huggingface.co/Qwen/Qwen3-0.6B-GGUF",
        revision = "23749fefcc72300e3a2ad315e1317431b06b590a",
        downloadUrl = "https://huggingface.co/Qwen/Qwen3-0.6B-GGUF/resolve/23749fefcc72300e3a2ad315e1317431b06b590a/Qwen3-0.6B-Q8_0.gguf",
        expectedBytes = 639_446_688L,
        expectedSha256 = "9465e63a22add5354d9bb4b99e90117043c7124007664907259bd16d043bb031",
        license = "Apache-2.0",
        fp16KvBytesAt4096 = 469_762_048L,
        // Observed emulator peak VmHWM was ~1.81 GiB at 4096 ctx (~1.5 GiB at 2048 ctx).
        // Never equate 639 MB weight file size with total runtime RAM!
        estimatedMinRuntimeRamBytes = 1_600_000_000L,
    )

    fun modelById(modelId: String?): PinnedLocalModel? =
        if (modelId == null || modelId == DEFAULT_MODEL_ID) QWEN3_0_6B_Q8_0 else null

    /**
     * Choose a safe context window based on observed device RAM.
     * On lower-memory devices (<= 4.5 GiB total RAM or < 2.2 GiB available RAM),
     * default to 2048 context (supported by fork 838c44a9's bounded zero-tool floor);
     * otherwise use 4096 from the A5/A6 proof.
     */
    fun recommendedContextLength(totalRamBytes: Long, availableRamBytes: Long): Int {
        val fourPointFiveGiB = 4_831_838_208L
        val twoPointTwoGiB = 2_362_232_012L
        return if (totalRamBytes > fourPointFiveGiB && availableRamBytes > twoPointTwoGiB) {
            4096
        } else {
            2048
        }
    }

    fun recommendedThreads(): Int {
        val cores = Runtime.getRuntime().availableProcessors()
        return when {
            cores >= 6 -> 4
            cores >= 4 -> 2
            else -> 2
        }
    }

    /** Require weight size + 300 MiB headroom for safe download & staging. */
    fun requiredFreeStorageBytes(model: PinnedLocalModel): Long =
        model.expectedBytes + 300L * 1024L * 1024L
}

class LocalRuntimePaths(private val filesDir: File) {
    val modelsDir: File get() = File(filesDir, "local-models")
    val runtimeRoot: File get() = File(filesDir, "local-hermes")
    val hermesHomeDir: File get() = File(runtimeRoot, "home")
    val snapshotsDir: File get() = File(runtimeRoot, "snapshots")
    val bundleDir: File get() = File(runtimeRoot, "bundle")

    fun modelFile(model: PinnedLocalModel): File = File(modelsDir, model.filename)
    fun modelPartialFile(model: PinnedLocalModel): File = File(modelsDir, "${model.filename}.part")
    fun modelMetaFile(model: PinnedLocalModel): File = File(modelsDir, "${model.filename}.part.meta.json")
    fun modelVerifiedMarker(model: PinnedLocalModel): File = File(modelsDir, "${model.filename}.verified.sha256")
}

data class DevicePreflight(
    val supported: Boolean,
    val unsupportedReason: String?,
    val abi: String,
    val apiLevel: Int,
    val totalRamBytes: Long,
    val availableRamBytes: Long,
    val freeStorageBytes: Long,
    val recommendedContextLength: Int,
    val recommendedThreads: Int,
    val storageSufficient: Boolean,
    val memorySufficient: Boolean,
)

object DevicePreflightProbe {
    fun probe(context: Context): DevicePreflight {
        val abis = Build.SUPPORTED_ABIS ?: emptyArray()
        val hasArm64 = abis.contains("arm64-v8a")
        val primaryAbi = abis.firstOrNull() ?: "unknown"
        val apiLevel = Build.VERSION.SDK_INT

        val am = context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
        val memInfo = ActivityManager.MemoryInfo()
        if (am != null) {
            am.getMemoryInfo(memInfo)
        }
        val totalRam = memInfo.totalMem
        val availRam = memInfo.availMem

        val freeStorage = try {
            val stat = StatFs(context.filesDir.absolutePath)
            stat.availableBytes
        } catch (_: Throwable) {
            0L
        }

        val unsupportedReason = when {
            !hasArm64 -> "unsupported_abi"
            apiLevel < 24 -> "unsupported_api"
            else -> null
        }

        val model = LocalRuntimeCatalog.QWEN3_0_6B_Q8_0
        val recCtx = LocalRuntimeCatalog.recommendedContextLength(totalRam, availRam)
        val storageOk = freeStorage >= LocalRuntimeCatalog.requiredFreeStorageBytes(model)
        // Minimum ~2.0 GiB total RAM to safely load 639 MB weights + 2048 KV + CPython + Flutter.
        val minTotalRam = 2_000_000_000L
        val memOk = totalRam >= minTotalRam

        return DevicePreflight(
            supported = unsupportedReason == null,
            unsupportedReason = unsupportedReason,
            abi = primaryAbi,
            apiLevel = apiLevel,
            totalRamBytes = totalRam,
            availableRamBytes = availRam,
            freeStorageBytes = freeStorage,
            recommendedContextLength = recCtx,
            recommendedThreads = LocalRuntimeCatalog.recommendedThreads(),
            storageSufficient = storageOk,
            memorySufficient = memOk,
        )
    }
}
