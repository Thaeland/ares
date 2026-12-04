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
 * Verifies embedded CPython 3.14 lifecycle, authenticated loopback uvicorn bind, and
 * cooperative shutdown without terminating the caller process.
 */
class LocalProbeService : Service() {

    companion object {
        const val MSG_START_SERVER = 1
        const val MSG_STOP_SERVER = 2
        const val KEY_RESULT_JSON = "result_json"
        const val KEY_WORKER_PID = "worker_pid"
        const val KEY_CALLER_UID = "caller_uid"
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
                ensurePython()
                val mod = Python.getInstance().getModule("ares_probe.runtime_probe")
                val resultJson = when (msg.what) {
                    MSG_START_SERVER -> mod.callAttr("start_loopback_uvicorn_service").toString()
                    MSG_STOP_SERVER -> mod.callAttr("stop_loopback_uvicorn_service").toString()
                    else -> """{"ok":false,"error":"unknown_message"}"""
                }
                val reply = Message.obtain(null, msg.what).apply {
                    data = Bundle().apply {
                        putString(KEY_RESULT_JSON, resultJson)
                        putInt(KEY_WORKER_PID, Process.myPid())
                        putInt(KEY_CALLER_UID, callingUid)
                    }
                }
                replyTo.send(reply)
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
