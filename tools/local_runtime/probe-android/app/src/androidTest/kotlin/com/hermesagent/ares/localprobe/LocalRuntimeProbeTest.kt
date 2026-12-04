package com.hermesagent.ares.localprobe

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Bundle
import android.os.Debug
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.Message
import android.os.Messenger
import android.os.Process
import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.chaquo.python.Python
import com.chaquo.python.android.AndroidPlatform
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

@RunWith(AndroidJUnit4::class)
class LocalRuntimeProbeTest {

    companion object {
        private const val TAG = "AresLocalProbe"
        private const val EXPECTED_QWEN_FILENAME = "Qwen3-0.6B-Q8_0.gguf"
        private const val EXPECTED_QWEN_BYTES = 639446688L
        private const val EXPECTED_QWEN_SHA256 =
            "9465e63a22add5354d9bb4b99e90117043c7124007664907259bd16d043bb031"
        private const val MOCK_SENTINEL = "DETERMINISTIC_TEST_SERVER_ACK"
        private const val DEFAULT_N_CTX = 4096
        private const val DEFAULT_N_THREADS = 2
    }

    private lateinit var context: Context
    private lateinit var hermesSourceDir: String

    @Before
    fun setUp() {
        context = InstrumentationRegistry.getInstrumentation().targetContext
        if (!Python.isStarted()) {
            Python.start(AndroidPlatform(context))
        }
        hermesSourceDir = ensureExtractedHermesSource()
    }

    private fun ensureExtractedHermesSource(): String {
        val assetCache = File(context.filesDir, "local-hermes/assets").apply { mkdirs() }
        val archiveFile = File(assetCache, "hermes-mobile-runtime.tgz")
        val manifestFile = File(assetCache, "hermes-mobile-runtime.manifest.json")

        context.assets.open("hermes-mobile-runtime.manifest.json").use { inp ->
            manifestFile.outputStream().use { out -> inp.copyTo(out) }
        }
        val expectedBytes = JSONObject(manifestFile.readText()).getLong("archive_bytes")
        if (!archiveFile.isFile || archiveFile.length() != expectedBytes) {
            context.assets.open("hermes-mobile-runtime.tgz").use { inp ->
                archiveFile.outputStream().use { out -> inp.copyTo(out) }
            }
        }

        val snapshotRoot = File(context.filesDir, "local-hermes/snapshots").apply { mkdirs() }
        val mod = Python.getInstance().getModule("ares_probe.runtime_probe")
        val raw = mod.callAttr(
            "extract_hermes_snapshot",
            archiveFile.absolutePath,
            manifestFile.absolutePath,
            snapshotRoot.absolutePath,
        ).toString()
        recordResult("hermesSnapshotExtraction", raw)
        val obj = JSONObject(raw)
        assertTrue("Hermes snapshot extraction failed: $raw", obj.getBoolean("ok"))
        return obj.getString("source_dir")
    }

    private fun recordResult(name: String, json: String) {
        val chunkSize = 2800
        if (json.length <= chunkSize) {
            Log.i(TAG, "PROBE_RESULT[$name]=$json")
        } else {
            val total = (json.length + chunkSize - 1) / chunkSize
            for (i in 0 until total) {
                val start = i * chunkSize
                val end = minOf(json.length, start + chunkSize)
                Log.i(TAG, "PROBE_CHUNK[$name][${i + 1}/$total]=${json.substring(start, end)}")
            }
        }
        val outDir = File(context.filesDir, "probe-evidence").apply { mkdirs() }
        File(outDir, "$name.json").writeText(json)
    }

    private fun verifiedStagedModelFile(): File {
        val modelFile = File(context.filesDir, "local-models/$EXPECTED_QWEN_FILENAME")
        assertTrue(
            "Staged GGUF missing at ${modelFile.absolutePath}. Stage via adb push + run-as before running A5/A6.",
            modelFile.isFile,
        )
        assertEquals("GGUF byte size mismatch", EXPECTED_QWEN_BYTES, modelFile.length())
        val md = MessageDigest.getInstance("SHA-256")
        modelFile.inputStream().use { inp ->
            val buf = ByteArray(1024 * 1024)
            while (true) {
                val n = inp.read(buf)
                if (n <= 0) break
                md.update(buf, 0, n)
            }
        }
        val actualSha = md.digest().joinToString("") { "%02x".format(it) }
        assertEquals("GGUF SHA-256 mismatch", EXPECTED_QWEN_SHA256, actualSha)
        return modelFile
    }

    private fun captureProcessMemory(): JSONObject {
        val memInfo = Debug.MemoryInfo()
        Debug.getMemoryInfo(memInfo)
        val obj = JSONObject().apply {
            put("total_pss_kb", memInfo.totalPss)
            put("native_pss_kb", memInfo.nativePss)
            put("dalvik_pss_kb", memInfo.dalvikPss)
            put("other_pss_kb", memInfo.otherPss)
        }
        try {
            File("/proc/self/status").forEachLine { line ->
                for (key in listOf("VmRSS:", "VmHWM:", "RssAnon:", "RssFile:")) {
                    if (line.startsWith(key)) {
                        val parts = line.trim().split(Regex("\\s+"))
                        if (parts.size >= 2) {
                            obj.put(key.dropLast(1) + "_kb", parts[1].toIntOrNull() ?: 0)
                        }
                    }
                }
            }
        } catch (_: Exception) {
        }
        return obj
    }

    private class WorkerSession(
        private val context: Context,
        private val replyThread: HandlerThread,
        private val messenger: Messenger,
        private val conn: ServiceConnection,
        val disconnectedLatch: CountDownLatch,
    ) {
        fun rpc(what: Int, extras: Bundle = Bundle(), timeoutSec: Long = 120): Pair<Int, JSONObject> {
            val latch = CountDownLatch(1)
            val outPid = AtomicReference<Int>()
            val outJson = AtomicReference<String>()
            val replyMessenger = Messenger(object : Handler(replyThread.looper) {
                override fun handleMessage(msg: Message) {
                    outPid.set(msg.data.getInt(LocalProbeService.KEY_WORKER_PID))
                    outJson.set(msg.data.getString(LocalProbeService.KEY_RESULT_JSON))
                    latch.countDown()
                }
            })
            val req = Message.obtain(null, what).apply {
                data = extras
                replyTo = replyMessenger
            }
            messenger.send(req)
            assertTrue("Timed out waiting for service RPC $what", latch.await(timeoutSec, TimeUnit.SECONDS))
            return Pair(outPid.get(), JSONObject(outJson.get()))
        }

        fun terminateAndWaitDeath() {
            try {
                rpc(LocalProbeService.MSG_TERMINATE_WORKER_PROCESS, timeoutSec = 15)
            } catch (_: Exception) {
            }
            // Wait for Android to observe process death before unbinding so next bind spawns a fresh PID.
            disconnectedLatch.await(15, TimeUnit.SECONDS)
            try {
                context.unbindService(conn)
            } catch (_: Exception) {
            }
        }

        fun unbindOnly() {
            try {
                context.unbindService(conn)
            } catch (_: Exception) {
            }
        }
    }

    private fun bindWorker(replyThread: HandlerThread): WorkerSession {
        val bindLatch = CountDownLatch(1)
        val disconnectedLatch = CountDownLatch(1)
        val serviceMessengerRef = AtomicReference<Messenger>()

        val conn = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName?, service: IBinder?) {
                serviceMessengerRef.set(Messenger(service))
                bindLatch.countDown()
            }

            override fun onServiceDisconnected(name: ComponentName?) {
                disconnectedLatch.countDown()
            }
        }

        val intent = Intent(context, LocalProbeService::class.java)
        assertTrue(context.bindService(intent, conn, Context.BIND_AUTO_CREATE))
        assertTrue("Timed out binding :local_hermes_probe service", bindLatch.await(15, TimeUnit.SECONDS))
        return WorkerSession(context, replyThread, serviceMessengerRef.get(), conn, disconnectedLatch)
    }

    // -----------------------------------------------------------------------
    // Retained A2/A3/A4 Baseline & Deterministic Transport Regression Tests
    // -----------------------------------------------------------------------

    @Test
    fun pythonReportsAndroid314AndSqliteFts5() {
        val mod = Python.getInstance().getModule("ares_probe.runtime_probe")
        val raw = mod.callAttr("probe_interpreter").toString()
        recordResult("pythonReportsAndroid314AndSqliteFts5", raw)
        val obj = JSONObject(raw)
        val verInfo = obj.getJSONArray("version_info")
        assertEquals(3, verInfo.getInt(0))
        assertEquals(14, verInfo.getInt(1))
        assertEquals("android", obj.getString("sys_platform"))
        assertEquals("aarch64", obj.getString("platform_machine"))
        assertTrue("SQLite FTS5 must work", obj.getBoolean("sqlite_fts5_ok"))
    }

    @Test
    fun newlyBuiltAndUpstreamNativeWheelsWorkOnArm64() {
        val mod = Python.getInstance().getModule("ares_probe.runtime_probe")
        val raw = mod.callAttr("probe_native_wheels").toString()
        recordResult("newlyBuiltAndUpstreamNativeWheelsWorkOnArm64", raw)
        val obj = JSONObject(raw)
        assertTrue(obj.getBoolean("ok"))
        val checks = obj.getJSONObject("checks")
        assertEquals("2.50.1", checks.getJSONObject("pydantic_core").getString("version"))
        assertEquals(42, checks.getJSONObject("pydantic_core").getInt("validated_int"))
        assertTrue(checks.getJSONObject("pydantic").getBoolean("ok"))
        assertEquals("2.14.1", checks.getJSONObject("pydantic").getString("version"))
        assertTrue(checks.getJSONObject("jiter").getBoolean("ok"))
        assertEquals("0.17.0", checks.getJSONObject("jiter").getString("version"))
        assertTrue(checks.getJSONObject("openai").getBoolean("ok"))
        assertEquals("2.54.0", checks.getJSONObject("openai").getString("version"))
        assertTrue(checks.getJSONObject("psutil").getBoolean("ok"))
        assertEquals("8.0.0", checks.getJSONObject("psutil").getString("version"))
        assertTrue(checks.getJSONObject("fastapi").getBoolean("ok"))
        assertEquals("0.133.1", checks.getJSONObject("fastapi").getString("version"))
        assertEquals("3.14.5", checks.getJSONObject("aiohttp").getString("version"))
        assertTrue(checks.getJSONObject("markupsafe").getBoolean("escape_ok"))
        assertTrue("resvg_py must be excluded", checks.getJSONObject("excluded_resvg_py").getBoolean("excluded"))
        assertTrue("pillow_heif (GPLv2) must be excluded", checks.getJSONObject("excluded_pillow_heif").getBoolean("excluded"))
    }

    @Test
    fun tlsAndSecureRandomWorkOnAndroid() {
        val mod = Python.getInstance().getModule("ares_probe.runtime_probe")
        val raw = mod.callAttr("probe_tls_and_random", hermesSourceDir).toString()
        recordResult("tlsAndSecureRandomWorkOnAndroid", raw)
        val obj = JSONObject(raw)
        assertEquals(32, obj.getInt("random_bytes_len"))
        assertTrue(obj.getBoolean("random_non_zero"))
        assertTrue("httpx with certifi CA bundle must succeed", obj.getJSONObject("httpx_certifi").getBoolean("ok"))
        assertTrue("Bad/untrusted certificate must be rejected", obj.getBoolean("bad_cert_rejected"))
    }

    @Test
    fun hermesRealFilesystemPersistenceWorksWithoutZipWorkaround() {
        val homeDir = File(context.filesDir, "local-hermes-probe-home").apply {
            deleteRecursively()
            mkdirs()
        }
        val mod = Python.getInstance().getModule("ares_probe.runtime_probe")
        val raw = mod.callAttr("probe_hermes_persistence", homeDir.absolutePath, hermesSourceDir).toString()
        recordResult("hermesRealFilesystemPersistenceWorksWithoutZipWorkaround", raw)
        val obj = JSONObject(raw)
        assertTrue(obj.getBoolean("ok"))
        assertTrue("Hermes source must live on real filesystem", obj.getBoolean("sqlite_file_on_real_fs"))
        assertTrue("rglob(*.py) must find SQLite repo modules natively", obj.getInt("rglob_py_count") > 0)
        assertTrue(obj.getBoolean("db_exists"))
        assertEquals(2, obj.getInt("message_count"))
    }

    @Test
    fun realHermesCoreAgentDashboardAndLocalModelsImportSuccessfully() {
        val homeDir = File(context.filesDir, "local-hermes-import-home").apply {
            deleteRecursively()
            mkdirs()
        }
        val mod = Python.getInstance().getModule("ares_probe.runtime_probe")
        val raw = mod.callAttr("probe_real_hermes_core_imports", homeDir.absolutePath, hermesSourceDir).toString()
        recordResult("realHermesCoreAgentDashboardAndLocalModelsImportSuccessfully", raw)
        val obj = JSONObject(raw)
        val runAgent = obj.getJSONObject("run_agent.AIAgent")
        val webServer = obj.getJSONObject("hermes_cli.web_server.app")
        val localModels = obj.getJSONObject("hermes_cli.web_routers.local_models.router")
        val mobileRuntime = obj.getJSONObject("hermes_platform.mobile_runtime.mobile_runtime_profile")

        assertTrue("run_agent.AIAgent import failed: $runAgent", runAgent.getBoolean("ok"))
        assertTrue("run_agent must load from real filesystem", runAgent.getBoolean("on_real_fs"))
        assertTrue("hermes_cli.web_server.app import failed: $webServer", webServer.getBoolean("ok"))
        assertTrue("local_models.router import failed: $localModels", localModels.getBoolean("ok"))
        assertTrue("mobile_runtime_profile import failed: $mobileRuntime", mobileRuntime.getBoolean("ok"))
        val profile = obj.getJSONObject("_meta").getJSONObject("mobile_profile")
        assertEquals("declaration", profile.getString("manifest_kind"))
        assertTrue("Android sys.platform must be detected natively without env var", profile.getBoolean("embedded_mobile"))
    }

    @Test
    fun realHermesDashboardLifespanAuthWsRpcSessionCreateSendPersistResume() {
        val mainPid = Process.myPid()
        val homeDir = File(context.filesDir, "local-hermes-dashboard-home").apply {
            deleteRecursively()
            mkdirs()
        }
        val replyThread = HandlerThread("probe-dashboard-reply").apply { start() }
        val worker = bindWorker(replyThread)
        try {
            val startBundle = Bundle().apply {
                putString(LocalProbeService.KEY_HOME_DIR, homeDir.absolutePath)
                putString(LocalProbeService.KEY_SOURCE_DIR, hermesSourceDir)
            }
            val (workerPid, startObj) = worker.rpc(LocalProbeService.MSG_START_HERMES_DASHBOARD, startBundle, timeoutSec = 60)
            assertNotEquals("Dashboard must run in separate :local_hermes_probe process", mainPid, workerPid)
            assertTrue("Real Hermes dashboard failed to start: $startObj", startObj.getBoolean("ok"))

            val port = startObj.getInt("port")
            val token = startObj.getString("token")
            assertTrue("Port must be > 0", port > 0)

            val mod = Python.getInstance().getModule("ares_probe.runtime_probe")
            val roundtripRaw = mod.callAttr(
                "probe_hermes_dashboard_ws_rpc_roundtrip",
                port,
                token,
                homeDir.absolutePath,
            ).toString()
            val roundtripObj = JSONObject(roundtripRaw)

            val (_, stopObj) = worker.rpc(LocalProbeService.MSG_STOP_HERMES_DASHBOARD, timeoutSec = 30)

            val summary = JSONObject().apply {
                put("main_pid", mainPid)
                put("worker_pid", workerPid)
                put("port", port)
                put("mock_llm_port", startObj.optInt("mock_llm_port", -1))
                put("token_length", token.length)
                put("web_server_file", startObj.optString("web_server_file", ""))
                put("roundtrip", roundtripObj)
                put("stop_result", stopObj)
            }
            recordResult("realHermesDashboardLifespanAuthWsRpcSessionCreateSendPersistResume", summary.toString())

            assertTrue("Dashboard WS/RPC roundtrip failed: $roundtripRaw", roundtripObj.getBoolean("ok"))
            val httpObj = roundtripObj.getJSONObject("http")
            assertEquals(200, httpObj.getInt("health_status"))
            assertEquals(401, httpObj.getInt("unauth_sessions_status"))
            assertEquals(401, httpObj.getInt("wrong_token_sessions_status"))
            assertEquals(200, httpObj.getInt("valid_token_sessions_status"))
            assertTrue("Unauthenticated /api/ws must be rejected", roundtripObj.getBoolean("unauth_ws_rejected"))
            assertEquals("gateway.ready", roundtripObj.getString("ws_ready_event"))
            assertTrue(
                "cli.exec must be blocked on mobile runtime",
                roundtripObj.getJSONObject("cli_exec_result").getBoolean("blocked"),
            )
            assertTrue(
                "Assistant reply must contain deterministic test server ACK: ${roundtripObj.optString("assistant_preview")}",
                roundtripObj.optString("assistant_preview").contains(MOCK_SENTINEL),
            )
            assertTrue("state.db must exist on disk", roundtripObj.getBoolean("state_db_exists"))
            assertTrue("Resumed session must restore >= 2 messages", roundtripObj.getInt("resumed_message_count") >= 2)
            val resumedText = roundtripObj.getJSONArray("resumed_messages").toString()
            assertTrue("Resumed messages must contain deterministic ACK: $resumedText", resumedText.contains(MOCK_SENTINEL))
            assertTrue("Real Hermes dashboard must stop cleanly: $stopObj", stopObj.getBoolean("stopped_cleanly"))
        } finally {
            // Terminate worker so subsequent A6 test starts in a completely fresh `:local_hermes_probe` process.
            worker.terminateAndWaitDeath()
            replyThread.quitSafely()
        }
    }

    // -----------------------------------------------------------------------
    // A5: Real Embedded Android llama.cpp JNI Proof (NO mock / NO CLI shell)
    // -----------------------------------------------------------------------

    @Test
    fun nativeLlamaJniLoadGenerateCancelUtf8Reload() {
        val modelFile = verifiedStagedModelFile()
        val memBefore = captureProcessMemory()

        val initObj = JSONObject(LlamaNative.init())
        assertTrue("LlamaNative.init failed: $initObj", initObj.getBoolean("ok"))

        try {
            val loadObj = JSONObject(
                LlamaNative.loadModel(
                    modelPath = modelFile.absolutePath,
                    nCtx = DEFAULT_N_CTX,
                    nBatch = 256,
                    nThreads = DEFAULT_N_THREADS,
                )
            )
            assertTrue("LlamaNative.loadModel failed: $loadObj", loadObj.getBoolean("ok"))
            assertTrue("Model must report loaded=true", loadObj.getBoolean("loaded"))
            assertTrue("Qwen3 GGUF must have explicit chat template", loadObj.getBoolean("has_explicit_chat_template"))
            assertTrue("Qwen3 template must support enable_thinking toggle", loadObj.getBoolean("supports_enable_thinking"))
            val memAfterLoad = captureProcessMemory()

            // 1. Verify real Qwen3 Jinja chat template in non-thinking mode + UTF-8 roundtrip
            val utf8PromptMessages = JSONArray().apply {
                put(JSONObject().put("role", "system").put("content", "You are a concise assistant."))
                put(
                    JSONObject()
                        .put("role", "user")
                        .put("content", "Reply in one short sentence confirming you can read UTF-8 text: café, 東京, and 🚀.")
                )
            }.toString()

            val fmtObj = JSONObject(LlamaNative.formatChat(utf8PromptMessages, enableThinking = false))
            assertTrue("formatChat failed: $fmtObj", fmtObj.getBoolean("ok"))
            val renderedPrompt = fmtObj.getString("rendered_prompt")
            assertTrue("Rendered prompt must apply Qwen chatml tags", renderedPrompt.contains("<|im_start|>"))
            assertTrue("Non-thinking mode must inject empty think block", renderedPrompt.contains("<think>\n\n</think>"))
            assertTrue("UTF-8 prompt must survive JNI byte transfer intact", renderedPrompt.contains("café") && renderedPrompt.contains("東京") && renderedPrompt.contains("🚀"))

            // 2. Real non-empty generation with UTF-8 input/output
            val begin1 = JSONObject(
                LlamaNative.beginGeneration(
                    messagesJson = utf8PromptMessages,
                    maxTokens = 48,
                    outputReserve = 48,
                    temperature = 0.2f,
                    topP = 0.9f,
                    enableThinking = false,
                    seed = 42,
                    stopsJson = "[]",
                )
            )
            assertTrue("beginGeneration #1 failed: $begin1", begin1.getBoolean("ok"))
            val gen1Buf = StringBuilder()
            var lastStep1 = JSONObject()
            try {
                while (true) {
                    lastStep1 = JSONObject(LlamaNative.nextDelta())
                    assertTrue("nextDelta #1 failed: $lastStep1", lastStep1.getBoolean("ok"))
                    gen1Buf.append(lastStep1.optString("text", ""))
                    if (lastStep1.getBoolean("done")) break
                }
            } finally {
                LlamaNative.endGeneration()
            }
            val gen1Text = gen1Buf.toString().trim()
            val memAfterGen1 = captureProcessMemory()
            assertTrue("Generated text must be non-empty", gen1Text.isNotEmpty())
            assertFalse("Real JNI output must never contain deterministic mock sentinel", gen1Text.contains(MOCK_SENTINEL))
            assertTrue("completion_tokens must be > 0", lastStep1.getInt("completion_tokens") > 0)

            // 3. Cancellation proof from another thread mid-generation
            val cancelMessages = JSONArray().apply {
                put(JSONObject().put("role", "user").put("content", "List 50 countries and their capital cities, one per line."))
            }.toString()
            val beginCancel = JSONObject(
                LlamaNative.beginGeneration(
                    messagesJson = cancelMessages,
                    maxTokens = 128,
                    outputReserve = 64,
                    temperature = 0.2f,
                    topP = 0.9f,
                    enableThinking = false,
                    seed = 7,
                    stopsJson = "[]",
                )
            )
            assertTrue("beginGeneration (cancel) failed: $beginCancel", beginCancel.getBoolean("ok"))
            val cancelBuf = StringBuilder()
            var cancelStep = JSONObject()
            var deltaSteps = 0
            val cancelTriggered = AtomicBoolean(false)
            try {
                while (true) {
                    cancelStep = JSONObject(LlamaNative.nextDelta())
                    assertTrue("nextDelta (cancel) failed: $cancelStep", cancelStep.getBoolean("ok"))
                    val chunk = cancelStep.optString("text", "")
                    cancelBuf.append(chunk)
                    if (chunk.isNotEmpty()) {
                        deltaSteps++
                        if (deltaSteps == 3 && cancelTriggered.compareAndSet(false, true)) {
                            val t = Thread { LlamaNative.cancel() }
                            t.start()
                            t.join(2000)
                        }
                    }
                    if (cancelStep.getBoolean("done")) break
                }
            } finally {
                LlamaNative.endGeneration()
            }
            assertTrue("Cancellation must stop generation early", cancelStep.getBoolean("cancelled"))
            assertEquals("cancelled", cancelStep.getString("finish_reason"))
            assertTrue(
                "Cancelled generation must emit fewer tokens than max_tokens=128 (got ${cancelStep.getInt("completion_tokens")})",
                cancelStep.getInt("completion_tokens") < 128,
            )

            // 4. Unload & Reload cycle + post-reload real generation
            val unloadObj = JSONObject(LlamaNative.unload())
            assertFalse("Model must report loaded=false after unload", unloadObj.getBoolean("loaded"))
            val memAfterUnload = captureProcessMemory()

            val reloadObj = JSONObject(
                LlamaNative.loadModel(
                    modelPath = modelFile.absolutePath,
                    nCtx = DEFAULT_N_CTX,
                    nBatch = 256,
                    nThreads = DEFAULT_N_THREADS,
                )
            )
            assertTrue("Reload failed: $reloadObj", reloadObj.getBoolean("ok") && reloadObj.getBoolean("loaded"))

            val reloadMessages = JSONArray().apply {
                put(JSONObject().put("role", "user").put("content", "What is 2 + 2? Answer with just the number."))
            }.toString()
            val beginReload = JSONObject(
                LlamaNative.beginGeneration(
                    messagesJson = reloadMessages,
                    maxTokens = 24,
                    outputReserve = 24,
                    temperature = 0.0f,
                    topP = 1.0f,
                    enableThinking = false,
                    seed = 1,
                    stopsJson = "[]",
                )
            )
            assertTrue("beginGeneration (post-reload) failed: $beginReload", beginReload.getBoolean("ok"))
            val reloadBuf = StringBuilder()
            var reloadStep = JSONObject()
            try {
                while (true) {
                    reloadStep = JSONObject(LlamaNative.nextDelta())
                    assertTrue("nextDelta (post-reload) failed: $reloadStep", reloadStep.getBoolean("ok"))
                    reloadBuf.append(reloadStep.optString("text", ""))
                    if (reloadStep.getBoolean("done")) break
                }
            } finally {
                LlamaNative.endGeneration()
            }
            val reloadText = reloadBuf.toString().trim()
            assertTrue("Post-reload generated text must be non-empty", reloadText.isNotEmpty())
            assertFalse("Post-reload output must not contain mock sentinel", reloadText.contains(MOCK_SENTINEL))

            val summary = JSONObject().apply {
                put("gate", "A5")
                put("model_path", modelFile.absolutePath)
                put("model_bytes", modelFile.length())
                put("model_sha256", EXPECTED_QWEN_SHA256)
                put("load_info", loadObj)
                put("format_chat_prompt_tokens", fmtObj.getInt("prompt_tokens"))
                put("gen1_begin", begin1)
                put("gen1_last_step", lastStep1)
                put("gen1_text", gen1Text)
                put("cancel_last_step", cancelStep)
                put("cancel_partial_text", cancelBuf.toString())
                put("reload_load_ms", reloadObj.getLong("load_ms"))
                put("reload_last_step", reloadStep)
                put("reload_text", reloadText)
                put("memory_before_load", memBefore)
                put("memory_after_load", memAfterLoad)
                put("memory_after_gen1", memAfterGen1)
                put("memory_after_unload", memAfterUnload)
            }
            recordResult("nativeLlamaJniLoadGenerateCancelUtf8Reload", summary.toString())
        } finally {
            LlamaNative.unload()
        }
    }

    // -----------------------------------------------------------------------
    // A6: Combined Offline Hermes + Real Qwen3 JNI + True Worker Restart Proof
    // -----------------------------------------------------------------------

    @Test
    fun realHermesOfflineEndToEndWithLocalQwenAndProcessRestart() {
        val mainPid = Process.myPid()
        val modelFile = verifiedStagedModelFile()
        val homeDir = File(context.filesDir, "local-hermes-offline-a6-home").apply {
            deleteRecursively()
            mkdirs()
        }

        val replyThread = HandlerThread("probe-a6-reply").apply { start() }
        val mod = Python.getInstance().getModule("ares_probe.runtime_probe")

        var worker1: WorkerSession? = null
        var worker2: WorkerSession? = null
        try {
            // === PHASE 1: Boot real Hermes + real JNI Qwen3 in fresh worker process #1 ===
            worker1 = bindWorker(replyThread)
            val startBundle = Bundle().apply {
                putString(LocalProbeService.KEY_HOME_DIR, homeDir.absolutePath)
                putString(LocalProbeService.KEY_SOURCE_DIR, hermesSourceDir)
                putString(LocalProbeService.KEY_MODEL_PATH, modelFile.absolutePath)
                putInt(LocalProbeService.KEY_N_CTX, DEFAULT_N_CTX)
                putInt(LocalProbeService.KEY_N_THREADS, DEFAULT_N_THREADS)
            }
            val (workerPid1, start1) = worker1.rpc(
                LocalProbeService.MSG_START_HERMES_OFFLINE_LLAMA,
                startBundle,
                timeoutSec = 120,
            )
            assertNotEquals("Offline Hermes must run in separate :local_hermes_probe process", mainPid, workerPid1)
            assertTrue("Phase 1 offline Hermes+Qwen start failed: $start1", start1.getBoolean("ok"))
            assertTrue(
                "Offline network guard self-test must block external connections",
                start1.getJSONObject("offline_guard").getBoolean("selftest_blocked_external"),
            )

            val hermesPort1 = start1.getInt("port")
            val hermesToken1 = start1.getString("token")
            val llamaPort1 = start1.getInt("llama_port")
            val llamaToken1 = start1.getString("llama_token")

            // Exercise unload/reload inside worker #1 before Hermes turn
            val reloadBundle = Bundle().apply {
                putString(LocalProbeService.KEY_MODEL_PATH, modelFile.absolutePath)
                putInt(LocalProbeService.KEY_N_CTX, DEFAULT_N_CTX)
                putInt(LocalProbeService.KEY_N_THREADS, DEFAULT_N_THREADS)
            }
            val (_, unloadReloadObj) = worker1.rpc(
                LocalProbeService.MSG_LLAMA_UNLOAD_RELOAD,
                reloadBundle,
                timeoutSec = 90,
            )
            assertTrue("Worker JNI unload/reload failed: $unloadReloadObj", unloadReloadObj.getBoolean("ok"))

            // Phase 1 client run: auth, query-token rejection, overlap 409, cancel, /api/pty 4403, real Qwen3 Turn #1
            val phase1Raw = mod.callAttr(
                "probe_offline_hermes_phase1",
                hermesPort1,
                hermesToken1,
                llamaPort1,
                llamaToken1,
                homeDir.absolutePath,
            ).toString()
            val phase1 = JSONObject(phase1Raw)

            val (_, telemetry1) = worker1.rpc(LocalProbeService.MSG_LLAMA_TELEMETRY, timeoutSec = 30)
            val (_, stop1) = worker1.rpc(LocalProbeService.MSG_STOP_HERMES_OFFLINE_LLAMA, timeoutSec = 45)

            // === TRUE WORKER PROCESS DEATH (NOT merely fresh WS in same worker!) ===
            worker1.terminateAndWaitDeath()
            worker1 = null

            // === PHASE 2: Spawn brand-new worker process #2, restart Hermes + Qwen3, resume & Turn #2 ===
            worker2 = bindWorker(replyThread)
            val (workerPid2, start2) = worker2.rpc(
                LocalProbeService.MSG_START_HERMES_OFFLINE_LLAMA,
                startBundle,
                timeoutSec = 120,
            )
            assertNotEquals("Phase 2 MUST run in a brand-new restarted worker PID", workerPid1, workerPid2)
            assertNotEquals("Phase 2 worker must differ from main PID", mainPid, workerPid2)
            assertTrue("Phase 2 offline Hermes+Qwen restart failed: $start2", start2.getBoolean("ok"))

            val hermesPort2 = start2.getInt("port")
            val hermesToken2 = start2.getString("token")
            val storedSessionId = phase1.optString("stored_session_id", "")

            val phase2Raw = mod.callAttr(
                "probe_offline_hermes_phase2_resume",
                hermesPort2,
                hermesToken2,
                storedSessionId,
                homeDir.absolutePath,
            ).toString()
            val phase2 = JSONObject(phase2Raw)

            val (_, telemetry2) = worker2.rpc(LocalProbeService.MSG_LLAMA_TELEMETRY, timeoutSec = 30)
            val (_, stop2) = worker2.rpc(LocalProbeService.MSG_STOP_HERMES_OFFLINE_LLAMA, timeoutSec = 45)

            // Redact secret tokens before persisting evidence!
            val summary = JSONObject().apply {
                put("gate", "A6")
                put("profile_label", "basic-chat-text-only-local-profile")
                put("main_pid", mainPid)
                put("worker_pid_1", workerPid1)
                put("worker_pid_2", workerPid2)
                put("true_process_restart_verified", workerPid1 != workerPid2)
                put("hermes_port_1", hermesPort1)
                put("llama_port_1", llamaPort1)
                put("hermes_port_2", hermesPort2)
                put("llama_port_2", start2.optInt("llama_port", -1))
                put("phase1_model_info", start1.optJSONObject("model_info"))
                put("phase1_mem_before_load", start1.optJSONObject("mem_kb_before_load"))
                put("phase1_mem_after_load", start1.optJSONObject("mem_kb_after_load"))
                put("phase1_mem_after_hermes", start1.optJSONObject("mem_kb_after_hermes"))
                put("unload_reload", unloadReloadObj)
                put("phase1", phase1)
                put("phase1_telemetry", telemetry1)
                put("phase1_stop", stop1)
                put("phase2_mem_after_hermes", start2.optJSONObject("mem_kb_after_hermes"))
                put("phase2", phase2)
                put("phase2_telemetry", telemetry2)
                put("phase2_stop", stop2)
            }
            val summaryStr = summary.toString()
            assertFalse("Secret hermesToken1 must never appear in evidence", summaryStr.contains(hermesToken1))
            assertFalse("Secret llamaToken1 must never appear in evidence", summaryStr.contains(llamaToken1))
            assertFalse("Secret hermesToken2 must never appear in evidence", summaryStr.contains(hermesToken2))
            recordResult("realHermesOfflineEndToEndWithLocalQwenAndProcessRestart", summaryStr)

            // === Assertions ===
            assertTrue("Phase 1 failed: $phase1Raw", phase1.getBoolean("ok"))
            val lAuth = phase1.getJSONObject("llama_http_auth")
            assertEquals(401, lAuth.getInt("unauth_models_status"))
            assertEquals(401, lAuth.getInt("wrong_token_models_status"))
            assertEquals(401, lAuth.getInt("query_token_models_status"))
            assertEquals(200, lAuth.getInt("valid_token_models_status"))
            assertEquals(401, lAuth.getInt("wrong_token_chat_status"))

            val hAuth = phase1.getJSONObject("hermes_http_auth")
            assertEquals(200, hAuth.getInt("health_status"))
            assertEquals(401, hAuth.getInt("unauth_sessions_status"))
            assertEquals(401, hAuth.getInt("wrong_token_sessions_status"))
            assertEquals(200, hAuth.getInt("valid_token_sessions_status"))

            val ovCancel = phase1.getJSONObject("overlap_and_cancel")
            assertEquals("Overlapping inference call must fail cleanly with 409", 409, ovCancel.getInt("overlap_status"))
            assertTrue("Stream must emit chunks before cancellation", ovCancel.getInt("chunks_before_cancel") >= 3)

            val wsGuards = phase1.getJSONObject("ws_guards")
            assertTrue("Unauthenticated /api/ws must be rejected", wsGuards.getBoolean("unauth_ws_rejected"))
            assertTrue("Wrong-token /api/ws must be rejected", wsGuards.getBoolean("wrong_token_ws_rejected"))
            val ptyCode = wsGuards.getInt("pty_blocked_code")
            val ptyReason = wsGuards.optString("pty_blocked_reason", "")
            assertTrue(
                "Embedded mobile must refuse /api/pty pre-accept (HTTP 403 or close 4403), got code=$ptyCode reason=$ptyReason",
                ptyCode == 4403 || ptyReason.contains("403"),
            )

            assertEquals("gateway.ready", phase1.getString("ws_ready_event"))
            assertTrue("cli.exec must remain blocked", phase1.getJSONObject("cli_exec_result").getBoolean("blocked"))

            val turn1 = phase1.getJSONObject("turn1")
            assertTrue("Turn 1 must complete cleanly: $turn1", turn1.getBoolean("done"))
            assertEquals("", turn1.optString("turn_error", ""))
            val turn1Text = turn1.getString("final_text").trim()
            assertTrue("Turn 1 real Qwen3 reply must be non-empty", turn1Text.isNotEmpty())
            assertFalse("Turn 1 must NEVER contain deterministic mock sentinel", turn1Text.contains(MOCK_SENTINEL))
            assertTrue("Turn 1 must stream message.delta events", turn1.getInt("delta_event_count") > 0)
            assertTrue("Phase 1 state.db must exist", phase1.getBoolean("state_db_exists"))
            assertTrue("Phase 1 stop must be clean", stop1.getBoolean("stopped_cleanly"))
            assertEquals(
                "Zero external/cloud requests permitted in Phase 1",
                0,
                stop1.getJSONArray("blocked_external_attempts").length(),
            )

            assertTrue("Phase 2 failed: $phase2Raw", phase2.getBoolean("ok"))
            assertTrue("Phase 2 must restore >= 2 messages after worker process restart", phase2.getInt("resumed_message_count") >= 2)
            val restoredHistory = phase2.getJSONArray("resumed_messages").toString()
            assertTrue("Restored history must contain Turn 1 prompt", restoredHistory.contains("ALBATROSS-7"))
            assertTrue("Restored history must contain Turn 1 Qwen3 reply", restoredHistory.contains(turn1Text.take(40)))

            val turn2 = phase2.getJSONObject("turn2")
            assertTrue("Turn 2 must complete cleanly: $turn2", turn2.getBoolean("done"))
            assertEquals("", turn2.optString("turn_error", ""))
            val turn2Text = turn2.getString("final_text").trim()
            assertTrue("Turn 2 real Qwen3 follow-up must be non-empty", turn2Text.isNotEmpty())
            assertFalse("Turn 2 must NEVER contain deterministic mock sentinel", turn2Text.contains(MOCK_SENTINEL))
            assertTrue("Turn 2 must stream message.delta events", turn2.getInt("delta_event_count") > 0)
            assertTrue("Phase 2 stop must be clean", stop2.getBoolean("stopped_cleanly"))
            assertEquals(
                "Zero external/cloud requests permitted in Phase 2",
                0,
                stop2.getJSONArray("blocked_external_attempts").length(),
            )
        } finally {
            worker1?.terminateAndWaitDeath()
            worker2?.terminateAndWaitDeath()
            replyThread.quitSafely()
        }
    }
}
