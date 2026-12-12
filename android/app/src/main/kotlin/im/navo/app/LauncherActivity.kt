package im.navo.app

import android.app.Activity
import android.content.Intent
import android.os.Bundle

/** Keeps the Flutter task independent of the launcher alias being disabled. */
class LauncherActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        android.util.Log.i("NavoStartup", "launcher_forward task=$taskId root=$isTaskRoot")
        // Preserve notification/plugin extras when their PendingIntent uses the
        // package's launcher intent. Only the component/task identity changes.
        startActivity(Intent(intent).setClass(this, MainActivity::class.java).apply {
            flags = LauncherTaskPolicy.mainFlags(flags)
        })
        // finish() alone can leave an empty launcher/splash snapshot in Recents.
        // Never remove a host task if this entry was started inside another one.
        if (isTaskRoot) finishAndRemoveTask() else finish()
    }
}
