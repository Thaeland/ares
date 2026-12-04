package com.hermesagent.ares.localprobe

import android.app.Service
import android.content.Intent
import android.os.Binder
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.Message
import android.os.Messenger
import android.os.Process
import com.chaquo.python.Python
import com.chaquo.python.android.AndroidPlatform

/**
 * Private non-exported worker service running in separate process `:local_hermes_probe`.
 * Supports:
 * - Minimal Starlette/uvicorn substrate proof
 * - Real Hermes dashboard + deterministic local HTTP server (A4 transport regression)
 * - Real Hermes dashboard + real embedded llama.cpp JNI (Qwen3-0.6B-Q8_0) offline proof (A6)
 * - Explicit worker-process termination for true cold-restart session-resume verification
 */
class LocalProbeService : Service() {

    companion object {
        const val MSG_START_SERVER = 1
        const val MSG_STOP_SERVER = 2
        const val MSG_START_HERMES_DASHBOARD = 3
        const val MSG_STOP_HERMES_DASHBOARD = 4
        const val MSG_START_HERMES_OFFLINE_LLAMA = 5
        const val MSG_LLAMA_TELEMETRY = 6
        const val MSG_LLAMA_UNLOAD_RELOAD = 7
        const val MSG_STOP_HERMES_OFFLINE_LLAMA = 8
        const val MSG_TERMINATE_WORKER_PROCESS = 9

        const val KEY_RESULT_JSON = "result_json"
        const val KEY_WORKER_PID = "worker_pid"
        const val KEY_CALLER_UID = "caller_uid"
        const val KEY_HOME_DIR = "home_dir"
        const val KEY_SOURCE_DIR = "source_dir"
        const val KEY_MODEL_PATH = "model_path"
        const val KEY_N_CTX = "n_ctx"
        const val KEY_N_THREADS = "n_threads"
    }

    private lateinit var workerThread: HandlerThread
    private lateinit var messenger: Messenger

    override fun onCreate() {
        super.onCreate()
        workerThread = HandlerThread("local-probe-python-worker").apply { start() }
        messenger = Messenger(object : Handler(workerThread.looper) {
            override fun handleMessage(msg: Message) {
                val callingUid = Binder.getCallingUid()
                if (callingUid != Process.myUid()) {
                    return
                }
                val replyTo = msg.replyTo ?: return
                var shouldTerminateAfterReply = false
                val resultJson = if (msg.what == MSG_TERMINATE_WORKER_PROCESS) {
                    shouldTerminateAfterReply = true
                    """{"ok":true,"terminating_pid":${Process.myPid()}}"""
                } else {
                    ensurePython()
                    val mod = Python.getInstance().getModule("ares_probe.runtime_probe")
                    when (msg.what) {
                        MSG_START_SERVER -> mod.callAttr("start_loopback_uvicorn_service").toString()
                        MSG_STOP_SERVER -> mod.callAttr("stop_loopback_uvicorn_service").toString()
                        MSG_START_HERMES_DASHBOARD -> {
                            val homeDir = msg.data.getString(KEY_HOME_DIR) ?: ""
                            val sourceDir = msg.data.getString(KEY_SOURCE_DIR) ?: ""
                            mod.callAttr("start_hermes_dashboard_service", homeDir, sourceDir).toString()
                        }
                        MSG_STOP_HERMES_DASHBOARD -> mod.callAttr("stop_hermes_dashboard_service").toString()
                        MSG_START_HERMES_OFFLINE_LLAMA -> {
                            val homeDir = msg.data.getString(KEY_HOME_DIR) ?: ""
                            val sourceDir = msg.data.getString(KEY_SOURCE_DIR) ?: ""
                            val modelPath = msg.data.getString(KEY_MODEL_PATH) ?: ""
                            val nCtx = msg.data.getInt(KEY_N_CTX, 4096)
                            val nThreads = msg.data.getInt(KEY_N_THREADS, 2)
                            mod.callAttr(
                                "start_hermes_offline_llama_service",
                                homeDir,
                                sourceDir,
                                modelPath,
                                nCtx,
                                nThreads,
                            ).toString()
                        }
                        MSG_LLAMA_TELEMETRY -> mod.callAttr("get_hermes_offline_llama_telemetry").toString()
                        MSG_LLAMA_UNLOAD_RELOAD -> {
                            val modelPath = msg.data.getString(KEY_MODEL_PATH) ?: ""
                            val nCtx = msg.data.getInt(KEY_N_CTX, 4096)
                            val nThreads = msg.data.getInt(KEY_N_THREADS, 2)
                            mod.callAttr(
                                "probe_llama_unload_reload_in_worker",
                                modelPath,
                                nCtx,
                                nThreads,
                            ).toString()
                        }
                        MSG_STOP_HERMES_OFFLINE_LLAMA -> mod.callAttr("stop_hermes_offline_llama_service").toString()
                        else -> """{"ok":false,"error":"unknown_message"}"""
                    }
                }
                val reply = Message.obtain(null, msg.what).apply {
                    data = Bundle().apply {
                        putString(KEY_RESULT_JSON, resultJson)
                        putInt(KEY_WORKER_PID, Process.myPid())
                        putInt(KEY_CALLER_UID, callingUid)
                    }
                }
                replyTo.send(reply)
                if (shouldTerminateAfterReply) {
                    Thread {
                        Thread.sleep(150)
                        Process.killProcess(Process.myPid())
                    }.start()
                }
            }
        })
    }

    private fun ensurePython() {
        if (!Python.isStarted()) {
            Python.start(AndroidPlatform(applicationContext))
        }
    }

    override fun onBind(intent: Intent?): IBinder = messenger.binder

    override fun onDestroy() {
        workerThread.quitSafely()
        super.onDestroy()
    }
}
