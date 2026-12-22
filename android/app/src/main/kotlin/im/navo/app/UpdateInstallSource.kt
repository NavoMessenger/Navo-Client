package im.navo.app

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import io.flutter.plugin.common.MethodChannel

/** Read only our own installation record. Installer names stay on device. */
internal object UpdateInstallSource {
    private val otherStores = setOf(
        "com.huawei.appmarket", "com.xiaomi.market", "com.xiaomi.mipicks",
        "com.sec.android.app.samsungapps", "com.oppo.market", "com.heytap.market",
        "com.bbk.appstore", "com.tencent.android.qqdownloader", "com.amazon.venezia",
        "org.fdroid.fdroid", "com.aurora.store",
    )
    private val installers = setOf(
        "com.android.packageinstaller", "com.google.android.packageinstaller",
        "com.samsung.android.packageinstaller", "com.miui.packageinstaller", "com.android.shell",
    )

    fun classify(installer: String?, store: Boolean, file: Boolean): String = when {
        installer == "com.android.vending" -> "play"
        installer in otherStores || store -> "other"
        installer in installers || file -> "file"
        else -> "unknown"
    }

    @Suppress("DEPRECATION")
    private fun read(activity: Activity): Pair<String, String?> {
        val pm = activity.packageManager
        val source = if (Build.VERSION.SDK_INT >= 30) pm.getInstallSourceInfo(activity.packageName) else null
        val installer = if (source != null) source.installingPackageName
                        else pm.getInstallerPackageName(activity.packageName)
        val kind = if (Build.VERSION.SDK_INT >= 33) source?.packageSource else null
        val store = kind == PackageInstaller.PACKAGE_SOURCE_STORE
        val file = kind == PackageInstaller.PACKAGE_SOURCE_LOCAL_FILE ||
            kind == PackageInstaller.PACKAGE_SOURCE_DOWNLOADED_FILE
        return classify(installer, store, file) to installer
    }

    fun register(activity: Activity, channel: MethodChannel) {
        channel.setMethodCallHandler { call, result ->
            val (source, installer) = runCatching { read(activity) }.getOrDefault("unknown" to null)
            when (call.method) {
                "source" -> result.success(source)
                "openStore" -> result.success(runCatching {
                    check(source == "other" && !installer.isNullOrBlank())
                    val uri = Uri.parse("market://details?id=${activity.packageName}")
                    activity.startActivity(Intent(Intent.ACTION_VIEW, uri).setPackage(installer))
                    true
                }.getOrDefault(false))
                else -> result.notImplemented()
            }
        }
    }
}
