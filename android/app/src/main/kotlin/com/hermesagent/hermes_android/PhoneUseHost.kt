package com.hermesagent.hermes_android

import android.app.Activity
import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference
import java.util.concurrent.Executors

/**
 * Flutter channel `com.hermesagent.ares/phone_use` (Settings → Phone use and the
 * NextGen `client.tool` broker). Mirrors [LocalRuntimeHost]: the phone-use
 * module lives in `:local-runtime-android` and is reached by reflection, so
 * normal remote-only/Play/Automotive builds link none of it and report
 * `supported: false`.
 */
internal object PhoneUseHost {
    const val CHANNEL = "com.hermesagent.ares/phone_use"
    private const val API_CLASS = "com.hermesagent.ares.phoneuse.PhoneUseHostApi"

    private val worker = Executors.newSingleThreadExecutor { r -> Thread(r, "ares-phone-use-host").apply { isDaemon = true } }
    private val main = Handler(Looper.getMainLooper())

    fun install(activity: Activity, flutterEngine: FlutterEngine) {
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        val api: Any? = if (BuildConfig.LOCAL_RUNTIME_ENABLED) {
            runCatching {
                Class.forName(API_CLASS).getConstructor(Context::class.java).newInstance(activity.applicationContext)
            }.getOrNull()
        } else {
            null
        }
        if (api == null) {
            channel.setMethodCallHandler { call, result ->
                if (call.method == "getStatus") result.success(mapOf("supported" to false)) else result.notImplemented()
            }
            return
        }
        val clazz = api.javaClass
        val activityRef = WeakReference(activity)
        fun invoke(name: String, vararg args: Pair<Class<*>, Any?>): Any? =
            clazz.getMethod(name, *args.map { it.first }.toTypedArray()).invoke(api, *args.map { it.second }.toTypedArray())

        channel.setMethodCallHandler { call, result ->
            val activityNow = activityRef.get()
            // Settings screens and the permission dialog belong on the UI thread.
            when (call.method) {
                "openAccessibilitySettings", "openNotificationAccessSettings", "openAppSettings" -> {
                    result.success(runCatching { invoke(call.method, Activity::class.java to activityNow) }.getOrDefault(false))
                    return@setMethodCallHandler
                }
                "requestPermission" -> {
                    result.success(
                        runCatching {
                            invoke(
                                "requestPermission",
                                Activity::class.java to activityNow,
                                String::class.java to (call.argument<String>("group") ?: ""),
                            )
                        }.getOrDefault(false),
                    )
                    return@setMethodCallHandler
                }
            }
            // Everything that touches files, providers or the accessibility tree runs off the UI thread.
            worker.execute {
                val reply = runCatching {
                    when (call.method) {
                        "getStatus" -> invoke("getStatus")
                        "saveSettings" -> invoke("saveSettings", Map::class.java to (call.argument<Map<String, Any?>>("settings") ?: emptyMap<String, Any?>()))
                        "readAudit" -> invoke("readAudit", Int::class.javaPrimitiveType!! to (call.argument<Int>("limit") ?: 100))
                        "clearAudit" -> invoke("clearAudit")
                        "execute" -> invoke(
                            "execute",
                            String::class.java to (call.argument<String>("method") ?: ""),
                            Map::class.java to call.argument<Map<String, Any?>>("args"),
                            Long::class.javaPrimitiveType!! to ((call.argument<Number>("timeoutMs") ?: 15000).toLong()),
                        )
                        else -> NOT_IMPLEMENTED
                    }
                }
                main.post {
                    reply.fold(
                        onSuccess = { if (it === NOT_IMPLEMENTED) result.notImplemented() else result.success(it) },
                        onFailure = { result.error("phone_use_failed", (it.cause ?: it).javaClass.simpleName, null) },
                    )
                }
            }
        }
    }

    private val NOT_IMPLEMENTED = Any()
}
