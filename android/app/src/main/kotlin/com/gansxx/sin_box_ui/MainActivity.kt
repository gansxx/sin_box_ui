package com.gansxx.sin_box_ui

import android.app.Activity
import android.content.Intent
import android.net.VpnService
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    companion object {
        private const val VPN_CHANNEL = "com.gansxx.sinboxui/vpn"
        private const val EVENT_CHANNEL = "com.gansxx.sinboxui/events"
        private const val UPDATER_CHANNEL = "com.gansxx.sinboxui/updater"
        private const val UPDATER_EVENT_CHANNEL = "com.gansxx.sinboxui/updater_events"
        private const val VPN_PREPARE_REQUEST_CODE = 2401
    }

    private var pendingStartArgs: Map<String, Any?>? = null
    private var pendingStartResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    VpnEventBus.attach(events)
                }

                override fun onCancel(arguments: Any?) {
                    VpnEventBus.detach()
                }
            })

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, UPDATER_EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    UpdaterEventBus.attach(events)
                }

                override fun onCancel(arguments: Any?) {
                    UpdaterEventBus.detach()
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UPDATER_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getDeviceAbis" -> {
                        result.success(Build.SUPPORTED_ABIS.toList())
                    }
                    "canInstallPackages" -> {
                        result.success(AndroidReleaseUpdater.canInstallPackages(this))
                    }
                    "openInstallPermissionSettings" -> {
                        startActivity(AndroidReleaseUpdater.buildUnknownSourcesSettingsIntent(this))
                        result.success(true)
                    }
                    "openUrl" -> {
                        val url = call.argument<String>("url")?.trim() ?: ""
                        if (!url.startsWith("https://")) {
                            result.error("INVALID_URL", "Only https:// URLs are allowed", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val intent = Intent(Intent.ACTION_VIEW, android.net.Uri.parse(url)).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("OPEN_URL_FAILED", e.message ?: e.javaClass.simpleName, null)
                        }
                    }
                    "downloadAndInstallApk" -> {
                        val url = call.argument<String>("url") ?: ""
                        val fileName = call.argument<String>("fileName") ?: "update.apk"
                        val sha256 = call.argument<String>("sha256")
                        Thread {
                            try {
                                val apkFile = AndroidReleaseUpdater.downloadApkToCache(
                                    context = applicationContext,
                                    downloadUrl = url,
                                    fileName = fileName,
                                    expectedSha256 = sha256,
                                    onProgress = { done, total ->
                                        UpdaterEventBus.emitProgress(done, total)
                                    },
                                )
                                runOnUiThread {
                                    startActivity(
                                        AndroidReleaseUpdater.buildInstallApkIntent(
                                            this,
                                            apkFile,
                                        )
                                    )
                                    result.success(true)
                                }
                            } catch (e: Exception) {
                                runOnUiThread {
                                    result.error(
                                        "UPDATE_FAILED",
                                        e.message ?: e.javaClass.simpleName,
                                        null,
                                    )
                                }
                            }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, VPN_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startVpn" -> {
                        val configJson = call.argument<String>("configJson") ?: ""
                        val socksPort = call.argument<Int>("socksPort") ?: 10808
                        val mtu = call.argument<Int>("mtu") ?: 8500
                        val ipv6 = call.argument<Boolean>("ipv6") ?: false
                        val mode = call.argument<String>("mode") ?: "vpn"
                        val args = mapOf(
                            "configJson" to configJson,
                            "socksPort" to socksPort,
                            "mtu" to mtu,
                            "ipv6" to ipv6,
                            "mode" to mode,
                        )
                        if (mode == "vpn") {
                            val prepareIntent = VpnService.prepare(this)
                            if (prepareIntent != null) {
                                pendingStartArgs = args
                                pendingStartResult = result
                                @Suppress("DEPRECATION")
                                startActivityForResult(prepareIntent, VPN_PREPARE_REQUEST_CODE)
                                return@setMethodCallHandler
                            }
                        }
                        launchVpnService(args)
                        result.success(true)
                    }
                    "stopVpn" -> {
                        val stopIntent = Intent(this, SingBoxVpnService::class.java).apply {
                            action = SingBoxVpnService.ACTION_STOP
                        }
                        startService(stopIntent)
                        result.success(true)
                    }
                    "getStatus" -> {
                        result.success(VpnEventBus.currentState)
                    }
                    "checkConfig" -> {
                        val configJson = call.argument<String>("configJson") ?: ""
                        Thread {
                            val err = runSingBoxCheck(configJson)
                            runOnUiThread { result.success(err) }
                        }.start()
                    }
                    "getCoreVersion" -> {
                        Thread {
                            val ver = runSingBoxVersion()
                            runOnUiThread { result.success(ver) }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == VPN_PREPARE_REQUEST_CODE) {
            val args = pendingStartArgs
            val res = pendingStartResult
            pendingStartArgs = null
            pendingStartResult = null
            if (resultCode == Activity.RESULT_OK && args != null) {
                launchVpnService(args)
                res?.success(true)
            } else {
                res?.success(false)
            }
        }
    }

    private fun launchVpnService(args: Map<String, Any?>) {
        val intent = Intent(this, SingBoxVpnService::class.java).apply {
            action = SingBoxVpnService.ACTION_START
            putExtra(SingBoxVpnService.EXTRA_CONFIG_JSON, args["configJson"] as? String ?: "")
            putExtra(SingBoxVpnService.EXTRA_SOCKS_PORT, args["socksPort"] as? Int ?: 10808)
            putExtra(SingBoxVpnService.EXTRA_MTU, args["mtu"] as? Int ?: 8500)
            putExtra(SingBoxVpnService.EXTRA_IPV6, args["ipv6"] as? Boolean ?: false)
            putExtra(SingBoxVpnService.EXTRA_MODE, args["mode"] as? String ?: "vpn")
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(intent)
        } else {
            startService(intent)
        }
    }

    private fun runSingBoxCheck(configJson: String): String {
        return try {
            val bin = File(applicationInfo.nativeLibraryDir, "libsingbox.so")
            if (!bin.exists()) return "libsingbox.so missing"
            val tmp = File(cacheDir, "check-config.json")
            tmp.writeText(configJson)
            val proc = ProcessBuilder(bin.absolutePath, "check", "-c", tmp.absolutePath)
                .redirectErrorStream(true)
                .start()
            val out = proc.inputStream.bufferedReader().readText().trim()
            val code = proc.waitFor()
            if (code == 0) "" else (out.ifEmpty { "check exited $code" })
        } catch (e: Exception) {
            e.message ?: e.javaClass.simpleName
        }
    }

    private fun runSingBoxVersion(): String {
        return try {
            val bin = File(applicationInfo.nativeLibraryDir, "libsingbox.so")
            if (!bin.exists()) return "unknown"
            val proc = ProcessBuilder(bin.absolutePath, "version")
                .redirectErrorStream(true)
                .start()
            val out = proc.inputStream.bufferedReader().readText().trim()
            proc.waitFor()
            out.lineSequence().firstOrNull()?.trim() ?: "sing-box"
        } catch (_: Exception) {
            "unknown"
        }
    }
}
