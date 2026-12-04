package com.hermesagent.ares.localprobe

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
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
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

@RunWith(AndroidJUnit4::class)
class LocalRuntimeProbeTest {

    companion object {
        private const val TAG = "AresLocalProbe"
    }

    private lateinit var context: Context

    @Before
    fun setUp() {
        context = InstrumentationRegistry.getInstrumentation().targetContext
        if (!Python.isStarted()) {
            Python.start(AndroidPlatform(context))
        }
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
    fun resolvingHermesNativeWheelsLoadOnArm64() {
        val mod = Python.getInstance().getModule("ares_probe.runtime_probe")
        val raw = mod.callAttr("probe_native_wheels").toString()
        recordResult("resolvingHermesNativeWheelsLoadOnArm64", raw)
        val obj = JSONObject(raw)
        assertTrue(obj.getBoolean("ok"))
        val checks = obj.getJSONObject("checks")
        assertEquals("3.14.5", checks.getJSONObject("aiohttp").getString("version"))
        assertTrue(checks.getJSONObject("markupsafe").getBoolean("escape_ok"))
        // Empirical Android finding: resvg_py 0.5.0 abi3 wheel omits DT_NEEDED libpython3.so and fails dlopen on Bionic.
        assertFalse(checks.getJSONObject("resvg_py").getBoolean("ok"))
        assertTrue(checks.getJSONObject("resvg_py").getString("error").contains("PyBool_Type"))
        assertTrue(checks.getJSONObject("uvicorn").getBoolean("ok"))
        assertTrue(checks.getJSONObject("starlette").getBoolean("ok"))
    }

    @Test
    fun tlsAndSecureRandomWorkOnAndroid() {
        val mod = Python.getInstance().getModule("ares_probe.runtime_probe")
        val raw = mod.callAttr("probe_tls_and_random").toString()
        recordResult("tlsAndSecureRandomWorkOnAndroid", raw)
        val obj = JSONObject(raw)
        assertEquals(32, obj.getInt("random_bytes_len"))
        assertTrue(obj.getBoolean("random_non_zero"))
        assertTrue("httpx with certifi CA bundle must succeed", obj.getJSONObject("httpx_certifi").getBoolean("ok"))
        assertTrue("Bad/untrusted certificate must be rejected", obj.getBoolean("bad_cert_rejected"))
    }

    @Test
    fun hermesPersistenceAssemblyWorksOnAndroid() {
        val homeDir = File(context.filesDir, "local-hermes-probe-home").apply {
            deleteRecursively()
            mkdirs()
        }
        val mod = Python.getInstance().getModule("ares_probe.runtime_probe")
        val raw = mod.callAttr("probe_hermes_persistence", homeDir.absolutePath).toString()
        recordResult("hermesPersistenceAssemblyWorksOnAndroid", raw)
        val obj = JSONObject(raw)
        assertTrue(obj.getBoolean("ok"))
        assertTrue(obj.getBoolean("db_exists"))
        assertEquals(2, obj.getInt("message_count"))
        val msgs = obj.getJSONArray("messages")
        assertEquals("Ping from Android ARM64 CPython 3.14", msgs.getJSONObject(0).getString("content"))
        assertEquals("Pong persisted in Hermes state.db", msgs.getJSONObject(1).getString("content"))
    }

    @Test
    fun realHermesCoreImportsExposeExactBlockers() {
        val homeDir = File(context.filesDir, "local-hermes-import-home").apply {
            deleteRecursively()
            mkdirs()
        }
        val mod = Python.getInstance().getModule("ares_probe.runtime_probe")
        val raw = mod.callAttr("probe_real_hermes_core_imports", homeDir.absolutePath).toString()
        recordResult("realHermesCoreImportsExposeExactBlockers", raw)
        val obj = JSONObject(raw)
        // Honest Phase A blocker verification: record the exact failure for each unmodified core target.
        // None of these may silently pass while pydantic-core / jiter / fastapi are missing.
        val runAgent = obj.getJSONObject("run_agent.AIAgent")
        val webServer = obj.getJSONObject("hermes_cli.web_server.app")
        val localModels = obj.getJSONObject("hermes_cli.web_routers.local_models.router")
        assertFalse("run_agent.AIAgent unexpectedly succeeded without blocked native wheels", runAgent.getBoolean("ok"))
        assertFalse("hermes_cli.web_server.app unexpectedly succeeded without blocked native wheels", webServer.getBoolean("ok"))
        assertFalse("local_models.router unexpectedly succeeded without blocked native wheels", localModels.getBoolean("ok"))
    }

    @Test
    fun separateProcessUvicornLoopbackAuthAndCleanStop() {
        val mainPid = Process.myPid()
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

        val replyThread = HandlerThread("probe-reply").apply { start() }
        try {
            fun rpc(what: Int): Pair<Int, JSONObject> {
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
                val req = Message.obtain(null, what).apply { replyTo = replyMessenger }
                serviceMessengerRef.get().send(req)
                assertTrue("Timed out waiting for service RPC $what", latch.await(20, TimeUnit.SECONDS))
                return Pair(outPid.get(), JSONObject(outJson.get()))
            }

            val (workerPid, startObj) = rpc(LocalProbeService.MSG_START_SERVER)
            assertNotEquals("Worker must run in separate :local_hermes_probe process", mainPid, workerPid)
            assertTrue("Worker uvicorn server must start", startObj.getBoolean("ok"))
            val port = startObj.getInt("port")
            val token = startObj.getString("token")
            assertTrue("Port must be > 0", port > 0)

            // 1. Unauthenticated /api/protected -> 401
            val unauthConn = (URL("http://127.0.0.1:$port/api/protected").openConnection() as HttpURLConnection)
            val unauthCode = unauthConn.responseCode
            unauthConn.disconnect()
            assertEquals(401, unauthCode)

            // 2. Wrong bearer token -> 401
            val wrongConn = (URL("http://127.0.0.1:$port/api/protected").openConnection() as HttpURLConnection).apply {
                setRequestProperty("Authorization", "Bearer wrong-token")
            }
            val wrongCode = wrongConn.responseCode
            wrongConn.disconnect()
            assertEquals(401, wrongCode)

            // 3. Valid bearer token -> 200
            val okConn = (URL("http://127.0.0.1:$port/api/protected").openConnection() as HttpURLConnection).apply {
                setRequestProperty("Authorization", "Bearer $token")
            }
            val okCode = okConn.responseCode
            val okBody = okConn.inputStream.bufferedReader().readText()
            okConn.disconnect()
            assertEquals(200, okCode)

            // 4. Cooperative stop
            val (_, stopObj) = rpc(LocalProbeService.MSG_STOP_SERVER)
            assertTrue("Worker uvicorn server must stop cleanly", stopObj.getBoolean("stopped_cleanly"))

            // Redact secret token before recording evidence!
            val summary = JSONObject().apply {
                put("main_pid", mainPid)
                put("worker_pid", workerPid)
                put("port", port)
                put("token_length", token.length)
                put("unauth_status", unauthCode)
                put("wrong_token_status", wrongCode)
                put("valid_token_status", okCode)
                put("valid_body", JSONObject(okBody))
                put("stop_result", stopObj)
            }
            recordResult("separateProcessUvicornLoopbackAuthAndCleanStop", summary.toString())
        } finally {
            context.unbindService(conn)
            replyThread.quitSafely()
        }
    }
}
