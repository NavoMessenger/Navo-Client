package im.navo.app

import android.annotation.SuppressLint
import android.app.*
import android.content.*
import android.net.Uri
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject

/** Only the opaque occurrence ID and generic reminder text leave the AI store.
 * Never start Flutter or make a model request from a broadcast receiver. */
internal class ScheduledTaskAlarms(private val context: Context) {
    private val prefs = context.getSharedPreferences("navo.ai.alarms.v1", Context.MODE_PRIVATE)
    private val alarms = context.getSystemService(AlarmManager::class.java)
    private val notifications = NotificationManagerCompat.from(context)
    private val channel = "navo_ai_reminders_v1"
    private val format = Regex("""navo\.ai\.v1\.[0-9]{1,10}\.[a-zA-Z0-9_.:-]{1,160}""")

    fun register(messenger: BinaryMessenger) {
        // Android drops scheduled alarms after force-stop. Reconcile durable
        // reminders on the next launch, before Flutter checks pending IDs.
        restore()
        MethodChannel(messenger, "app.scheduled_notifications").setMethodCallHandler { call, result ->
            try {
                val value: Any? = when (call.method) {
                    "schedule" -> schedule(
                        requireNotNull(call.argument<String>("runId")),
                        requireNotNull(call.argument<Number>("at")).toLong(),
                        requireNotNull(call.argument<String>("body")).take(256))
                    "cancel" -> { cancel(call.arguments as String); null }
                    "pending" -> {
                        restore(rearm = false)
                        prefs.all.keys.filter { format.matches(it) }
                    }
                    "permission" -> allowed()
                    "beginPreparation", "endPreparation" -> null
                    "purgeAccount" -> { purge((call.arguments as Number).toInt()); null }
                    else -> return@setMethodCallHandler result.notImplemented()
                }
                result.success(value)
            } catch (_: Exception) {
                result.error("alarm_unavailable", "Reminder could not be scheduled", null)
            }
        }
    }

    private fun allowed(): Boolean {
        if (Build.VERSION.SDK_INT >= 26) {
            notifications.createNotificationChannel(NotificationChannel(
                channel, "Navo AI", NotificationManager.IMPORTANCE_DEFAULT))
            if (notifications.getNotificationChannel(channel)?.importance == NotificationManager.IMPORTANCE_NONE)
                return false
        }
        return notifications.areNotificationsEnabled()
    }

    private fun intent(id: String, at: Long): PendingIntent {
        val action = Intent(context, AiTaskReceiver::class.java).apply {
            this.action = FIRE
            data = Uri.Builder().scheme("navo-task").authority("alarm").appendPath(id).build()
            putExtra("at", at)
        }
        return PendingIntent.getBroadcast(context, 0, action,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    private fun arm(id: String, at: Long) {
        alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, intent(id, at))
    }

    fun schedule(id: String, at: Long, body: String): Boolean {
        require(format.matches(id))
        if (at <= System.currentTimeMillis() || !allowed()) {
            cancel(id)
            return false
        }
        val entry = JSONObject().put("at",at).put("body",body)
        if (!prefs.edit().putString(id,entry.toString()).commit()) return false
        return try { arm(id, at); true } catch (_: RuntimeException) { cancel(id); false }
    }

    fun cancel(id: String) {
        require(format.matches(id))
        prefs.edit().remove(id).commit()
        alarms.cancel(intent(id, 0))
        notifications.cancel(id, 1)
    }

    fun purge(slot: Int) {
        val prefix = "navo.ai.v1.$slot."
        prefs.all.keys.filter { it.startsWith(prefix) && format.matches(it) }.forEach(::cancel)
        if (Build.VERSION.SDK_INT >= 23) {
            context.getSystemService(NotificationManager::class.java).activeNotifications
                .filter { it.id == 1 && it.tag?.startsWith(prefix) == true }
                .forEach { notifications.cancel(it.tag, it.id) }
        }
    }

    private fun restore(rearm: Boolean = true) {
        val now = System.currentTimeMillis()
        for ((id, raw) in prefs.all) {
            if (!format.matches(id)) continue
            runCatching {
                val at = runCatching { JSONObject(raw as String).getLong("at") }.getOrDefault(0)
                when {
                    at <= now - DAY -> cancel(id)
                    at <= now -> receive(Intent(FIRE).apply {
                        data = Uri.Builder().scheme("navo-task").authority("alarm").appendPath(id).build()
                        putExtra("at", at)
                    })
                    rearm -> arm(id, at)
                }
            }.onFailure { prefs.edit().remove(id).apply() }
        }
    }

    @SuppressLint("MissingPermission")
    fun receive(event: Intent) {
        if (event.action != FIRE) {
            if (event.action !in setOf(Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED,
                    Intent.ACTION_TIME_CHANGED, Intent.ACTION_TIMEZONE_CHANGED)) return
            restore()
            return
        }
        val id = event.data?.lastPathSegment?.takeIf(format::matches) ?: return
        val entry = JSONObject(prefs.getString(id,null) ?: return)
        val time = entry.getLong("at")
        if (time != event.getLongExtra("at",0)) return
        if (time <= System.currentTimeMillis() - DAY) { cancel(id); return }
        if (time > System.currentTimeMillis()) { arm(id, time); return }
        if (!prefs.edit().remove(id).commit() || !allowed()) return
        val target = Intent(context, MainActivity::class.java).apply {
            action = "SELECT_NOTIFICATION"
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            // No data URI on MainActivity, to avoid a Telegram link dispatch.
            addCategory("im.navo.app.ai.$id")
            putExtra("payload", "navo-ai-task:$id")
            putExtra("notificationId", 1)
        }
        val tap = PendingIntent.getActivity(context, 0, target,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        notifications.notify(id, 1, NotificationCompat.Builder(context, channel)
            .setSmallIcon(context.applicationInfo.icon)
            .setContentTitle("Navo AI").setContentText(entry.getString("body"))
            .setContentIntent(tap).setAutoCancel(true).setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE).build())
    }

    companion object {
        const val FIRE = "im.navo.app.AI_TASK_DUE"
        private const val DAY = 86_400_000L
    }
}

class AiTaskReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        runCatching { ScheduledTaskAlarms(context.applicationContext).receive(intent) }
    }
}
