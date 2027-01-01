package com.example.parking_app

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodChannel
import java.io.File

class ParkITUpdateProvider : FileProvider()

/** Share only the verified APK in private cache, and only with Android's installer. */
internal class UpdateInstaller(private val activity: Activity) {
    private val pm get() = activity.packageManager
    private val folder get() = File(activity.cacheDir, "updates")

    fun directory(): String {
        check(folder.isDirectory || folder.mkdirs())
        return folder.absolutePath
    }

    // Only touch the app's private installer cache. Keep a newer APK ready
    // for retry if the user dismissed Android's installer.
    @Suppress("DEPRECATION")
    fun cleanInstalledUpdate() {
        val apk = File(folder, "ParkIT.apk")
        val part = File(folder, "ParkIT.apk.part")
        if (part.exists() && System.currentTimeMillis() - part.lastModified() > 86_400_000L) {
            part.delete()
        }
        if (!apk.isFile) return
        val cached = pm.getPackageArchiveInfo(apk.absolutePath, 0) ?: return
        if (cached.packageName == activity.packageName &&
            code(cached) <= code(pm.getPackageInfo(activity.packageName, 0))) {
            apk.delete()
        }
    }

    fun canInstall() = Build.VERSION.SDK_INT < 26 || pm.canRequestPackageInstalls()

    fun requestPermission() {
        if (Build.VERSION.SDK_INT >= 26 && !canInstall()) {
            val uri = Uri.parse("package:" + activity.packageName)
            activity.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, uri))
        }
    }

    @Suppress("DEPRECATION")
    private fun signers(info: PackageInfo) = if (Build.VERSION.SDK_INT >= 28) {
        info.signingInfo?.apkContentsSigners?.toSet()
    } else {
        info.signatures?.toSet()
    }

    @Suppress("DEPRECATION")
    private fun code(info: PackageInfo) =
        if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()

    @Suppress("DEPRECATION")
    fun install(version: String, result: MethodChannel.Result) {
        val apk = File(folder, "ParkIT.apk")
        // Android parses and verifies the APK when signing information is requested.
        Thread {
            val valid = runCatching {
                val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES
                    else PackageManager.GET_SIGNATURES
                val installed = pm.getPackageInfo(activity.packageName, flags)
                val update = checkNotNull(pm.getPackageArchiveInfo(apk.absolutePath, flags))
                val current = signers(installed)
                update.packageName == installed.packageName && update.versionName == version &&
                    code(update) > code(installed) && !current.isNullOrEmpty() &&
                    current == signers(update)
            }.getOrDefault(false)
            activity.runOnUiThread {
                if (!valid) {
                    result.error("invalid_update", "Invalid ParkIT update", null)
                } else if (!canInstall() || activity.isFinishing || activity.isDestroyed) {
                    result.error("permission", "Installer unavailable", null)
                } else {
                    try {
                        val uri = FileProvider.getUriForFile(activity, activity.packageName + ".updates", apk)
                        activity.startActivity(Intent(Intent.ACTION_VIEW)
                            .setDataAndType(uri, "application/vnd.android.package-archive")
                            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
                        result.success(null)
                    } catch (_: Exception) {
                        result.error("install", "Could not open the installer", null)
                    }
                }
            }
        }.start()
    }
}
