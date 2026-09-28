package com.startmaxing.app.update

import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.content.FileProvider
import com.startmaxing.app.BuildConfig
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL

/**
 * In-app updater for the private GitHub repository.
 *
 * Reads the rolling "latest" release published by .github/workflows/main.yml.
 * That release always carries two assets: the APK itself
 * (`startmaxing-latest.apk`) and a `latest-version.json` manifest describing
 * it. Because the repository is private, every request — release lookup and
 * asset download — must send the repository-scoped token baked in at build
 * time as the [BuildConfig.GITHUB_UPDATE_PAT] field.
 *
 * Token safety: anything inside an APK can be extracted by whoever has it.
 * The PAT must be fine-grained, Contents:Read only, scoped to this one
 * repository, and set to expire. If the app is ever distributed beyond the
 * owner's own devices, replace the embedded token with a server-side proxy
 * that authenticates users and forwards to the GitHub API.
 */
object AppUpdater {
    const val CHANNEL_NAME = "startmaxing.update/github"

    private const val REPO = "Arvindvincentz/startmaxing"
    private const val RELEASE_TAG = "latest"
    private const val APK_ASSET = "startmaxing-latest.apk"
    private const val MANIFEST_ASSET = "latest-version.json"
    private const val INSTALL_MIME = "application/vnd.android.package-archive"

    private data class UpdateManifest(
        val versionName: String,
        val versionCode: Long,
        val apkName: String,
        val apkUrl: String,
    )

    /** MethodChannel entry point; [result] must be answered on the main thread. */
    fun handle(call: MethodCall, context: Context, result: MethodChannel.Result) {
        when (call.method) {
            "checkForUpdate" -> CoroutineScope(Dispatchers.IO).launch {
                try {
                    val info = fetchLatestManifest()
                    val currentCode = currentVersionCode(context)
                    val available = info != null && info.versionCode > currentCode
                    withContext(Dispatchers.Main) {
                        result.success(
                            if (info == null) {
                                null
                            } else {
                                mapOf(
                                    "available" to available,
                                    "versionName" to info.versionName,
                                    "versionCode" to info.versionCode,
                                    "currentVersionCode" to currentCode,
                                )
                            },
                        )
                    }
                } catch (e: Exception) {
                    withContext(Dispatchers.Main) {
                        result.error("update_check_failed", e.message, null)
                    }
                }
            }
            "downloadAndInstall" -> CoroutineScope(Dispatchers.IO).launch {
                try {
                    val info = fetchLatestManifest()
                        ?: throw IllegalStateException("No $RELEASE_TAG release found")
                    val file = downloadApk(context, info)
                    withContext(Dispatchers.Main) {
                        promptInstall(context, file)
                        result.success(file.absolutePath)
                    }
                } catch (e: Exception) {
                    withContext(Dispatchers.Main) {
                        result.error("update_download_failed", e.message, null)
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun currentVersionCode(context: Context): Long {
        val packageInfo = context.packageManager.getPackageInfo(context.packageName, 0)
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            packageInfo.longVersionCode
        } else {
            @Suppress("DEPRECATION")
            packageInfo.versionCode.toLong()
        }
    }

    private fun openConnection(url: URL): HttpURLConnection {
        val connection = url.openConnection() as HttpURLConnection
        connection.connectTimeout = 15_000
        connection.readTimeout = 60_000
        connection.setRequestProperty("X-GitHub-Api-Version", "2022-11-28")
        val token = BuildConfig.GITHUB_UPDATE_PAT
        if (token.isNotBlank()) {
            connection.setRequestProperty("Authorization", "Bearer $token")
        }
        return connection
    }

    /** Returns null when the release or its manifest asset is missing. */
    private fun fetchLatestManifest(): UpdateManifest? {
        val connection = openConnection(URL("https://api.github.com/repos/$REPO/releases/tags/$RELEASE_TAG"))
        val body = try {
            if (connection.responseCode !in 200..299) return null
            connection.inputStream.use { it.readBytes().decodeToString() }
        } finally {
            connection.disconnect()
        }

        val assets = JSONObject(body).getJSONArray("assets")
        var apkUrl: String? = null
        var manifestJson: String? = null
        for (i in 0 until assets.length()) {
            val asset = assets.getJSONObject(i)
            when (asset.getString("name")) {
                APK_ASSET -> apkUrl = asset.getString("url")
                MANIFEST_ASSET -> manifestJson = downloadText(asset.getString("url"), "application/octet-stream")
            }
        }
        val manifest = manifestJson ?: return null
        val json = JSONObject(manifest)
        return UpdateManifest(
            versionName = json.getString("versionName"),
            versionCode = json.getLong("versionCode"),
            apkName = json.optString("apk", APK_ASSET),
            apkUrl = apkUrl ?: return null,
        )
    }

    private fun downloadText(url: String, accept: String): String {
        val connection = openConnection(URL(url))
        connection.setRequestProperty("Accept", accept)
        return try {
            connection.inputStream.use { it.readBytes().decodeToString() }
        } finally {
            connection.disconnect()
        }
    }

    private fun downloadApk(context: Context, info: UpdateManifest): File {
        val dir = File(context.cacheDir, "apks").apply { mkdirs() }
        val file = File(dir, APK_ASSET)
        val connection = openConnection(URL(info.apkUrl))
        connection.setRequestProperty("Accept", "application/octet-stream")
        try {
            connection.inputStream.use { input ->
                file.outputStream().use { output -> input.copyTo(output) }
            }
        } finally {
            connection.disconnect()
        }
        return file
    }

    private fun promptInstall(context: Context, apk: File) {
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", apk)
        val intent = Intent(Intent.ACTION_VIEW)
            .setDataAndType(uri, INSTALL_MIME)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        context.startActivity(intent)
    }
}
