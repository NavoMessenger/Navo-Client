package im.navo.app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.IBinder
import java.util.Locale
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.MethodChannel

class DownloadForegroundService : Service() {
    private fun localized(english: String, simplifiedChinese: String): String =
        if (Locale.getDefault().language == "zh") simplifiedChinese else english

    companion object {
        private const val CHANNEL_ID = "explicit_downloads"
        private const val NOTIFICATION_ID = 71020
        private const val ACTION_UPDATE = "im.navo.app.download.UPDATE"
        private const val ACTION_STOP = "im.navo.app.download.STOP"
        private const val ACTION_PAUSE = "im.navo.app.download.PAUSE"
        private const val ACTION_CANCEL = "im.navo.app.download.CANCEL"
        var commandChannel: MethodChannel? = null

        fun startOrUpdate(context: Context, values: Map<*, *>) {
            val intent = Intent(context, DownloadForegroundService::class.java).apply {
                action = ACTION_UPDATE
                putExtra("activeCount", (values["activeCount"] as? Number)?.toInt() ?: 0)
                putExtra("pausedCount", (values["pausedCount"] as? Number)?.toInt() ?: 0)
                putExtra("downloaded", (values["downloaded"] as? Number)?.toLong() ?: 0L)
                putExtra("total", (values["total"] as? Number)?.toLong() ?: 0L)
            }
            ContextCompat.startForegroundService(context, intent)
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, DownloadForegroundService::class.java))
        }
    }

    override fun onCreate() {
        super.onCreate()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID,
                    localized("File downloads", "文件下载"),
                    NotificationManager.IMPORTANCE_LOW,
                ).apply {
                    description = localized(
                        "Progress for files explicitly downloaded in Navo",
                        "Navo 显式下载任务进度",
                    )
                    setShowBadge(false)
                },
            )
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }
        if (intent?.action == ACTION_PAUSE) {
            commandChannel?.invokeMethod("pauseAll", null)
        }
        if (intent?.action == ACTION_CANCEL) {
            commandChannel?.invokeMethod("cancelAll", null)
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }
        val active = intent?.getIntExtra("activeCount", 0) ?: 0
        val paused = intent?.getIntExtra("pausedCount", 0) ?: 0
        val downloaded = intent?.getLongExtra("downloaded", 0L) ?: 0L
        val total = intent?.getLongExtra("total", 0L) ?: 0L
        val openIntent = packageManager.getLaunchIntentForPackage(packageName)
            ?: Intent(this, MainActivity::class.java)
        val pending = PendingIntent.getActivity(
            this,
            0,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val title = if (paused > 0 && active == 0) {
            localized("Downloads paused", "下载已暂停")
        } else {
            localized("Downloading files", "正在下载文件")
        }
        val text = when {
            total > 0 -> if (Locale.getDefault().language == "zh") {
                "$active 个任务 · ${downloaded * 100 / total}%"
            } else "$active active · ${downloaded * 100 / total}%"
            active > 0 -> if (Locale.getDefault().language == "zh") "$active 个任务" else "$active active"
            else -> if (Locale.getDefault().language == "zh") "$paused 个已暂停" else "$paused paused"
        }
        val builder = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(text)
            .setOnlyAlertOnce(true)
            .setOngoing(active > 0)
            .setContentIntent(pending)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .addAction(
                0,
                localized("Pause", "暂停全部"),
                PendingIntent.getService(
                    this,
                    1,
                    Intent(this, DownloadForegroundService::class.java).apply {
                        action = ACTION_PAUSE
                    },
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                ),
            )
            .addAction(
                0,
                localized("Cancel", "取消全部"),
                PendingIntent.getService(
                    this,
                    2,
                    Intent(this, DownloadForegroundService::class.java).apply {
                        action = ACTION_CANCEL
                    },
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                ),
            )
        if (total > 0) {
            builder.setProgress(100, (downloaded * 100 / total).toInt().coerceIn(0, 100), false)
        } else {
            builder.setProgress(0, 0, true)
        }
        startForeground(NOTIFICATION_ID, builder.build())
        return START_NOT_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
