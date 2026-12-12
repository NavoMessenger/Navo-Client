package im.navo.app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat

/** Keeps joined audio alive. A listener uses playback only, with no mic grant. */
class GroupCallAudioService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) manager.createNotificationChannel(
            NotificationChannel("group_calls", "Video chats", NotificationManager.IMPORTANCE_LOW))
        val open = PendingIntent.getActivity(this, 0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val notification = NotificationCompat.Builder(this, "group_calls")
            .setSmallIcon(R.mipmap.ic_launcher).setContentTitle("Navo")
            .setContentText(if (resources.configuration.locales[0].language == "zh") "视频聊天正在进行" else "Video chat in progress")
            .setContentIntent(open).setOngoing(true).setCategory(NotificationCompat.CATEGORY_CALL).build()
        if (Build.VERSION.SDK_INT >= 29) startForeground(7142, notification,
            ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK or
                if (Build.VERSION.SDK_INT >= 30 && intent?.getBooleanExtra("microphone", false) == true) ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE else 0)
        else startForeground(7142, notification)
        return START_NOT_STICKY
    }
    companion object {
        fun start(context: Context, microphone: Boolean) {
            ContextCompat.startForegroundService(context, Intent(context, GroupCallAudioService::class.java).putExtra("microphone", microphone))
        }
        fun stop(context: Context) { context.stopService(Intent(context, GroupCallAudioService::class.java)) }
    }
}
