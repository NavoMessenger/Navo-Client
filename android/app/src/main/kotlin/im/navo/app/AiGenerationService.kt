package im.navo.app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.net.Uri
import android.provider.Settings
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

/** A user-started transfer only. No engine bootstrap, chat text or credentials. */
class AiGenerationService : Service() {
    companion object {
        private const val channelId = "navo_ai_generation"
        private const val notificationId = 0x41a170
        private const val stopAction = "im.navo.app.ai.STOP"
        private var bridge: MethodChannel? = null
        private var token: String? = null
        private var ids = emptyList<String>()
        private var working = ""
        private var stopLabel = ""
        private var unavailable = false
        private var showOverlay = false
        private var hostVisible = true
        private var current: AiGenerationService? = null

        fun setHostVisible(visible: Boolean) {
            hostVisible = visible
            current?.updateOverlay()
        }

        private fun overlaysAllowed(context: Context) =
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && Settings.canDrawOverlays(context)

        fun configure(context: Context, channel: MethodChannel) {
            bridge = channel
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "openSettings" -> {
                        if (call.arguments == "overlay" && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            runCatching {
                                context.startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                                    Uri.parse("package:" + context.packageName)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                            }
                        }
                        result.success(null)
                    }
                    "takePendingConversation" -> result.success(null)
                    "sync", "getStatus" -> {
                        if (call.method == "sync") {
                            val next = call.argument<List<String>>("ids").orEmpty()
                            val enabled = call.argument<Boolean>("enabled") == true
                            showOverlay = enabled && call.argument<Boolean>("overlay") == true
                            ids = if (enabled) next else emptyList()
                            if (ids.isEmpty()) {
                                unavailable = false
                                if (token != null) stop(context)
                            } else if (token == null && !unavailable) {
                                token = UUID.randomUUID().toString()
                                working = call.argument<String>("working") ?: "Navo AI"
                                stopLabel = call.argument<String>("stop") ?: "Stop"
                                try {
                                    ContextCompat.startForegroundService(
                                        context, Intent(context, AiGenerationService::class.java)
                                    )
                                } catch (_: RuntimeException) {
                                    token = null
                                    unavailable = true
                                }
                            }
                        }
                        current?.updateOverlay()
                        result.success(mapOf(
                            "overlaySupported" to (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O),
                            "overlayAuthorized" to overlaysAllowed(context),
                            "notificationsAuthorized" to NotificationManagerCompat.from(context).areNotificationsEnabled(),
                            "serviceActive" to (token != null),
                            "unavailable" to unavailable
                        ))
                    }
                    else -> result.notImplemented()
                }
            }
        }

        private fun stop(context: Context) {
            token = null
            current?.overlay?.hide()
            ids = emptyList()
            context.stopService(Intent(context, AiGenerationService::class.java))
        }
    }

    private val overlay by lazy { AiTaskOverlay(this) }
    private fun updateOverlay() {
        if (owner != null && token == owner && showOverlay && !hostVisible &&
            ids.isNotEmpty() && overlaysAllowed(this)) overlay.show(working)
        else overlay.hide()
    }

    private val handler = Handler(Looper.getMainLooper())
    private var owner: String? = null
    private fun interrupt(reason: String) {
        if (owner == null || owner != token) return
        val snapshot = ids
        stop(this)
        bridge?.invokeMethod("interrupted", mapOf("ids" to snapshot, "reason" to reason))
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == stopAction) {
            if (intent.getStringExtra("owner") == token) interrupt("user_stopped")
            if (token == null) stopSelfResult(startId)
            return START_NOT_STICKY
        }
        owner = token
        if (owner == null) {
            stopSelfResult(startId)
            return START_NOT_STICKY
        }
        try {
            if (Build.VERSION.SDK_INT >= 26) {
                getSystemService(NotificationManager::class.java).createNotificationChannel(
                    NotificationChannel(channelId, "Navo AI", NotificationManager.IMPORTANCE_LOW)
                )
            }
            val cancel = Intent(this, AiGenerationService::class.java)
                .setAction(stopAction).putExtra("owner", owner)
            val action = PendingIntent.getService(
                this, notificationId, cancel, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_CANCEL_CURRENT
            )
            val builder = NotificationCompat.Builder(this, channelId)
                .setSmallIcon(R.mipmap.ic_launcher).setContentTitle("Navo AI")
                .setContentText(working).setOngoing(true).setOnlyAlertOnce(true)
                .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                .addAction(android.R.drawable.ic_menu_close_clear_cancel, stopLabel, action)
            packageManager.getLaunchIntentForPackage(packageName)?.let { launch ->
                builder.setContentIntent(PendingIntent.getActivity(
                    this, notificationId, launch, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
                ))
            }
            startForeground(notificationId, builder.build())
            current = this
            updateOverlay()
            handler.removeCallbacksAndMessages(null)
            handler.postDelayed({ interrupt("generation_timeout") }, 10 * 60 * 1000L)
        } catch (_: RuntimeException) {
            unavailable = true
            stop(this)
        }
        return START_NOT_STICKY
    }

    override fun onTimeout(startId: Int, fgsType: Int) = interrupt("system_timeout")
    override fun onTaskRemoved(rootIntent: Intent?) = interrupt("task_removed")
    override fun onBind(intent: Intent?): IBinder? = null
    override fun onDestroy() {
        if (current === this) current = null
        overlay.hide()
        handler.removeCallbacksAndMessages(null)
        if (token == owner) token = null
        super.onDestroy()
    }
}
