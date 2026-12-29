package com.gansxx.sin_box_ui

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.EventChannel
import java.io.File
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URI
import java.net.URL
import java.security.MessageDigest

object UpdaterEventBus {
    private val mainHandler = Handler(Looper.getMainLooper())

    @Volatile
    private var sink: EventChannel.EventSink? = null

    fun attach(eventSink: EventChannel.EventSink?) {
        sink = eventSink
    }

    fun detach() {
        sink = null
    }

    fun emitProgress(downloaded: Long, total: Long) {
        mainHandler.post {
            sink?.success(
                mapOf(
                    "type" to "progress",
                    "downloaded" to downloaded,
                    "total" to total,
                )
            )
        }
    }
}

object AndroidReleaseUpdater {
    private const val CONNECT_TIMEOUT_MS = 10_000
    private const val READ_TIMEOUT_MS = 20_000
    private const val UPDATES_SUBDIR = "updates"
    private const val MAX_REDIRECTS = 5
    private val SHA256_REGEX = Regex("""^[0-9a-fA-F]{64}$""")
    private val TRUSTED_HOSTS = setOf(
        "github.com",
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com",
    )

    fun isTrustedGitHubDownloadUrl(url: String): Boolean {
        val uri = try {
            URI(url.trim())
        } catch (_: Exception) {
            return false
        }
        if (!uri.scheme.equals("https", ignoreCase = true)) return false
        val host = uri.host?.lowercase() ?: return false
        return host in TRUSTED_HOSTS || host.endsWith(".githubusercontent.com")
    }

    fun normalizeSha256(raw: String?): String? {
        val cleaned = raw?.trim().orEmpty().removePrefix("sha256:").removePrefix("SHA256:")
        return cleaned.takeIf { SHA256_REGEX.matches(it) }?.lowercase()
    }

    fun canInstallPackages(context: Context): Boolean =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            context.packageManager.canRequestPackageInstalls()
        } else {
            true
        }

    fun buildUnknownSourcesSettingsIntent(context: Context): Intent =
        Intent(
            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
            Uri.parse("package:${context.packageName}"),
        ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

    fun buildInstallApkIntent(context: Context, apkFile: File): Intent {
        val uri = FileProvider.getUriForFile(
            context,
            "${context.packageName}.fileprovider",
            apkFile,
        )
        return Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
    }

    fun downloadApkToCache(
        context: Context,
        downloadUrl: String,
        fileName: String,
        expectedSha256: String?,
        onProgress: (Long, Long) -> Unit,
    ): File {
        require(isTrustedGitHubDownloadUrl(downloadUrl)) {
            "Untrusted APK download URL: $downloadUrl"
        }
        val updatesDir = File(context.cacheDir, UPDATES_SUBDIR).apply { mkdirs() }
        updatesDir.listFiles()?.forEach { it.delete() }

        val safeName = fileName.replace(Regex("[^a-zA-Z0-9._-]"), "_")
        val targetFile = File(updatesDir, safeName)
        val tempFile = File(updatesDir, "$safeName.part")

        var currentUrl = downloadUrl
        var conn: HttpURLConnection? = null
        try {
            for (hop in 0 until MAX_REDIRECTS) {
                require(isTrustedGitHubDownloadUrl(currentUrl)) {
                    "Untrusted redirect target: $currentUrl"
                }
                val nextConn = (URL(currentUrl).openConnection() as HttpURLConnection).apply {
                    instanceFollowRedirects = false
                    requestMethod = "GET"
                    connectTimeout = CONNECT_TIMEOUT_MS
                    readTimeout = READ_TIMEOUT_MS
                }
                val code = nextConn.responseCode
                if (code in 300..399) {
                    val location = nextConn.getHeaderField("Location")
                        ?: throw IllegalStateException("Redirect ($code) missing Location header")
                    nextConn.disconnect()
                    currentUrl = URL(URL(currentUrl), location).toString()
                    continue
                }
                if (code !in 200..299) {
                    nextConn.disconnect()
                    throw IllegalStateException("APK download failed (HTTP $code)")
                }
                conn = nextConn
                break
            }

            val activeConn = conn ?: throw IllegalStateException("Too many redirects")
            val totalBytes = activeConn.contentLengthLong
            val digest = MessageDigest.getInstance("SHA-256")
            var downloaded = 0L
            var lastReport = 0L
            val buf = ByteArray(16 * 1024)

            activeConn.inputStream.use { input ->
                FileOutputStream(tempFile).use { output ->
                    while (true) {
                        val read = input.read(buf)
                        if (read <= 0) break
                        output.write(buf, 0, read)
                        digest.update(buf, 0, read)
                        downloaded += read
                        val now = System.currentTimeMillis()
                        if (now - lastReport >= 150 || downloaded == totalBytes) {
                            lastReport = now
                            onProgress(downloaded, totalBytes)
                        }
                    }
                    output.flush()
                }
            }

            val expected = normalizeSha256(expectedSha256)
            if (expected != null) {
                val actual = digest.digest().joinToString("") { "%02x".format(it) }
                if (actual != expected) {
                    tempFile.delete()
                    throw SecurityException("APK SHA-256 mismatch (expected $expected, got $actual)")
                }
            }

            if (targetFile.exists()) targetFile.delete()
            if (!tempFile.renameTo(targetFile)) {
                tempFile.copyTo(targetFile, overwrite = true)
                tempFile.delete()
            }
            return targetFile
        } catch (err: Exception) {
            tempFile.delete()
            throw err
        } finally {
            conn?.disconnect()
        }
    }
}
