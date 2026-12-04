package com.hermesagent.ares.localruntime

import android.content.ComponentCallbacks2
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import org.json.JSONObject
import java.util.concurrent.CompletableFuture
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong

/**
 * Pure-Android main-process coordinator between `:app`'s Flutter channel host,
 * [LocalModelDownloader], and the isolated `:local_hermes` [LocalRuntimeService].
 *
 * Security & lifecycle invariants:
 * - Emits ONLY non-secret status/progress payloads to [eventListener].
 *   Session tokens are returned ONLY in the direct [startRuntime] reply callback.
 * - Single-flight start and monotonic [operationGeneration] guard prevent
 *   cross-owner or stop/start races: if [stopRuntime] advances the generation
 *   while a start is in flight, the late start compensates by stopping the
 *   worker and never exposes a stale endpoint/token.
 * - All filesystem paths and model URLs come solely from [LocalRuntimeCatalog]
 *   and [LocalRuntimePaths] derived from `applicationContext.filesDir`.
 */
class LocalRuntimeBridge(context: Context) {

    private val appContext: Context = context.applicationContext
    private val paths = LocalRuntimePaths(appContext.filesDir)
    private val downloader = LocalModelDownloader(paths)

    private val mainHandler = Handler(Looper.getMainLooper())
    private val controlExecutor = Executors.newSingleThreadExecutor { r ->
        Thread(r, "ares-local-runtime-ctrl").apply { isDaemon = true }
    }
    private val downloadExecutor = Executors.newSingleThreadExecutor { r ->
        Thread(r, "ares-local-model-dl").apply { isDaemon = true }
    }
    private val replyThread = HandlerThread("ares-local-ipc-reply").apply { start() }

    private val operationGeneration = AtomicLong(0L)
    private val startInFlight = AtomicBoolean(false)

    init {
        val model = LocalRuntimeCatalog.QWEN3_0_6B_Q8_0
        val finalFile = paths.modelFile(model)
        val markerFile = paths.modelVerifiedMarker(model)
        if (finalFile.isFile && finalFile.length() == model.expectedBytes && !markerFile.isFile) {
            downloadExecutor.execute {
                if (downloader.verifyInstalledModel(model)) {
                    emitStatus()
                }
            }
        }
    }

    @Volatile
    private var eventListener: ((Map<String, Any?>) -> Unit)? = null

    @Volatile
    private var runtimeState: String = "stopped" // stopped | starting | running | stopping | error

    @Volatile
    private var runtimePort: Int = 0

    @Volatile
    private var runtimeContextLength: Int = 0

    @Volatile
    private var runtimeErrorCode: String? = null

    @Volatile
    private var runtimeErrorMessage: String? = null

    private val serviceLock = Any()
    private var bound = false
    private var serviceMessenger: Messenger? = null
    private var bindFuture: CompletableFuture<Messenger>? = null
    private val pendingReplies = mutableMapOf<Long, CompletableFuture<JSONObject>>()
    private val replySeq = AtomicLong(1L)

    private val replyMessenger = Messenger(
        object : Handler(replyThread.looper) {
            override fun handleMessage(msg: Message) {
                val seq = msg.data?.getLong(LocalRuntimeService.KEY_GENERATION, 0L) ?: 0L
                val raw = msg.data?.getString(LocalRuntimeService.KEY_RESULT_JSON) ?: "{}"
                val future = synchronized(serviceLock) { pendingReplies.remove(seq) }
                if (future != null) {
                    val parsed = runCatching { JSONObject(raw) }
                        .getOrElse { JSONObject().put("ok", false).put("error", "invalid_reply") }
                    future.complete(parsed)
                }
            }
        },
    )

    private val serviceConnection = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName?, service: IBinder?) {
            val m = Messenger(service)
            val fut: CompletableFuture<Messenger>?
            synchronized(serviceLock) {
                serviceMessenger = m
                fut = bindFuture
            }
            fut?.complete(m)
        }

        override fun onServiceDisconnected(name: ComponentName?) {
            val wasRunning = runtimeState == "running" || runtimeState == "starting"
            synchronized(serviceLock) {
                serviceMessenger = null
                bindFuture = null
                val pending = pendingReplies.values.toList()
                pendingReplies.clear()
                pending.forEach {
                    it.complete(
                        JSONObject()
                            .put("ok", false)
                            .put("error_code", "worker_disconnected")
                            .put("error", "Local Hermes worker process disconnected."),
                    )
                }
            }
            if (wasRunning) {
                runtimePort = 0
                runtimeContextLength = 0
                runtimeState = "stopped"
                runtimeErrorCode = "worker_disconnected"
                runtimeErrorMessage = "Local Hermes worker stopped unexpectedly."
                emitStatus()
            }
        }
    }

    fun setEventListener(listener: ((Map<String, Any?>) -> Unit)?) {
        eventListener = listener
        if (listener != null) {
            emitStatus()
        }
    }

    fun getCapabilities(): Map<String, Any?> {
        val preflight = DevicePreflightProbe.probe(appContext)
        val model = LocalRuntimeCatalog.QWEN3_0_6B_Q8_0
        return mapOf(
            "supported" to preflight.supported,
            "buildEnabled" to true,
            "reason" to preflight.unsupportedReason,
            "abi" to preflight.abi,
            "apiLevel" to preflight.apiLevel,
            "totalRamBytes" to preflight.totalRamBytes,
            "availableRamBytes" to preflight.availableRamBytes,
            "freeStorageBytes" to preflight.freeStorageBytes,
            "requiredFreeStorageBytes" to LocalRuntimeCatalog.requiredFreeStorageBytes(model),
            "estimatedMinRuntimeRamBytes" to model.estimatedMinRuntimeRamBytes,
            "recommendedContextLength" to preflight.recommendedContextLength,
            "recommendedThreads" to preflight.recommendedThreads,
            "storageSufficient" to preflight.storageSufficient,
            "memorySufficient" to preflight.memorySufficient,
            "runtimeForkCommit" to LocalRuntimeCatalog.HERMES_FORK_COMMIT,
            "runtimeForkShort" to LocalRuntimeCatalog.HERMES_FORK_SHORT,
            "runtimeUpstreamBaseCommit" to LocalRuntimeCatalog.HERMES_UPSTREAM_BASE_COMMIT,
            "runtimeUpstreamBaseShort" to LocalRuntimeCatalog.HERMES_UPSTREAM_BASE_SHORT,
            "runtimeForkBranch" to LocalRuntimeCatalog.HERMES_FORK_BRANCH,
            "runtimePublishedUpstream" to false,
            "llamaCppCommit" to LocalRuntimeCatalog.LLAMA_CPP_COMMIT,
            "singlePinnedModelOnly" to true,
            "basicChatTextOnly" to true,
            "model" to mapOf(
                "id" to model.id,
                "displayName" to model.displayName,
                "filename" to model.filename,
                "repository" to model.repository,
                "revision" to model.revision,
                "expectedBytes" to model.expectedBytes,
                "expectedSha256" to model.expectedSha256,
                "license" to model.license,
                "fp16KvBytesAt4096" to model.fp16KvBytesAt4096,
            ),
        )
    }

    /**
     * Non-secret status map. NEVER contains session tokens or credentials.
     */
    fun getStatus(): Map<String, Any?> {
        val model = LocalRuntimeCatalog.QWEN3_0_6B_Q8_0
        val dl = downloader.currentSnapshot(model)
        val modelInstalled = dl.state == LocalModelDownloader.State.READY
        return mapOf(
            "supported" to DevicePreflightProbe.probe(appContext).supported,
            "runtimeState" to runtimeState,
            "running" to (runtimeState == "running" && runtimePort > 0),
            "port" to if (runtimeState == "running") runtimePort else 0,
            "nCtx" to if (runtimeState == "running") runtimeContextLength else 0,
            "runtimeErrorCode" to runtimeErrorCode,
            "runtimeErrorMessage" to runtimeErrorMessage,
            "modelId" to model.id,
            "modelInstalled" to modelInstalled,
            "downloadState" to dl.state.name.lowercase(),
            "downloadedBytes" to dl.downloadedBytes,
            "totalBytes" to dl.totalBytes,
            "downloadErrorCode" to dl.errorCode,
            "downloadErrorMessage" to dl.errorMessage,
            "generation" to operationGeneration.get(),
        )
    }

    fun startDownload(modelId: String?, callback: (Map<String, Any?>) -> Unit) {
        val model = LocalRuntimeCatalog.modelById(modelId)
        if (model == null) {
            postCallback(callback, mapOf("ok" to false, "errorCode" to "unknown_model", "error" to "Unsupported local model id."))
            return
        }
        val preflight = DevicePreflightProbe.probe(appContext)
        if (!preflight.supported) {
            postCallback(callback, mapOf("ok" to false, "errorCode" to (preflight.unsupportedReason ?: "unsupported"), "error" to "This device is not supported for local Hermes."))
            return
        }
        val alreadyInstalled = downloader.inspectOnDisk(model).state == LocalModelDownloader.State.READY
        if (!alreadyInstalled && !preflight.storageSufficient) {
            postCallback(
                callback,
                mapOf(
                    "ok" to false,
                    "errorCode" to "insufficient_storage",
                    "error" to "Not enough free storage to download and verify the model.",
                ),
            )
            return
        }
        if (downloader.isDownloading()) {
            postCallback(callback, mapOf("ok" to false, "errorCode" to "download_in_progress", "error" to "Model download is already running."))
            return
        }
        downloadExecutor.execute {
            val snap = downloader.downloadBlocking(model) { emitStatus() }
            emitStatus()
            postCallback(
                callback,
                mapOf(
                    "ok" to (snap.state == LocalModelDownloader.State.READY || snap.state == LocalModelDownloader.State.PAUSED),
                    "downloadState" to snap.state.name.lowercase(),
                    "downloadedBytes" to snap.downloadedBytes,
                    "totalBytes" to snap.totalBytes,
                    "errorCode" to snap.errorCode,
                    "error" to snap.errorMessage,
                ),
            )
        }
    }

    fun pauseDownload(): Map<String, Any?> {
        downloader.pause()
        emitStatus()
        return getStatus()
    }

    fun cancelDownload(): Map<String, Any?> {
        downloader.cancel(LocalRuntimeCatalog.QWEN3_0_6B_Q8_0)
        emitStatus()
        return getStatus()
    }

    fun deleteModel(modelId: String?, callback: (Map<String, Any?>) -> Unit) {
        val model = LocalRuntimeCatalog.modelById(modelId)
        if (model == null) {
            postCallback(callback, mapOf("ok" to false, "errorCode" to "unknown_model", "error" to "Unsupported local model id."))
            return
        }
        stopRuntime {
            val ok = downloader.deleteInstalled(model)
            emitStatus()
            postCallback(callback, mapOf("ok" to ok, "modelInstalled" to false))
        }
    }

    /**
     * Single-flight startup. Returns `{ok, port, token, modelId, nCtx, generation}`
     * ONLY in [callback] (never emits `token` to EventChannel or logs).
     */
    fun startRuntime(modelId: String?, callback: (Map<String, Any?>) -> Unit) {
        val model = LocalRuntimeCatalog.modelById(modelId)
        if (model == null) {
            postCallback(callback, mapOf("ok" to false, "errorCode" to "unknown_model", "error" to "Unsupported local model id."))
            return
        }
        val preflight = DevicePreflightProbe.probe(appContext)
        if (!preflight.supported) {
            postCallback(callback, mapOf("ok" to false, "errorCode" to (preflight.unsupportedReason ?: "unsupported"), "error" to "Device does not support local Hermes."))
            return
        }
        if (!startInFlight.compareAndSet(false, true)) {
            postCallback(callback, mapOf("ok" to false, "errorCode" to "start_in_progress", "error" to "Local Hermes is already starting."))
            return
        }

        val myGen = operationGeneration.incrementAndGet()
        runtimeState = "starting"
        runtimeErrorCode = null
        runtimeErrorMessage = null
        emitStatus()

        controlExecutor.execute {
            try {
                if (!downloader.verifyInstalledModel(model)) {
                    failStart(myGen, "model_not_installed", "Download and verify Qwen3 0.6B before starting Local Hermes.", callback)
                    return@execute
                }
                if (operationGeneration.get() != myGen) {
                    cancelledStart(myGen, callback)
                    return@execute
                }

                val messenger = bindWorkerBlocking(timeoutSeconds = 15L)
                if (operationGeneration.get() != myGen) {
                    sendStopBestEffort(messenger)
                    cancelledStart(myGen, callback)
                    return@execute
                }

                val payload = Bundle().apply {
                    putString(LocalRuntimeService.KEY_MODEL_ID, model.id)
                    putInt(LocalRuntimeService.KEY_N_CTX, preflight.recommendedContextLength)
                    putInt(LocalRuntimeService.KEY_N_THREADS, preflight.recommendedThreads)
                }
                val reply = sendWorkerRpc(
                    messenger = messenger,
                    what = LocalRuntimeService.MSG_START_RUNTIME,
                    extras = payload,
                    timeoutSeconds = 90L,
                )

                // Compensate late start if stopRuntime() or a newer operation superseded us!
                if (operationGeneration.get() != myGen) {
                    sendStopBestEffort(messenger)
                    cancelledStart(myGen, callback)
                    return@execute
                }

                if (!reply.optBoolean("ok", false)) {
                    val code = reply.optString("error_code", "startup_failed")
                    val err = reply.optString("error", "Local Hermes failed to start.")
                    failStart(myGen, code, err, callback)
                    return@execute
                }

                val port = reply.optInt("port", 0)
                val token = reply.optString("token", "")
                val nCtx = reply.optInt("n_ctx", preflight.recommendedContextLength)
                if (port <= 0 || token.isEmpty()) {
                    sendStopBestEffort(messenger)
                    failStart(myGen, "invalid_endpoint", "Local Hermes did not return a valid loopback endpoint.", callback)
                    return@execute
                }

                runtimePort = port
                runtimeContextLength = nCtx
                runtimeState = "running"
                runtimeErrorCode = null
                runtimeErrorMessage = null
                emitStatus()

                // Secret token is delivered ONLY in this direct MethodChannel reply.
                postCallback(
                    callback,
                    mapOf(
                        "ok" to true,
                        "port" to port,
                        "token" to token,
                        "modelId" to model.id,
                        "nCtx" to nCtx,
                        "generation" to myGen,
                    ),
                )
            } catch (t: Throwable) {
                if (operationGeneration.get() != myGen) {
                    cancelledStart(myGen, callback)
                } else {
                    failStart(myGen, t.javaClass.simpleName, t.message ?: "Local Hermes failed to start.", callback)
                }
            } finally {
                startInFlight.set(false)
            }
        }
    }

    fun stopRuntime(callback: (Map<String, Any?>) -> Unit = {}) {
        // Advance generation immediately so any in-flight start compensates on completion.
        val stopGen = operationGeneration.incrementAndGet()
        runtimeState = "stopping"
        runtimePort = 0
        runtimeContextLength = 0
        runtimeErrorCode = null
        runtimeErrorMessage = null
        emitStatus()

        controlExecutor.execute {
            try {
                val messenger = synchronized(serviceLock) { serviceMessenger }
                if (messenger != null) {
                    runCatching {
                        sendWorkerRpc(
                            messenger = messenger,
                            what = LocalRuntimeService.MSG_STOP_RUNTIME,
                            extras = Bundle(),
                            timeoutSeconds = 20L,
                        )
                    }
                }
                unbindWorkerSafe()
            } finally {
                if (operationGeneration.get() == stopGen) {
                    runtimeState = "stopped"
                    runtimePort = 0
                    runtimeContextLength = 0
                    emitStatus()
                }
                postCallback(callback, mapOf("ok" to true, "generation" to stopGen))
            }
        }
    }

    @Suppress("DEPRECATION")
    fun onTrimMemory(level: Int) {
        if (level >= ComponentCallbacks2.TRIM_MEMORY_RUNNING_CRITICAL ||
            level == ComponentCallbacks2.TRIM_MEMORY_COMPLETE
        ) {
            if (runtimeState == "running" || runtimeState == "starting") {
                stopRuntime {}
            }
        }
    }

    fun detach(isFinishing: Boolean) {
        eventListener = null
        if (isFinishing) {
            downloader.pause()
            stopRuntime {}
        }
    }

    private fun failStart(
        gen: Long,
        code: String,
        message: String,
        callback: (Map<String, Any?>) -> Unit,
    ) {
        if (operationGeneration.get() == gen) {
            runtimePort = 0
            runtimeContextLength = 0
            runtimeState = "error"
            runtimeErrorCode = code
            runtimeErrorMessage = message
            emitStatus()
        }
        postCallback(callback, mapOf("ok" to false, "errorCode" to code, "error" to message, "generation" to gen))
    }

    private fun cancelledStart(gen: Long, callback: (Map<String, Any?>) -> Unit) {
        postCallback(
            callback,
            mapOf(
                "ok" to false,
                "cancelled" to true,
                "errorCode" to "cancelled",
                "error" to "Local Hermes start was cancelled.",
                "generation" to gen,
            ),
        )
    }

    private fun sendStopBestEffort(messenger: Messenger) {
        runCatching {
            sendWorkerRpc(
                messenger = messenger,
                what = LocalRuntimeService.MSG_STOP_RUNTIME,
                extras = Bundle(),
                timeoutSeconds = 10L,
            )
        }
    }

    private fun bindWorkerBlocking(timeoutSeconds: Long): Messenger {
        val future: CompletableFuture<Messenger>
        var needBind = false
        synchronized(serviceLock) {
            serviceMessenger?.let { return it }
            val existing = bindFuture
            if (existing != null) {
                future = existing
            } else {
                future = CompletableFuture()
                bindFuture = future
                needBind = true
            }
        }
        if (needBind) {
            val intent = Intent(appContext, LocalRuntimeService::class.java)
            val ok = appContext.bindService(intent, serviceConnection, Context.BIND_AUTO_CREATE)
            synchronized(serviceLock) {
                bound = ok
                if (!ok) {
                    bindFuture = null
                    future.completeExceptionally(IllegalStateException("Failed to bind LocalRuntimeService"))
                }
            }
        }
        return future.get(timeoutSeconds, TimeUnit.SECONDS)
    }

    private fun unbindWorkerSafe() {
        val shouldUnbind: Boolean
        synchronized(serviceLock) {
            shouldUnbind = bound
            bound = false
            serviceMessenger = null
            bindFuture = null
        }
        if (shouldUnbind) {
            runCatching { appContext.unbindService(serviceConnection) }
        }
    }

    private fun sendWorkerRpc(
        messenger: Messenger,
        what: Int,
        extras: Bundle,
        timeoutSeconds: Long,
    ): JSONObject {
        val seq = replySeq.getAndIncrement()
        val future = CompletableFuture<JSONObject>()
        synchronized(serviceLock) {
            pendingReplies[seq] = future
        }
        val msg = Message.obtain(null, what).apply {
            replyTo = replyMessenger
            data = Bundle(extras).apply {
                putLong(LocalRuntimeService.KEY_GENERATION, seq)
            }
        }
        try {
            messenger.send(msg)
        } catch (t: Throwable) {
            synchronized(serviceLock) { pendingReplies.remove(seq) }
            throw t
        }
        return try {
            future.get(timeoutSeconds, TimeUnit.SECONDS)
        } finally {
            synchronized(serviceLock) { pendingReplies.remove(seq) }
        }
    }

    private fun emitStatus() {
        val listener = eventListener ?: return
        val snapshot = getStatus()
        mainHandler.post { listener(snapshot) }
    }

    private fun postCallback(callback: (Map<String, Any?>) -> Unit, value: Map<String, Any?>) {
        mainHandler.post { callback(value) }
    }
}
