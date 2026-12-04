package com.hermesagent.ares.localprobe

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Bundle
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
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

@RunWith(AndroidJUnit4::class)
class LocalRuntimeProbeTest {

    companion object {
        private const val TAG = "AresLocalProbe"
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
        Log.i(TAG, "PROBE_RESULT[$name]=$json")
        val outDir = File(context.filesDir, "probe-evidence").apply { mkdirs() }
        File(outDir, "$name.json").writeText(json)
    }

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
    }

    @Test
    fun realHermesDashboardLifespanAuthWsRpcSessionCreateSendPersistResume() {
        val mainPid = Process.myPid()
        val homeDir = File(context.filesDir, "local-hermes-dashboard-home").apply {
            deleteRecursively()
            mkdirs()
        }
        val bindLatch = CountDownLatch(1)
        val serviceMessengerRef = AtomicReference<Messenger>()

        val conn = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName?, service: IBinder?) {
                serviceMessengerRef.set(Messenger(service))
                bindLatch.countDown()
            }
            override fun onServiceDisconnected(name: ComponentName?) {}
        }

        val intent = Intent(context, LocalProbeService::class.java)
        assertTrue(context.bindService(intent, conn, Context.BIND_AUTO_CREATE))
        assertTrue("Timed out binding :local_hermes_probe service", bindLatch.await(15, TimeUnit.SECONDS))

        val replyThread = HandlerThread("probe-dashboard-reply").apply { start() }
        try {
            fun rpc(what: Int, extras: Bundle = Bundle(), timeoutSec: Long = 45): Pair<Int, JSONObject> {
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
                serviceMessengerRef.get().send(req)
                assertTrue("Timed out waiting for service RPC $what", latch.await(timeoutSec, TimeUnit.SECONDS))
                return Pair(outPid.get(), JSONObject(outJson.get()))
            }

            val startBundle = Bundle().apply {
                putString(LocalProbeService.KEY_HOME_DIR, homeDir.absolutePath)
                putString(LocalProbeService.KEY_SOURCE_DIR, hermesSourceDir)
            }
            val (workerPid, startObj) = rpc(LocalProbeService.MSG_START_HERMES_DASHBOARD, startBundle, timeoutSec = 60)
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

            val (_, stopObj) = rpc(LocalProbeService.MSG_STOP_HERMES_DASHBOARD, timeoutSec = 30)

            // Redact secret token before persisting evidence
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
                roundtripObj.optString("assistant_preview").contains("DETERMINISTIC_TEST_SERVER_ACK"),
            )
            assertTrue("state.db must exist on disk", roundtripObj.getBoolean("state_db_exists"))
            assertTrue("Resumed session must restore >= 2 messages", roundtripObj.getInt("resumed_message_count") >= 2)
            val resumedText = roundtripObj.getJSONArray("resumed_messages").toString()
            assertTrue("Resumed messages must contain deterministic ACK: $resumedText", resumedText.contains("DETERMINISTIC_TEST_SERVER_ACK"))
            assertTrue("Real Hermes dashboard must stop cleanly: $stopObj", stopObj.getBoolean("stopped_cleanly"))
        } finally {
            context.unbindService(conn)
            replyThread.quitSafely()
        }
    }
}
