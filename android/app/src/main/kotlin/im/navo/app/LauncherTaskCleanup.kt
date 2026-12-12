package im.navo.app

import android.app.Activity
import android.app.ActivityManager
import android.os.Build
import android.util.Log

internal object LauncherTaskCleanup {
    @Suppress("DEPRECATION")
    fun removeObsoleteTasks(activity: Activity) {
        try {
            val manager = activity.getSystemService(ActivityManager::class.java)
            for (task in manager.appTasks) {
                try {
                    val info = task.taskInfo
                    // taskId moved into the public API in Android 10. Older
                    // releases expose the stable ID as persistentId instead.
                    val id = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        info.taskId
                    } else {
                        info.persistentId
                    }
                    if (id == activity.taskId) continue
                    val root = info.baseActivity ?: info.baseIntent.component
                    if (root?.packageName != activity.packageName) continue
                    if (!LauncherTaskPolicy.isObsoleteEntry(
                            activity.packageName, root.className, info.numActivities,
                        )) continue
                    task.setExcludeFromRecents(true)
                    task.finishAndRemoveTask()
                    Log.i("NavoStartup", "removed_obsolete_entry_task task=$id")
                } catch (_: RuntimeException) {
                    // A task can disappear between enumeration and removal.
                }
            }
        } catch (_: RuntimeException) {
            Log.w("NavoStartup", "entry_task_cleanup_unavailable")
        }
    }
}
