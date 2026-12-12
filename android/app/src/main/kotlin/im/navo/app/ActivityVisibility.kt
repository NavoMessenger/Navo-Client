package im.navo.app

import android.app.Activity
import android.app.Application
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel

/** Includes native SDK activities: Flutter's own pause is not app background. */
class ActivityVisibility : Application.ActivityLifecycleCallbacks, EventChannel.StreamHandler {
    private val started = mutableSetOf<Activity>()
    private val handler = Handler(Looper.getMainLooper())
    private var sink: EventChannel.EventSink? = null
    private var published = false
    private val publishStopped = Runnable { publish(started.isNotEmpty()) }

    private fun publish(visible: Boolean) {
        if (published == visible) return
        published = visible
        sink?.success(visible)
    }
    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        sink = events
        events.success(started.isNotEmpty())
    }
    override fun onCancel(arguments: Any?) { sink = null }
    override fun onActivityStarted(activity: Activity) {
        handler.removeCallbacks(publishStopped)
        started.add(activity)
        publish(true)
    }
    override fun onActivityStopped(activity: Activity) {
        started.remove(activity)
        // Coalesce only the short handoff between two Activities in this app.
        if (started.isEmpty()) handler.postDelayed(publishStopped, 100)
    }
    override fun onActivityDestroyed(activity: Activity) {
        if (started.remove(activity) && started.isEmpty()) handler.post(publishStopped)
    }
    override fun onActivityCreated(activity: Activity, state: Bundle?) = Unit
    override fun onActivityResumed(activity: Activity) = Unit
    override fun onActivityPaused(activity: Activity) = Unit
    override fun onActivitySaveInstanceState(activity: Activity, state: Bundle) = Unit
}
