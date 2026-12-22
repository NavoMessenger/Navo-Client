package im.navo.app

import android.app.Activity
import android.content.pm.PackageManager
import android.os.Build
import android.os.Process
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

internal class AppUpdates(private val activity: Activity, channel: MethodChannel) {
    private val executor = Executors.newSingleThreadExecutor()

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "channel" -> {
                    val abis = if (Process.is64Bit()) Build.SUPPORTED_64_BIT_ABIS else Build.SUPPORTED_32_BIT_ABIS
                    result.success(abis.firstOrNull { it == "arm64-v8a" || it == "armeabi-v7a" })
                }
                "verify" -> executor.execute {
                    val ok = runCatching {
                        verify(File(requireNotNull(call.argument<String>("path"))),
                            requireNotNull(call.argument<String>("version")))
                    }.getOrDefault(false)
                    activity.runOnUiThread { result.success(ok) }
                }
                else -> result.notImplemented()
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun verify(file: File, version: String): Boolean {
        if (file.canonicalFile.parentFile != File(activity.cacheDir, "navo-updates").canonicalFile) return false
        val pm = activity.packageManager
        val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES
                    else PackageManager.GET_SIGNATURES
        val installed = pm.getPackageInfo(activity.packageName, flags)
        val candidate = pm.getPackageArchiveInfo(file.path, flags) ?: return false
        if (candidate.packageName != installed.packageName || candidate.versionName != version) return false
        return if (Build.VERSION.SDK_INT >= 28) {
            val expected = installed.signingInfo?.apkContentsSigners?.toSet()
            !expected.isNullOrEmpty() && candidate.longVersionCode > installed.longVersionCode &&
                candidate.signingInfo?.apkContentsSigners?.toSet() == expected
        } else {
            val expected = installed.signatures?.toSet()
            !expected.isNullOrEmpty() && candidate.versionCode > installed.versionCode &&
                candidate.signatures?.toSet() == expected
        }
    }

    fun dispose() { executor.shutdown() }
}
