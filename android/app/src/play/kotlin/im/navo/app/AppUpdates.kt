package im.navo.app

import android.app.Activity
import com.google.android.play.core.appupdate.AppUpdateManagerFactory
import com.google.android.play.core.appupdate.AppUpdateOptions
import com.google.android.play.core.install.InstallException
import com.google.android.play.core.install.InstallStateUpdatedListener
import com.google.android.play.core.install.model.InstallErrorCode
import com.google.android.play.core.install.model.AppUpdateType
import com.google.android.play.core.install.model.InstallStatus
import com.google.android.play.core.install.model.UpdateAvailability
import io.flutter.plugin.common.MethodChannel

internal class AppUpdates(private val activity: Activity, channel: MethodChannel) {
    private val manager by lazy { AppUpdateManagerFactory.create(activity) }
    private var listening = false
    private val listener = InstallStateUpdatedListener {
        if (it.installStatus() in listOf(InstallStatus.DOWNLOADED, InstallStatus.FAILED, InstallStatus.CANCELED)) {
            channel.invokeMethod("changed", null)
        }
    }

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "channel" -> result.success("play")
                "check", "install" -> {
                    if (!listening) {
                        manager.registerListener(listener)
                        listening = true
                    }
                    manager.appUpdateInfo.addOnCompleteListener { task ->
                        try {
                            if ((task.exception as? InstallException)?.errorCode == InstallErrorCode.ERROR_APP_NOT_OWNED) {
                                result.error("playNotOwned", null, null)
                                return@addOnCompleteListener
                            }
                            val info = task.result
                            val status = info.updateAvailability()
                            val ready = info.installStatus() == InstallStatus.DOWNLOADED
                            val resume = status == UpdateAvailability.DEVELOPER_TRIGGERED_UPDATE_IN_PROGRESS
                            check(status != UpdateAvailability.UNKNOWN)
                            if (!ready && !resume && status != UpdateAvailability.UPDATE_AVAILABLE) {
                                result.success(null)
                                return@addOnCompleteListener
                            }
                            val immediate = resume || info.updatePriority() >= 4
                            val order = if (immediate) listOf(AppUpdateType.IMMEDIATE, AppUpdateType.FLEXIBLE)
                                        else listOf(AppUpdateType.FLEXIBLE, AppUpdateType.IMMEDIATE)
                            val type = order.firstOrNull { info.isUpdateTypeAllowed(it) }
                            if (call.method == "check") {
                                result.success(mapOf("version" to info.availableVersionCode().toString(),
                                    "important" to immediate, "ready" to ready, "resume" to resume))
                            } else if (ready) {
                                manager.completeUpdate().addOnCompleteListener { result.success(it.isSuccessful) }
                            } else {
                                check(type != null && !activity.isFinishing && !activity.isDestroyed)
                                result.success(manager.startUpdateFlowForResult(info, activity,
                                    AppUpdateOptions.newBuilder(type).build(), 4107))
                            }
                        } catch (_: Exception) { result.error("play", null, null) }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    fun dispose() { if (listening) manager.unregisterListener(listener) }
}
