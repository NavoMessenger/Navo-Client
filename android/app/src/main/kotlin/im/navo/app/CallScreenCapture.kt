package im.navo.app

import android.app.Activity
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import org.webrtc.CapturerObserver
import org.webrtc.EglBase
import org.webrtc.ScreenCapturerAndroid
import org.webrtc.SurfaceTextureHelper
import org.webrtc.VideoFrame
import org.webrtc.YuvHelper
import java.lang.ref.WeakReference
import java.nio.ByteBuffer
import java.util.concurrent.atomic.AtomicBoolean

/** One system grant per share. The consent Intent is used once and never persisted. */
internal class CallScreenCapture(
    private val context: Context,
    private val worker: (() -> Unit) -> Unit,
    private val eglContext: () -> EglBase.Context,
    private val onPrepared: (Boolean, Throwable?) -> Unit,
    private val onInterrupted: () -> Unit,
) {
    companion object {
        const val WIDTH = 720
        const val HEIGHT = 1280
        const val FPS = 15
        private val main = Handler(Looper.getMainLooper())
        // Main-thread state only. Navo retains the Flutter engine across hosts.
        private var host = WeakReference<Activity>(null)
        private var nextCode = 0x5100
        private var active: CallScreenCapture? = null

        fun attach(activity: Activity) { host = WeakReference(activity) }
        fun detach(activity: Activity) {
            if (host.get() !== activity) return
            host.clear()
            active?.takeIf { it.requesting }?.interrupt()
        }

        fun handleResult(request: Int, result: Int, data: Intent?): Boolean {
            val capture = active ?: return false
            if (!capture.requesting || capture.code != request) return false
            capture.requesting = false
            if (capture.closed.get()) return true
            if (result != Activity.RESULT_OK || data == null) {
                capture.interrupt()
                return true
            }
            capture.grant = data
            runCatching {
                ContextCompat.startForegroundService(capture.context,
                    Intent(capture.context, CallScreenService::class.java).putExtra("request", request))
                main.postDelayed({
                    if (!capture.ready) capture.interrupt(IllegalStateException("No screen frames"))
                }, 8_000)
            }.onFailure { capture.interrupt(it) }
            return true
        }

        fun foregroundReady(request: Int): Boolean {
            val capture = active?.takeIf { it.code == request && !it.closed.get() } ?: return false
            val grant = capture.grant ?: return false
            capture.grant = null
            capture.worker {
                if (!capture.closed.get()) {
                    runCatching { capture.open(grant) }.onFailure { capture.interrupt(it) }
                }
            }
            return true
        }

        fun revoke(request: Int, error: Throwable? = null) {
            active?.takeIf { it.code == request }?.interrupt(error)
        }
    }

    private var code = 0
    private var requesting = false
    private var grant: Intent? = null
    private val closed = AtomicBoolean(false)
    @Volatile var ready = false
        private set
    val available: Boolean get() = ready && !closed.get()
    private val frames = CallScreenFrames()

    fun publish(send: (ByteArray, Long) -> Unit) = frames.publish(send)

    private var helper: SurfaceTextureHelper? = null
    private var capturer: ScreenCapturerAndroid? = null
    private var lastFrameNs = 0L

    @Suppress("DEPRECATION")
    fun prepare() {
        main.post {
            if (closed.get()) return@post
            runCatching {
                val activity = checkNotNull(host.get()) { "No call activity" }
                check(active == null && !activity.isFinishing && !activity.isDestroyed)
                active = this
                if (nextCode > 0x6fff) nextCode = 0x5100
                code = nextCode++
                requesting = true
                val manager = activity.getSystemService(MediaProjectionManager::class.java)
                activity.startActivityForResult(manager.createScreenCaptureIntent(), code)
            }.onFailure { interrupt(it) }
        }
    }

    private fun open(grant: Intent) {
        // WebRTC registers the MediaProjection callback before constructing its
        // one virtual display. Fixed even dimensions match the encoder canvas.
        val texture = checkNotNull(SurfaceTextureHelper.create("CallScreen", eglContext()))
        helper = texture
        val cap = ScreenCapturerAndroid(grant, object : MediaProjection.Callback() {
            override fun onStop() { interrupt() }
        })
        capturer = cap
        val buffer = ByteBuffer.allocateDirect(WIDTH * HEIGHT * 3 / 2)
        cap.initialize(texture, context, object : CapturerObserver {
            override fun onCapturerStarted(success: Boolean) {
                if (!success) interrupt(IllegalStateException("Screen capture failed"))
            }
            override fun onCapturerStopped() { interrupt() }
            override fun onFrameCaptured(frame: VideoFrame) {
                if (closed.get() || frame.timestampNs - lastFrameNs < 1_000_000_000L / FPS) return
                lastFrameNs = frame.timestampNs
                runCatching {
                    val i420 = checkNotNull(frame.buffer.toI420())
                    try {
                        check(i420.width == WIDTH && i420.height == HEIGHT)
                        buffer.clear()
                        YuvHelper.I420Copy(i420.dataY, i420.strideY, i420.dataU, i420.strideU,
                            i420.dataV, i420.strideV, buffer, WIDTH, HEIGHT)
                    } finally {
                        i420.release()
                    }
                    if (closed.get()) return
                    val bytes = ByteArray(buffer.capacity())
                    buffer.rewind()
                    buffer.get(bytes)
                    frames.offer(bytes, frame.timestampNs / 1_000_000L)
                    if (!ready && !closed.get()) {
                        ready = true
                        onPrepared(true, null)
                    }
                }.onFailure { interrupt(it) }
            }
        })
        cap.startCapture(WIDTH, HEIGHT, FPS)
    }

    fun sendFailed() { interrupt(IllegalStateException("Screen frame send failed")) }

    private fun interrupt(error: Throwable? = null) {
        if (!closed.compareAndSet(false, true)) return
        frames.close()
        worker {
            if (ready) onInterrupted() else onPrepared(false, error)
        }
    }

    /** Always called on the media worker, never on the GL callback thread. */
    fun close() {
        val cancelled = closed.compareAndSet(false, true)
        frames.close()
        runCatching { capturer?.stopCapture() }
        runCatching { capturer?.dispose() }
        runCatching { helper?.dispose() }
        capturer = null
        helper = null
        main.post {
            grant = null
            if (active === this) {
                active = null
                context.stopService(Intent(context, CallScreenService::class.java))
            }
        }
        if (cancelled && !ready) onPrepared(false, null)
    }
}

/** Separate from audio so revoking projection cannot end an active call. */
class CallScreenService : Service() {
    private var request = 0
    private val screenOff = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            CallScreenCapture.revoke(request)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null
    override fun onCreate() {
        super.onCreate()
        ContextCompat.registerReceiver(this, screenOff, IntentFilter(Intent.ACTION_SCREEN_OFF),
            ContextCompat.RECEIVER_NOT_EXPORTED)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val token = intent?.getIntExtra("request", 0) ?: 0
        if (intent?.action == "stop") {
            CallScreenCapture.revoke(token)
            if (request == 0 || token == request) stopSelf(startId)
            return START_NOT_STICKY
        }
        request = token
        runCatching {
            val manager = getSystemService(NotificationManager::class.java)
            if (Build.VERSION.SDK_INT >= 26) manager.createNotificationChannel(
                NotificationChannel("call_screen", "Screen sharing", NotificationManager.IMPORTANCE_LOW))
            val stop = PendingIntent.getService(this, token,
                Intent(this, CallScreenService::class.java).setAction("stop").putExtra("request", token),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            val open = PendingIntent.getActivity(this, 0,
                Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            val zh = java.util.Locale.getDefault().language == "zh"
            val notification = NotificationCompat.Builder(this, "call_screen")
                .setSmallIcon(R.mipmap.ic_launcher).setContentTitle("Navo")
                .setContentText(if (zh) "正在共享屏幕" else "Sharing your screen")
                .addAction(0, if (zh) "停止共享" else "Stop sharing", stop)
                .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
                .setContentIntent(open).setOngoing(true).build()
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(7143, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
            } else startForeground(7143, notification)
            if (!CallScreenCapture.foregroundReady(token)) stopSelf(startId)
        }.onFailure {
            CallScreenCapture.revoke(token, it)
            stopSelf(startId)
        }
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        CallScreenCapture.revoke(request)
        stopSelf()
    }

    override fun onDestroy() {
        unregisterReceiver(screenOff)
        CallScreenCapture.revoke(request)
        super.onDestroy()
    }
}
