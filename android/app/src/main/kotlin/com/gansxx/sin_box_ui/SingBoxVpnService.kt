package com.gansxx.sin_box_ui

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import android.util.Log
import hev.htproxy.TProxyService
import java.io.BufferedReader
import java.io.File
import java.io.InputStreamReader
import java.net.InetSocketAddress
import java.net.Socket
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

class SingBoxVpnService : VpnService() {
    companion object {
        const val TAG = "SingBoxVpnService"
        const val ACTION_START = "com.gansxx.sin_box_ui.ACTION_START"
        const val ACTION_STOP = "com.gansxx.sin_box_ui.ACTION_STOP"

        const val EXTRA_CONFIG_JSON = "configJson"
        const val EXTRA_SOCKS_PORT = "socksPort"
        const val EXTRA_MTU = "mtu"
        const val EXTRA_IPV6 = "ipv6"
        const val EXTRA_MODE = "mode"

        private const val CHANNEL_ID = "sin_box_ui_vpn"
        private const val NOTIFICATION_ID = 1001
    }

    private val running = AtomicBoolean(false)
    private var workerThread: Thread? = null
    private var logThread: Thread? = null
    private var statsExecutor: ScheduledExecutorService? = null
    private var singBoxProcess: Process? = null
    private var tunFd: ParcelFileDescriptor? = null
    private var tproxyStarted = false

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                stopTunnel()
                return START_NOT_STICKY
            }
            ACTION_START -> {
                val configJson = intent.getStringExtra(EXTRA_CONFIG_JSON) ?: ""
                val socksPort = intent.getIntExtra(EXTRA_SOCKS_PORT, 10808)
                val mtu = intent.getIntExtra(EXTRA_MTU, 8500)
                val ipv6 = intent.getBooleanExtra(EXTRA_IPV6, false)
                val mode = intent.getStringExtra(EXTRA_MODE) ?: "vpn"
                startForegroundNotification("Starting sing-box...")
                startTunnel(configJson, socksPort, mtu, ipv6, mode)
                return START_STICKY
            }
            else -> return START_NOT_STICKY
        }
    }

    private fun startTunnel(
        configJson: String,
        socksPort: Int,
        mtu: Int,
        ipv6: Boolean,
        mode: String,
    ) {
        if (running.get()) {
            stopResources()
        }
        running.set(true)
        VpnEventBus.emitState("connecting")

        workerThread = Thread {
            try {
                if (configJson.isBlank()) {
                    throw IllegalStateException("Empty sing-box config")
                }

                val configFile = File(filesDir, "sing-box-config.json")
                configFile.writeText(configJson)

                val singBoxBin = File(applicationInfo.nativeLibraryDir, "libsingbox.so")
                if (!singBoxBin.exists()) {
                    throw IllegalStateException("libsingbox.so not found at ${singBoxBin.absolutePath}")
                }
                if (!singBoxBin.canExecute()) {
                    singBoxBin.setExecutable(true)
                }

                VpnEventBus.emitLog("Launching ${singBoxBin.name} (mode=$mode, port=$socksPort)")
                Log.i(TAG, "Launching ${singBoxBin.absolutePath} with config ${configFile.absolutePath}")

                val checkProc = ProcessBuilder(singBoxBin.absolutePath, "check", "-c", configFile.absolutePath)
                    .redirectErrorStream(true)
                    .start()
                val checkOutput = checkProc.inputStream.bufferedReader(Charsets.UTF_8).readText().trim()
                val checkCode = checkProc.waitFor()
                if (checkCode != 0) {
                    throw IllegalStateException("sing-box check failed ($checkCode): $checkOutput")
                }

                val proc = ProcessBuilder(singBoxBin.absolutePath, "run", "-c", configFile.absolutePath)
                    .directory(filesDir)
                    .redirectErrorStream(true)
                    .start()
                singBoxProcess = proc

                logThread = Thread {
                    try {
                        BufferedReader(InputStreamReader(proc.inputStream, Charsets.UTF_8)).use { reader ->
                            var line: String?
                            while (reader.readLine().also { line = it } != null) {
                                val text = line ?: continue
                                Log.d(TAG, text)
                                VpnEventBus.emitLog(text)
                            }
                        }
                    } catch (_: Exception) {
                    }
                }.also { it.start() }

                val ready = waitForLocalPort(socksPort, proc, 6000L)
                if (!ready) {
                    val code = try { proc.exitValue() } catch (_: Exception) { -1 }
                    throw IllegalStateException("sing-box failed to listen on 127.0.0.1:$socksPort (exit=$code)")
                }

                if (mode == "vpn") {
                    val builder = Builder()
                        .setSession("SingBox UI")
                        .setMtu(mtu)
                        .setBlocking(false)
                        .addAddress("198.18.0.1", 30)
                        .addRoute("0.0.0.0", 0)
                        .addDnsServer("198.18.0.2")

                    if (ipv6) {
                        builder.addAddress("fc00::1", 126)
                        builder.addRoute("::", 0)
                    }

                    // Exclude our own package so libsingbox.so traffic bypasses the TUN loop.
                    try {
                        builder.addDisallowedApplication(packageName)
                    } catch (e: Exception) {
                        Log.w(TAG, "addDisallowedApplication failed: ${e.message}")
                    }

                    val pfd = builder.establish()
                        ?: throw IllegalStateException("VpnService.Builder.establish() returned null")
                    tunFd = pfd

                    val tproxyConf = File(cacheDir, "tproxy.yml")
                    val yaml = buildString {
                        appendLine("misc:")
                        appendLine("  task-stack-size: 81920")
                        appendLine("tunnel:")
                        appendLine("  mtu: $mtu")
                        appendLine("  icmp: 'reply'")
                        appendLine("socks5:")
                        appendLine("  port: $socksPort")
                        appendLine("  address: '127.0.0.1'")
                        appendLine("  udp: 'udp'")
                        appendLine("mapdns:")
                        appendLine("  address: 198.18.0.2")
                        appendLine("  port: 53")
                        appendLine("  network: 100.64.0.0")
                        appendLine("  netmask: 255.192.0.0")
                        appendLine("  cache-size: 10000")
                    }
                    tproxyConf.writeText(yaml)

                    val started = TProxyService.TProxyStartService(tproxyConf.absolutePath, pfd.fd)
                    if (!started) {
                        throw IllegalStateException("hev-socks5-tunnel failed to start")
                    }
                    tproxyStarted = true
                    VpnEventBus.emitLog("TUN mode active (hev-socks5-tunnel, fd=${pfd.fd}, MTU=$mtu, IPv6=$ipv6)")
                    Log.i(TAG, "TUN mode established (fd=${pfd.fd}, mtu=$mtu, ipv6=$ipv6)")
                    startStatsLoop()
                    updateNotification("Connected · TUN mode (MTU $mtu)")
                } else {
                    VpnEventBus.emitLog("Proxy-only mode listening on 127.0.0.1:$socksPort")
                    updateNotification("Connected · Proxy 127.0.0.1:$socksPort")
                }

                VpnEventBus.emitState("connected")
            } catch (e: Exception) {
                Log.e(TAG, "Failed to start tunnel", e)
                VpnEventBus.emitLog("ERROR: ${e.message ?: e.javaClass.simpleName}")
                VpnEventBus.emitState("error")
                stopResources()
                running.set(false)
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
            }
        }.also { it.start() }
    }

    private fun waitForLocalPort(port: Int, proc: Process, timeoutMs: Long): Boolean {
        val deadline = System.currentTimeMillis() + timeoutMs
        while (System.currentTimeMillis() < deadline && running.get()) {
            try {
                if (!proc.isAlive) return false
                Socket().use { socket ->
                    socket.connect(InetSocketAddress("127.0.0.1", port), 300)
                    return true
                }
            } catch (_: Exception) {
                try {
                    Thread.sleep(180)
                } catch (_: InterruptedException) {
                    return false
                }
            }
        }
        return false
    }

    private fun startStatsLoop() {
        statsExecutor?.shutdownNow()
        statsExecutor = Executors.newSingleThreadScheduledExecutor().also { exec ->
            exec.scheduleAtFixedRate({
                try {
                    if (tproxyStarted && TProxyService.TProxyIsRunning()) {
                        val stats = TProxyService.TProxyGetStats()
                        if (stats != null && stats.size >= 4) {
                            VpnEventBus.emitStats(txBytes = stats[1], rxBytes = stats[3])
                        }
                    }
                } catch (_: Exception) {
                }
            }, 1, 1, TimeUnit.SECONDS)
        }
    }

    private fun stopResources() {
        statsExecutor?.shutdownNow()
        statsExecutor = null

        if (tproxyStarted) {
            try {
                TProxyService.TProxyStopService()
            } catch (e: Exception) {
                Log.w(TAG, "TProxyStopService error: ${e.message}")
            }
            tproxyStarted = false
        }

        try {
            tunFd?.close()
        } catch (_: Exception) {
        }
        tunFd = null

        singBoxProcess?.let { proc ->
            try {
                proc.destroy()
                if (!proc.waitFor(2, TimeUnit.SECONDS)) {
                    proc.destroyForcibly()
                }
            } catch (_: Exception) {
            }
        }
        singBoxProcess = null

        logThread?.interrupt()
        logThread = null
    }

    private fun stopTunnel() {
        if (!running.getAndSet(false)) {
            stopResources()
            VpnEventBus.emitState("disconnected")
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return
        }
        VpnEventBus.emitState("disconnecting")
        stopResources()
        VpnEventBus.emitLog("SingBox VPN service stopped.")
        VpnEventBus.emitState("disconnected")
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun createNotificationChannel() {
        val manager = getSystemService(NotificationManager::class.java) ?: return
        val existing = manager.getNotificationChannel(CHANNEL_ID)
        if (existing == null) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "SingBox UI VPN",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Active sing-box proxy tunnel status"
                setShowBadge(false)
            }
            manager.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(text: String): Notification {
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentIntent = PendingIntent.getActivity(
            this,
            0,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val stopIntent = Intent(this, SingBoxVpnService::class.java).apply {
            action = ACTION_STOP
        }
        val stopPendingIntent = PendingIntent.getService(
            this,
            1,
            stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        return Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("SingBox UI")
            .setContentText(text)
            .setSmallIcon(android.R.drawable.stat_sys_warning)
            .setOngoing(true)
            .setContentIntent(contentIntent)
            .addAction(
                Notification.Action.Builder(null, "Disconnect", stopPendingIntent).build()
            )
            .build()
    }

    private fun startForegroundNotification(text: String) {
        createNotificationChannel()
        val notification = buildNotification(text)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun updateNotification(text: String) {
        val manager = getSystemService(NotificationManager::class.java) ?: return
        manager.notify(NOTIFICATION_ID, buildNotification(text))
    }

    override fun onRevoke() {
        stopTunnel()
        super.onRevoke()
    }

    override fun onDestroy() {
        if (running.getAndSet(false)) {
            stopResources()
            VpnEventBus.emitState("disconnected")
        }
        super.onDestroy()
    }
}
