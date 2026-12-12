package im.navo.app

import android.app.Application
import android.os.Build
import android.util.Log

/**
 * Installs a native liblog filter so Google Mobile Ads spam (`W/Ads-cont`, …)
 * never reaches logcat / `flutter run`. Also defers related main-thread work.
 */
class NavoApplication : Application() {
    val activityVisibility = ActivityVisibility()
    private var foregroundRuntime: ForegroundFlutterRuntime? = null

    @Synchronized
    fun foregroundRuntime(shellArgs: Array<String> = emptyArray()): ForegroundFlutterRuntime {
        return foregroundRuntime ?: ForegroundFlutterRuntime(this, shellArgs, activityVisibility).also {
            foregroundRuntime = it
        }
    }

    override fun onCreate() {
        suppressGoogleAdsLogNoise()
        super.onCreate()
        registerActivityLifecycleCallbacks(activityVisibility)
    }

    companion object {
        private const val TAG = "NavoApplication"

        private val AD_LOG_TAGS = arrayOf(
            "Ads",
            "Ads-cont",
            "Ads-Lite",
            "Ads-Native",
            "Ads-Banner",
            "Ads-adreq",
            "DynamiteModule",
        )

        fun suppressGoogleAdsLogNoise() {
            // Preferred: process-wide logger filter (API 30+ via liblog).
            if (Build.VERSION.SDK_INT >= 30) {
                try {
                    System.loadLibrary("navo_ads_log_filter")
                    nativeInstallAdsLogFilter()
                    return
                } catch (t: Throwable) {
                    Log.w(TAG, "ads log filter unavailable: ${t.message}")
                }
            }
            // Fallback: per-tag minimum priority (honored when liblog checks tags).
            for (tag in AD_LOG_TAGS) {
                setLogTagLevel(tag, "S")
            }
        }

        @JvmStatic
        private external fun nativeInstallAdsLogFilter()

        private fun setLogTagLevel(tag: String, level: String) {
            val key = "log.tag.$tag"
            try {
                val clazz = Class.forName("android.os.SystemProperties")
                val set = clazz.getMethod("set", String::class.java, String::class.java)
                set.invoke(null, key, level)
            } catch (_: Throwable) {
                try {
                    Runtime.getRuntime().exec(arrayOf("/system/bin/setprop", key, level))
                } catch (_: Throwable) {
                }
            }
        }
    }
}
