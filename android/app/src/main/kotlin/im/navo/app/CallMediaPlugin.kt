package im.navo.app

import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioDeviceInfo
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaDataSource
import android.media.MediaPlayer
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import io.github.pytgcalls.NTgCalls
import io.github.pytgcalls.media.AudioDescription
import io.github.pytgcalls.media.Frame
import io.github.pytgcalls.media.FrameData
import io.github.pytgcalls.media.MediaDescription
import io.github.pytgcalls.media.MediaSource
import io.github.pytgcalls.media.StreamDevice
import io.github.pytgcalls.media.SsrcGroup
import io.github.pytgcalls.media.MediaSegmentStatus
import org.json.JSONObject
import io.github.pytgcalls.media.StreamMode
import io.github.pytgcalls.media.StreamStatus
import io.github.pytgcalls.media.VideoDescription
import io.github.pytgcalls.p2p.RTCServer
import org.webrtc.ContextUtils
import org.webrtc.EglBase
import org.webrtc.JavaI420Buffer
import org.webrtc.TextureViewRenderer
import org.webrtc.VideoFrame
import java.nio.ByteBuffer
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.Callable
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.ExecutionException
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

private fun checkedI420ByteCount(width: Int, height: Int, available: Int): Int? {
    val maxDimension = 8_192
    val maxBytes = maxDimension.toLong() * maxDimension.toLong() * 3L / 2L
    if (
        width <= 0 || height <= 0 ||
        width > maxDimension || height > maxDimension ||
        (width and 1) != 0 || (height and 1) != 0 ||
        available <= 0
    ) {
        return null
    }
    val pixels = width.toLong() * height.toLong()
    val required = pixels + pixels / 2L
    if (
        required <= 0L || required > maxBytes ||
        required > Int.MAX_VALUE.toLong() || required > available.toLong()
    ) {
        return null
    }
    return required.toInt()
}

private class NativeCallTimeoutException(operation: String) :
    RuntimeException("ntgcalls $operation timed out")

/** One call's bounded outgoing-video mailbox: one native send plus one latest frame. */
private class VideoSendSession(
    private val instance: NTgCalls,
    private val chatId: Long,
    val generation: Long,
    enabled: Boolean,
    private val device: StreamDevice = StreamDevice.CAMERA,
    private val onFailure: (() -> Unit)? = null,
) {
    data class Counters(
        val generation: Long,
        val inFlight: Long,
        val pending: Long,
        val pendingBytes: Long,
        val droppedFrames: Long,
    )

    private data class OutgoingFrame(
        val bytes: ByteArray,
        val width: Int,
        val height: Int,
        val rotation: Int,
        val timestampMs: Long,
        val generation: Long,
    )

    private val lock = ReentrantLock()
    private val drainedCondition = lock.newCondition()
    private val executor = Executors.newSingleThreadExecutor { task ->
        Thread(task, "CallVideoSend-$generation").apply { isDaemon = true }
    }
    private var active = true
    private var accepting = enabled
    private var inFlight = false
    private var pending: OutgoingFrame? = null
    private var replacedFrames = 0L

    fun setAccepting(value: Boolean) {
        lock.withLock {
            accepting = active && value
            if (!accepting) pending = null
        }
    }

    fun enqueue(bytes: ByteArray, width: Int, height: Int, rotation: Int, timestampMs: Long) {
        val required = checkedI420ByteCount(width, height, bytes.size) ?: return
        val owned = if (required == bytes.size) bytes else bytes.copyOf(required)
        val frame = OutgoingFrame(owned, width, height, rotation, timestampMs, generation)
        var start = false
        lock.withLock {
            if (!active || !accepting) return
            if (inFlight) {
                if (pending != null) replacedFrames += 1
                pending = frame
                return
            }
            inFlight = true
            start = true
        }
        if (start) dispatch(frame)
    }

    private fun dispatch(frame: OutgoingFrame) {
        try {
            executor.execute {
                val shouldSend = lock.withLock {
                    active && accepting && frame.generation == generation
                }
                try {
                    if (shouldSend) {
                        instance.sendExternalFrame(
                            chatId,
                            device,
                            frame.bytes,
                            FrameData(
                                frame.timestampMs,
                                frame.width,
                                frame.height,
                                frame.rotation,
                            ),
                        )
                    }
                } catch (error: Throwable) {
                    android.util.Log.w("CallMediaVid", "sendExternalFrame failed", error)
                    if (onFailure != null) {
                        setAccepting(false)
                        onFailure.invoke()
                    }
                } finally {
                    completeOne()
                }
            }
        } catch (_: RejectedExecutionException) {
            completeOne()
        }
    }

    private fun completeOne() {
        var next: OutgoingFrame? = null
        lock.withLock {
            if (active && accepting) {
                next = pending
                pending = null
            }
            if (next == null) {
                pending = null
                inFlight = false
                drainedCondition.signalAll()
            }
        }
        next?.let(::dispatch)
    }

    fun deactivateAndDrain(timeoutMs: Long): Boolean {
        val deadline = System.nanoTime() + timeoutMs * 1_000_000L
        var drained: Boolean
        lock.withLock {
            active = false
            accepting = false
            pending = null
            while (inFlight) {
                val remaining = deadline - System.nanoTime()
                if (remaining <= 0L) break
                try {
                    drainedCondition.awaitNanos(remaining)
                } catch (_: InterruptedException) {
                    Thread.currentThread().interrupt()
                    break
                }
            }
            drained = !inFlight
        }
        // The current task may still finish after a bounded timeout, but no new
        // task can be submitted once active=false.
        executor.shutdown()
        return drained
    }

    fun counters(): Counters = lock.withLock {
        Counters(
            generation = generation,
            inFlight = if (inFlight) 1L else 0L,
            pending = if (pending != null) 1L else 0L,
            pendingBytes = pending?.bytes?.size?.toLong() ?: 0L,
            droppedFrames = replacedFrames,
        )
    }
}

/**
 * Bridges the Dart `CallMediaEngine` to ntgcalls' 1:1 P2P API.
 *
 * Flutter (TgcallsMediaEngine) sends the TDLib `callStateReady` payload over the
 * `navo/call_media` MethodChannel; we drive ntgcalls with it:
 *   createP2PCall → setStreamSources(mic[/camera]) → skipExchange(key) → connectP2P
 * (TDLib already performed the DH key exchange, so we `skipExchange`.)
 *
 * The WebRTC handshake for v3/v4 calls runs over a signaling channel carried by
 * TDLib: ntgcalls emits bytes via the SignalingDataCallback → we forward them to
 * Dart over the `events` EventChannel → Dart relays via TDLib sendCallSignalingData;
 * inbound TDLib updateNewCallSignalingData arrives back as `receiveSignaling` →
 * ntgcalls.sendSignalingData. Without this loop the call never leaves "connecting".
 *
 * Video: the capture side adds the front camera (DEVICE) so the peer sees us; the
 * playback side adds an EXTERNAL camera so ntgcalls delivers decoded remote frames
 * to our `FrameCallback`, which we wrap as WebRTC `VideoFrame`s and push into the
 * `TextureViewRenderer`s embedded by the Flutter PlatformView (see VideoView.kt).
 */
class CallMediaPlugin(
    private val context: Context,
    messenger: BinaryMessenger,
    private val groupMode: Boolean = false,
) {
    private val methods = MethodChannel(messenger, if (groupMode) "navo/group_call_media" else "navo/call_media")
    private val events = EventChannel(messenger, if (groupMode) "navo/group_call_media/events" else "navo/call_media/events")
    private val main = Handler(Looper.getMainLooper())
    // A stuck native call must not turn MethodChannel traffic into an unbounded
    // queue.  The orchestration worker is bounded, while JNI runs on a separate
    // daemon and is observed through a finite deadline.
    private fun mediaExecutor(name: String) = ThreadPoolExecutor(
        1, 1, 30L, TimeUnit.SECONDS, ArrayBlockingQueue<Runnable>(16),
        { task -> Thread(task, name).apply { isDaemon = true } },
        ThreadPoolExecutor.AbortPolicy(),
    ).apply { allowCoreThreadTimeOut(true) }

    private val worker = mediaExecutor("CallMediaWorker")
    private val nativeExecutor = mediaExecutor("CallMediaNative")
    private external fun releaseNative(instance: NTgCalls)
    private external fun initPresentationNative(instance: NTgCalls, id: Long): String
    private external fun stopPresentationNative(instance: NTgCalls, id: Long)
    private val audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager

    @Volatile
    private var nativeOperationFailed = false

    private var ntg: NTgCalls? = null
    private var chatId: Long = 0L
    private var eventSink: EventChannel.EventSink? = null
    private var prevAudioMode: Int? = null
    private var ringtone: MediaPlayer? = null

    // Shared GL context + the role-keyed renderers the PlatformView registers.
    // Remote frames from ntgcalls are routed to renderers["remote"].
    private var egl: EglBase? = null
    @Volatile
    private var groupSession = 0L
    private var groupMicEnabled = false
    private val groupEndpoints = ConcurrentHashMap<Long, String>()
    private val groupFrames = ConcurrentHashMap<String, RemoteFrameCopy>()
    private val groupDimensions = ConcurrentHashMap<String, Pair<Int, Int>>()
    private val renderers = ConcurrentHashMap<String, TextureViewRenderer>()

    // We capture our own camera (CameraCapture) and feed ntgcalls an EXTERNAL stream,
    // because ntgcalls' DEVICE capture never surfaces frames for a local preview.
    private var camera: CameraCapture? = null
    private var screen: CallScreenCapture? = null
    private var screenSender: VideoSendSession? = null
    private var presentationCreated = false

    @Volatile
    private var directSession = 0L
    private var directMicEnabled = false
    @Volatile
    private var sessionGeneration = 0L
    @Volatile
    private var videoSendSession: VideoSendSession? = null

    // Android renderers live on the main looper. Keep only one posted frame and
    // one latest replacement so a stalled UI cannot retain an unbounded I420 queue.
    private val previewLock = Any()
    private val unmountedFrames = ConcurrentHashMap<String, Pair<Long, RemoteFrameCopy>>()
    private var remoteSources = DirectVideoSources()
    private var remoteSourceEpoch = 0L
    private var pendingRemoteFrame: RemoteFrameCopy? = null
    private var remoteDrainGeneration = 0L
    private var pendingLocalFrame: LocalPreviewFrame? = null
    private var localDrainGeneration = 0L

    @Volatile
    private var sawRemoteFrame = false

    // Which physical camera the CAPTURE stream uses. Flipped by switchCamera().
    @Volatile
    private var useFrontCamera = true

    companion object {
        // ntgcalls' Android device metadata is synthetic JSON; only is_microphone
        // is read (it must match the stream direction).
        private const val MIC_META = "{\"is_microphone\":true}"
        private const val SPK_META = "{\"is_microphone\":false}"

        // ntgcalls reads org.webrtc.ApplicationContextProvider →
        // ContextUtils.getApplicationContext(); without this, camera enumeration
        // SIGABRTs. Initialize exactly once before any getMediaDevices()/camera use.
        @Volatile
        private var webrtcContextReady = false

        @Synchronized
        private fun ensureWebRtcContext(context: Context) {
            if (webrtcContextReady) return
            ContextUtils.initialize(context.applicationContext)
            webrtcContextReady = true
        }
    }

    private fun executeWorker(result: MethodChannel.Result?, task: () -> Unit) {
        try {
            worker.execute(task)
        } catch (_: RejectedExecutionException) {
            main.post {
                result?.error(
                    "call_media_busy",
                    "call media worker is busy; retry after the current operation",
                    null,
                )
            }
        }
    }

    private fun <T> nativeCall(
        operation: String,
        timeoutMs: Long = 8_000L,
        action: () -> T,
    ): T {
        if (nativeOperationFailed) {
            throw IllegalStateException(
                "ntgcalls is unavailable after a native timeout; restart the app",
            )
        }
        val future = try {
            nativeExecutor.submit(Callable(action))
        } catch (_: RejectedExecutionException) {
            nativeOperationFailed = true
            throw IllegalStateException("ntgcalls native executor is unavailable")
        }
        return try {
            future.get(timeoutMs, TimeUnit.MILLISECONDS)
        } catch (error: ExecutionException) {
            throw (error.cause ?: error)
        } catch (_: TimeoutException) {
            // JNI may ignore interruption.  Never submit another operation to
            // the same executor/handle: the timed-out task retains every Java
            // object it touches, so there is no callback-after-free.
            nativeOperationFailed = true
            future.cancel(true)
            nativeExecutor.shutdownNow()
            throw NativeCallTimeoutException(operation)
        }
    }

    private fun invalidateMediaSession() {
        sessionGeneration += 1L
        clearPreviewMailboxes()
        directMicEnabled = false
        groupMicEnabled = false
        if (groupMode) {
            synchronized(groupFrames) { groupFrames.clear() }
            groupEndpoints.clear()
            groupDimensions.clear()
        }
    }

    private fun quarantineNativeSession() {
        detachScreen()
        presentationCreated = false
        GroupCallAudioService.stop(context)
        runCatching { camera?.stop() }
        camera = null
        val staleSession = videoSendSession
        videoSendSession = null
        invalidateMediaSession()
        staleSession?.deactivateAndDrain(1_200L)
        ntg = null
        chatId = 0L
        endAudioSession()
    }

    private fun handleOperationFailure(error: Throwable) {
        if (error is NativeCallTimeoutException) {
            quarantineNativeSession()
        }
    }

    init {
        events.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(args: Any?, sink: EventChannel.EventSink?) {
                eventSink = sink
            }

            override fun onCancel(args: Any?) {
                eventSink = null
            }
        })
        // libntgcalls.so (~20MB WebRTC) loads lazily on the first call, when the
        // NTgCalls instance is constructed — no startup cost for non-callers.
        methods.setMethodCallHandler { call, result ->
            if (call.method == "getPerformanceCounters") {
                result.success(performanceCounters())
                return@setMethodCallHandler
            }
            if (call.method == "getProtocol") {
                executeWorker(result) {
                    runCatching {
                        val p = nativeCall("getProtocol") { NTgCalls.getProtocol() }
                        android.util.Log.i(
                            "CallMedia",
                            "ntgcalls protocol min=${p.minLayer} max=${p.maxLayer} versions=${p.libraryVersions}",
                        )
                        mapOf(
                            "min" to p.minLayer,
                            "max" to p.maxLayer,
                            "versions" to p.libraryVersions,
                        )
                    }.onSuccess { v -> main.post { result.success(v) } }
                        .onFailure { e -> main.post { result.error("call_media", e.message, null) } }
                }
                return@setMethodCallHandler
            }
            if (groupMode) { handleGroup(call.method, call.arguments, result); return@setMethodCallHandler }
            when (call.method) {
                "start" -> executeWorker(result) { runCatching { start(call.argument("config")!!) }
                    .onSuccess { reply(result, null) }
                    .onFailure {
                        val startError = it
                        if (it is NativeCallTimeoutException) {
                            quarantineNativeSession()
                        } else {
                            runCatching { stop() }
                        }
                        reply(result, startError)
                    } }
                "stop" -> executeWorker(result) { runCatching { stop() }
                    .onSuccess { reply(result, null) }.onFailure {
                        handleOperationFailure(it)
                        reply(result, it)
                    } }
                "setMuted" -> executeWorker(result) { runCatching { setMuted(call.arguments as Boolean) }
                    .onSuccess { reply(result, null) }.onFailure {
                        handleOperationFailure(it)
                        reply(result, it)
                    } }
                "setSpeaker" -> main.post {
                    setSpeaker(call.arguments as Boolean)
                    result.success(null)
                }
                "startRingtone" -> runCatching {
                    startRingtone(
                        requireNotNull(call.argument<ByteArray>("audio")),
                        call.argument<Boolean>("incoming") == true,
                    )
                }.onSuccess { result.success(null) }
                    .onFailure { result.error("call_ringtone", it.message, null) }
                "stopRingtone" -> { stopRingtone(); result.success(null) }
                "setVideoEnabled" -> executeWorker(result) {
                    runCatching {
                        @Suppress("UNCHECKED_CAST")
                        val args = call.arguments as Map<String, Any?>
                        (args["front"] as? Boolean)?.let { useFrontCamera = it }
                        setVideoEnabled(args["enabled"] as Boolean)
                    }.onSuccess { reply(result, null) }.onFailure {
                        handleOperationFailure(it)
                        reply(result, it)
                    } }
                "prepareScreenShare", "startScreenShare", "stopScreenShare" -> executeWorker(result) {
                    try {
                        if (call.method != "stopScreenShare") {
                            check(call.argument<Number>("session")?.toLong() == directSession)
                        }
                        when (call.method) {
                            "prepareScreenShare" -> {
                                prepareScreen(result)
                                return@executeWorker
                            }
                            "startScreenShare" -> publishScreen()
                            else -> stopScreen()
                        }
                        reply(result, null)
                    } catch (error: Throwable) {
                        handleOperationFailure(error)
                        reply(result, error)
                    }
                }
                "switchCamera" -> executeWorker(result) {
                    runCatching { switchCamera() }
                        .onSuccess { reply(result, null) }.onFailure { reply(result, it) } }
                "receiveSignaling" -> executeWorker(result) {
                    runCatching {
                        val data = call.arguments as ByteArray
                        val instance = ntg
                        val activeChatId = chatId
                        if (instance != null) {
                            nativeCall("receiveSignaling") {
                                instance.sendSignalingData(activeChatId, data)
                            }
                        }
                    }.onSuccess { reply(result, null) }.onFailure {
                        handleOperationFailure(it)
                        reply(result, it)
                    } }
                else -> result.notImplemented()
            }
        }
    }

    fun dispose() {
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
        stopRingtone()
        // Engine detach must not return while ntgcalls still owns JNI/native
        // worker state. Returning early lets process/engine teardown race the
        // asynchronous stop task just like the desktop C++ static-exit crash.
        val stopped = CountDownLatch(1)
        try {
            worker.execute {
                try {
                    runCatching { stop() }
                    nativeExecutor.shutdownNow()
                } finally {
                    stopped.countDown()
                }
            }
        } catch (_: RejectedExecutionException) {
            nativeExecutor.shutdownNow()
            stopped.countDown()
        }
        worker.shutdown()
        var stoppedInTime = false
        try {
            stoppedInTime = stopped.await(8, TimeUnit.SECONDS)
            worker.awaitTermination(1, TimeUnit.SECONDS)
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
        }
        if (!stoppedInTime) {
            // A JNI call still owns this plugin. Keep its EGL/renderer objects
            // quarantined with that task instead of freeing them underneath
            // late native callbacks.
            android.util.Log.e("CallMedia", "engine detach timed out; native media quarantined")
            return
        }
        // cleanUpFlutterEngine runs on the main looper; release renderers/EGL
        // synchronously before the Flutter texture registry disappears.
        runCatching { egl?.release() }
        egl = null
        renderers.clear()
    }

    private fun reply(result: MethodChannel.Result, error: Throwable?) {
        main.post {
            if (error == null) result.success(null)
            else result.error("call_media", error.message, null)
        }
    }


    private fun removeGroupEndpoint(endpoint: String) {
        groupEndpoints.entries.removeIf { it.value == endpoint }
        groupFrames.remove(endpoint)
        groupDimensions.remove(endpoint)
        unmountedFrames.remove(endpoint)
    }

    private fun handleGroup(method: String, arguments: Any?, result: MethodChannel.Result) {
        if (method == "isAvailable") { result.success(!nativeOperationFailed); return }
        @Suppress("UNCHECKED_CAST")
        val args = arguments as? Map<String, Any?> ?: emptyMap()
        executeWorker(result) {
            try {
                if (method != "create" && (args["session"] as? Number)?.toLong() != groupSession) throw IllegalStateException("stale group session")
                val instance = ntg
                when (method) {
                    "create" -> {
                        stop()
                        groupSession = (args["session"] as Number).toLong()
                        chatId = groupSession
                        sessionGeneration++
                        val epoch = sessionGeneration
                        val groupDrain = java.util.concurrent.atomic.AtomicBoolean(false)
                        val engine = nativeCall("groupInit") { NTgCalls() }
                        ntg = engine
                        videoSendSession = VideoSendSession(engine, chatId, epoch, false)
                        nativeCall("groupCallbacks") {
                            engine.setConnectionChangeCallback { _, info ->
                                if (epoch == sessionGeneration) emit(mapOf("type" to
                                    (if (info.kind.name == "PRESENTATION") "presentationState" else "state"),
                                    "state" to info.state.name.lowercase()))
                            }
                            engine.setRequestBroadcastTimestampCallback { _ ->
                                if (epoch == sessionGeneration) emit(mapOf("type" to "broadcastTime"))
                            }
                            engine.setRequestBroadcastPartCallback { _, request ->
                                if (epoch == sessionGeneration) emit(mapOf("type" to "broadcastPart",
                                    "segmentId" to request.segmentId, "partId" to request.partId,
                                    "timestamp" to request.timestamp, "channelId" to request.channelId,
                                    "quality" to when (request.quality.name) { "THUMBNAIL" -> 1; "LOW", "MEDIUM" -> 2; else -> 3 },
                                    "qualityUpdate" to request.qualityUpdate))
                            }
                            engine.setFrameCallback { _, mode, device, frames ->
                                if (epoch != sessionGeneration || mode != StreamMode.PLAYBACK ||
                                    (device != StreamDevice.CAMERA && device != StreamDevice.SCREEN)) return@setFrameCallback
                                for (frame in frames) {
                                    val copy = copyRemoteFrame(frame) ?: continue
                                    val endpoint = groupEndpoints[frame.ssrc] ?: "unified"
                                    synchronized(groupFrames) {
                                        if (epoch != sessionGeneration) return@setFrameCallback
                                        groupFrames[endpoint] = copy
                                    }
                                }
                                if (groupDrain.compareAndSet(false, true)) main.post {
                                    // A frame arriving during this drain must schedule the next one.
                                    groupDrain.set(false)
                                    if (epoch == sessionGeneration) {
                                        for (entry in groupFrames.entries.toList()) {
                                            val copy = groupFrames.remove(entry.key) ?: continue
                                            renderOrRetain(entry.key, copy, epoch)
                                            val rotated = copy.rotation == 90 || copy.rotation == 270
                                            val width = if (rotated) copy.height else copy.width
                                            val height = if (rotated) copy.width else copy.height
                                            val dimensions = width to height
                                            if (epoch != sessionGeneration) return@post
                                            if (groupDimensions.put(entry.key, dimensions) != dimensions)
                                                emit(mapOf("type" to "videoSize", "endpoint" to entry.key, "width" to width, "height" to height))
                                        }
                                    }
                                }
                            }
                        }
                        val payload = nativeCall("createGroupCall") { engine.createCall(chatId) }
                        val speaker = AudioDescription(MediaSource.DEVICE, SPK_META, true, 48000, 2)
                        val video = VideoDescription(MediaSource.EXTERNAL, "", false, 0, 0, 0)
                        nativeCall("groupPlayback") { engine.setStreamSources(chatId, StreamMode.PLAYBACK, MediaDescription(speaker, null, video, video)) }
                        beginAudioSession()
                        GroupCallAudioService.start(context, false)
                        main.post { result.success(mapOf("payload" to payload, "audio_source_id" to JSONObject(payload).getInt("ssrc"))) }
                        return@executeWorker
                    }
                    "stop" -> stop()
                    "connect", "connectPresentation" -> nativeCall(method) { instance!!.connect(chatId, args["payload"] as String, method == "connectPresentation") }
                    "prepareScreenShare" -> {
                        prepareScreen(result)
                        return@executeWorker
                    }
                    "initPresentation" -> {
                        check(screen?.available == true && !presentationCreated)
                        val payload = nativeCall(method) { initPresentationNative(instance!!, chatId) }
                        presentationCreated = true
                        val source = JSONObject(payload).getInt("ssrc")
                        main.post { result.success(mapOf("payload" to payload, "audio_source_id" to source)) }
                        return@executeWorker
                    }
                    "addVideo" -> {
                        val endpoint = args["endpoint"] as String
                        val groups = (args["source_groups"] as List<*>).map { raw ->
                            val group = raw as Map<*, *>
                            val ids = (group["source_ids"] as List<*>).map { (it as Number).toInt() }
                            ids.forEach { groupEndpoints[it.toLong() and 0xffffffffL] = endpoint }
                            SsrcGroup(group["semantics"] as String, ids)
                        }
                        val rawGroups = args["source_groups"] as List<*>
                        val sim = rawGroups.map { it as Map<*, *> }.firstOrNull { it["semantics"] == "SIM" }
                        val mainSource = if (rawGroups.size > 1 && sim != null) ((sim["source_ids"] as List<*>).first() as Number).toLong() and 0xffffffffL else 0L
                        groupEndpoints[mainSource] = endpoint
                        try {
                            nativeCall(method) { instance!!.addIncomingVideo(chatId, endpoint, groups) }
                        } catch (failure: Throwable) {
                            removeGroupEndpoint(endpoint)
                            throw failure
                        }
                    }
                    "removeVideo" -> {
                        val endpoint = args["endpoint"] as String
                        nativeCall(method) { instance!!.removeIncomingVideo(chatId, endpoint) }
                        removeGroupEndpoint(endpoint)
                    }
                    "broadcastTime" -> nativeCall(method) { instance!!.sendBroadcastTimestamp(chatId, (args["timestamp"] as Number).toLong()) }
                    "broadcastPart" -> nativeCall(method) { instance!!.sendBroadcastPart(chatId,
                        (args["segmentId"] as Number).toLong(), (args["partId"] as Number).toInt(),
                        MediaSegmentStatus.values()[(args["status"] as Number).toInt()], args["qualityUpdate"] as? Boolean ?: false, args["data"] as? ByteArray ?: byteArrayOf()) }
                    "setMuted" -> {
                        val muted = args["muted"] as Boolean
                        groupMicEnabled = !muted
                        if (!muted) nativeCall("groupCapture") { instance!!.setStreamSources(chatId, StreamMode.CAPTURE, captureMedia(camera != null)) }
                        setMuted(muted)
                        GroupCallAudioService.start(context, !muted)
                    }
                    "setVideoEnabled" -> setVideoEnabled(args["enabled"] as Boolean)
                    "pauseVideo" -> setVideoEnabled(!(args["paused"] as Boolean))
                    "switchCamera" -> switchCamera()
                    "setSpeaker" -> setSpeaker(args["enabled"] as Boolean)
                    "listScreenSources" -> { main.post { result.success(emptyList<Any>()) }; return@executeWorker }
                    "startScreenShare" -> publishScreen()
                    "stopScreenShare" -> stopScreen()
                    else -> { main.post { result.notImplemented() }; return@executeWorker }
                }
                reply(result, null)
            } catch (error: Throwable) {
                handleOperationFailure(error)
                reply(result, error)
            }
        }
    }

    private fun emit(event: Map<String, Any?>) {
        val scoped = if (groupMode) event + ("session" to groupSession) + (if (event["role"] != null) mapOf("endpoint" to event["role"]) else emptyMap()) else event + ("session" to directSession)
        main.post { eventSink?.success(scoped) }
    }

    private fun performanceCounters(): Map<String, Long> {
        val snapshot = videoSendSession?.counters()
        return mapOf(
            "call_generation" to (snapshot?.generation ?: sessionGeneration),
            "call_video_in_flight" to (snapshot?.inFlight ?: 0L),
            "call_video_pending" to (snapshot?.pending ?: 0L),
            "call_pending_bytes" to (snapshot?.pendingBytes ?: 0L),
            "call_dropped_frames" to (snapshot?.droppedFrames ?: 0L),
        )
    }

    // MARK: - PlatformView renderer registry (called from VideoView.kt)

    /** The shared GL context renderers init against. Lazily created (main thread). */
    @Synchronized
    fun eglContext(): EglBase.Context {
        val existing = egl ?: EglBase.create().also { egl = it }
        return existing.eglBaseContext
    }

    fun registerRenderer(role: String, renderer: TextureViewRenderer) {
        android.util.Log.i("CallMediaVid", "registerRenderer role=$role")
        renderers[role] = renderer
        if (renderer.isAvailable) rendererReady(role, renderer)
    }

    fun rendererReady(role: String, renderer: TextureViewRenderer) {
        if (renderers[role] !== renderer) return
        val (generation, copy) = unmountedFrames.remove(role) ?: return
        if (generation != sessionGeneration) return
        if (!groupMode && synchronized(previewLock) { remoteSources.blocked }) return
        renderCopiedFrame(renderer, copy)
        renderer.alpha = 1f
    }

    // The first decoded frame can cause Flutter to mount the AndroidView.
    // Retain one frame per subscribed role only until its surface is ready.
    private fun renderOrRetain(role: String, copy: RemoteFrameCopy, generation: Long) {
        if (generation != sessionGeneration) return
        val renderer = renderers[role]
        if (renderer == null || !renderer.isAvailable) {
            unmountedFrames[role] = generation to copy
            return
        }
        unmountedFrames.remove(role)
        renderCopiedFrame(renderer, copy)
        if (renderer.alpha != 1f) renderer.alpha = 1f
    }

    fun unregisterRenderer(role: String, renderer: TextureViewRenderer) {
        renderers.remove(role, renderer)
    }

    // MARK: - ntgcalls lifecycle

    @Suppress("UNCHECKED_CAST")
    private fun start(config: Map<String, Any?>) {
        if (nativeOperationFailed) {
            throw IllegalStateException(
                "ntgcalls is unavailable after a native timeout; restart the app",
            )
        }
        stop() // tear down any previous call
        sawRemoteFrame = false
        useFrontCamera = config["front"] as? Boolean ?: true

        chatId = (config["callId"] as Number).toLong()
        directSession = (config["session"] as? Number)?.toLong() ?: 0L
        directMicEnabled = config["microphoneEnabled"] as? Boolean ?: true
        val isOutgoing = config["isOutgoing"] as Boolean
        val isVideo = config["isVideo"] as Boolean
        android.util.Log.i("CallMediaVid", "start isVideo=$isVideo isOutgoing=$isOutgoing")
        val p2pAllowed = config["p2pAllowed"] as? Boolean ?: true
        val key = config["encryptionKey"] as ByteArray
        val versions = (config["libraryVersions"] as? List<String>) ?: emptyList()
        val servers = (config["servers"] as? List<Map<String, Any?>>) ?: emptyList()

        val instance = nativeCall("init") { NTgCalls() }
        ntg = instance
        val generation = sessionGeneration + 1L
        sessionGeneration = generation
        val sendSession = VideoSendSession(instance, chatId, generation, isVideo)
        videoSendSession = sendSession

        // Outbound signaling: ntgcalls → Dart → TDLib sendCallSignalingData.
        nativeCall("setSignalingDataCallback") {
            instance.setSignalingDataCallback { _, data ->
                if (generation == sessionGeneration) {
                    emit(mapOf("type" to "signaling", "data" to data))
                }
            }
        }
        // Connection state for the UI / diagnostics.
        nativeCall("setConnectionChangeCallback") {
            instance.setConnectionChangeCallback { _, info ->
                if (generation == sessionGeneration) {
                    emit(mapOf("type" to "state", "state" to info.state.name))
                }
            }
        }

        // Sequence per the Telegram-X reference: create → CAPTURE (mic[/camera]) →
        // PLAYBACK (speaker[/external camera]) → frame callback → skipExchange →
        // connectP2P.
        nativeCall("createP2PCall") { instance.createP2PCall(chatId) }
        nativeCall("setCaptureSources") {
            instance.setStreamSources(chatId, StreamMode.CAPTURE, captureMedia(isVideo))
        }
        nativeCall("setPlaybackSources") {
            instance.setStreamSources(chatId, StreamMode.PLAYBACK, playbackMedia(isVideo))
        }
        // Decoded remote camera frames arrive here (PLAYBACK + CAMERA) → render into
        // the full-screen remote view. Our own outgoing frames don't come back through
        // here — they're captured + previewed locally by CameraCapture.
        nativeCall("setFrameCallback") {
            instance.setRemoteSourceChangeCallback { _, source ->
                if (source.device == StreamDevice.CAMERA || source.device == StreamDevice.SCREEN) {
                    remoteSourceChanged(generation, source.device == StreamDevice.SCREEN,
                        source.state == StreamStatus.ACTIVE)
                }
            }
            instance.setFrameCallback { _, mode, device, frames ->
                if (generation != sessionGeneration) return@setFrameCallback
                if (mode != StreamMode.PLAYBACK || device != StreamDevice.CAMERA) {
                    return@setFrameCallback
                }
                var latest: RemoteFrameCopy? = null
                for (index in frames.indices.reversed()) {
                    latest = copyRemoteFrame(frames[index]) ?: continue
                    break
                }
                val copy = latest ?: return@setFrameCallback
                if (!sawRemoteFrame) {
                    sawRemoteFrame = true
                    android.util.Log.i(
                        "CallMediaVid",
                        "first remote CAMERA frames=${frames.size} renderer=${renderers["remote"] != null}",
                    )
                }
                enqueueRemoteFrame(copy, generation)
            }
        }
        // TDLib already did the DH exchange and handed us the 256-byte shared key.
        nativeCall("skipExchange") { instance.skipExchange(chatId, key, isOutgoing) }
        nativeCall("connectP2P") {
            instance.connectP2P(
                chatId,
                servers.mapNotNull(::toRtcServer),
                versions,
                p2pAllowed,
            )
        }
        try {
            nativeCall("initialMute") { if (directMicEnabled) instance.unmute(chatId) else instance.mute(chatId) }
        } catch (error: NativeCallTimeoutException) {
            throw error
        } catch (error: Throwable) {
            android.util.Log.w("CallMedia", "initial unmute failed", error)
        }

        val micGranted = ContextCompat.checkSelfPermission(
            context,
            android.Manifest.permission.RECORD_AUDIO,
        ) == PackageManager.PERMISSION_GRANTED
        android.util.Log.i(
            "CallMediaAud",
            "start micPermission=$micGranted isOutgoing=$isOutgoing isVideo=$isVideo",
        )
        if (!micGranted) {
            android.util.Log.w(
                "CallMediaAud",
                "RECORD_AUDIO not granted — remote peer cannot hear you",
            )
        }

        beginAudioSession()
        GroupCallAudioService.start(context, directMicEnabled)
        if (isVideo) startCameraCapture(useFrontCamera, generation, sendSession)
    }

    private fun stop() {
        val screenDrained = detachScreen()
        presentationCreated = false
        GroupCallAudioService.stop(context)
        // Stop the producer first, then invalidate its generation and discard
        // both latest-frame mailboxes before touching the native call handle.
        runCatching { camera?.stop() }
        camera = null
        val staleSession = videoSendSession
        videoSendSession = null
        invalidateMediaSession()
        val drained = (staleSession?.deactivateAndDrain(1_200L) ?: true) && screenDrained
        if (!drained) {
            android.util.Log.w(
                "CallMediaVid",
                "video send drain timed out; stopping inactive session",
            )
            // sendExternalFrame is still inside JNI.  Do not concurrently call
            // stop or reuse that native instance; the blocked task retains it.
            nativeOperationFailed = true
            nativeExecutor.shutdownNow()
        }
        val instance = ntg
        val staleChatId = chatId
        ntg = null
        chatId = 0L
        endAudioSession()
        if (instance != null && !nativeOperationFailed) {
            nativeCall("stop", timeoutMs = 2_000L) {
                try {
                    instance.stop(staleChatId)
                } finally {
                    // Same JNI worker, after the last frame send and stop, even on failure.
                    try {
                        releaseNative(instance)
                    } catch (_: UnsatisfiedLinkError) {
                        // Legacy --skip-native builds only support Java finalization.
                        android.util.Log.w("CallMedia", "Rebuild ntgcalls for explicit release")
                    }
                }
            }
        }
        if (!drained) throw NativeCallTimeoutException("video frame drain")
    }

    private fun setMuted(muted: Boolean) {
        val instance = ntg ?: return
        val activeChatId = chatId
        if (!groupMode && !muted && !directMicEnabled) {
            directMicEnabled = true
            GroupCallAudioService.start(context, true)
            nativeCall("microphoneCapture") { instance.setStreamSources(chatId, StreamMode.CAPTURE, captureMedia(camera != null)) }
        }
        nativeCall(if (muted) "mute" else "unmute") {
            if (muted) instance.mute(activeChatId) else instance.unmute(activeChatId)
        }
    }

    private fun prepareScreen(result: MethodChannel.Result) {
        check(ntg != null && screen == null && !nativeOperationFailed)
        val completed = java.util.concurrent.atomic.AtomicBoolean(false)
        lateinit var capture: CallScreenCapture
        capture = CallScreenCapture(
            context,
            worker = { action -> executeWorker(null, action) },
            eglContext = { ensureWebRtcContext(context); eglContext() },
            onPrepared = { granted, failure ->
                if (completed.compareAndSet(false, true)) {
                    if (!granted && screen === capture) detachScreen()
                    main.post {
                        if (failure != null) result.error("screen_capture", failure.message, null)
                        else result.success(granted && capture.available)
                    }
                }
            },
            onInterrupted = {
                if (screen === capture) {
                    runCatching { stopScreen() }.onFailure(::handleOperationFailure)
                    emit(mapOf("type" to "screenShareStopped"))
                }
            },
        )
        screen = capture
        capture.prepare()
    }

    private fun publishScreen() {
        val capture = checkNotNull(screen)
        check(capture.available && screenSender == null && (!groupMode || presentationCreated))
        val instance = checkNotNull(ntg)
        val sender = VideoSendSession(instance, chatId, sessionGeneration, true,
            if (groupMode) StreamDevice.SCREEN else StreamDevice.CAMERA,
            onFailure = capture::sendFailed)
        screenSender = sender
        try {
            nativeCall("screenCapture") {
                instance.setStreamSources(chatId, StreamMode.CAPTURE, captureMedia(camera != null))
            }
        } catch (error: Throwable) {
            sender.deactivateAndDrain(1_200L)
            screenSender = null
            throw error
        }
        if (!groupMode) {
            videoSendSession?.setAccepting(false)
            camera?.stop()
            camera = null
        }
        capture.publish { bytes, ts ->
            if (capture.available && sessionGeneration == sender.generation) {
                sender.enqueue(bytes, CallScreenCapture.WIDTH, CallScreenCapture.HEIGHT, 0, ts)
            }
        }
    }

    private fun detachScreen(): Boolean {
        val previous = screen
        screen = null
        previous?.close()
        val sender = screenSender
        screenSender = null
        return sender?.deactivateAndDrain(1_200L) ?: true
    }

    private fun stopScreen() {
        val publishing = screenSender != null
        if (!detachScreen()) throw NativeCallTimeoutException("screen send drain")
        val instance = ntg ?: return
        if (presentationCreated) {
            nativeCall("stopPresentation") { stopPresentationNative(instance, chatId) }
            presentationCreated = false
        }
        if (publishing) nativeCall("restoreCapture") {
            instance.setStreamSources(chatId, StreamMode.CAPTURE, captureMedia(camera != null))
        }
    }

    private fun setVideoEnabled(enabled: Boolean) {
        if (!groupMode && screenSender != null) return
        if (enabled && !groupMode) main.post { directVideoDimensions.remove("local") }
        val sendSession = videoSendSession
        if (!enabled) {
            runCatching { camera?.stop() }
            camera = null
            sendSession?.setAccepting(false)
        }
        val instance = ntg
        val activeChatId = chatId
        if (instance != null) {
            nativeCall("setCaptureSources") {
                instance.setStreamSources(
                    activeChatId,
                    StreamMode.CAPTURE,
                    captureMedia(enabled),
                )
            }
        }
        if (enabled && sendSession != null) {
            sendSession.setAccepting(true)
            startCameraCapture(useFrontCamera, sessionGeneration, sendSession)
        }
    }

    /** Flip between the front- and back-facing camera (CameraVideoCapturer handles
     *  the reopen); un-mirror the local preview for the back camera. */
    private fun switchCamera() {
        camera?.switch()
    }

    /** Bring up our own camera capture, feeding ntgcalls an EXTERNAL stream and the
     *  local self-preview PiP. */
    private fun startCameraCapture(
        front: Boolean,
        generation: Long,
        sendSession: VideoSendSession,
    ) {
        if (generation != sessionGeneration || sendSession.generation != generation) return
        ensureWebRtcContext(context)
        val cam = camera ?: CameraCapture(
            context = context,
            eglContext = eglContext(),
            onLocalFrame = { frame ->
                enqueueLocalFrame(frame, generation)
            },
            onEncodedFrame = { bytes, w, h, rot, tsMs ->
                if (generation == sessionGeneration) {
                    sendSession.enqueue(bytes, w, h, rot, tsMs)
                }
            },
            onSwitched = { isFront ->
                useFrontCamera = isFront
                main.post {
                    if (generation == sessionGeneration) {
                        renderers["local"]?.setMirror(isFront)
                    }
                }
            },
        ).also { camera = it }
        try {
            cam.start(front)
        } catch (failure: Throwable) {
            // A permission or driver failure may occur after the GL helper starts.
            sendSession.setAccepting(false)
            cam.stop()
            camera = null
            throw failure
        }
    }

    /** CAPTURE media (what we send): the microphone, plus — for a video call — an
     *  EXTERNAL camera stream that we feed from CameraCapture via sendExternalFrame
     *  (so we can also render a local self-preview). On Android ntgcalls' audio
     *  device metadata is the synthetic string {"is_microphone":true} (empty/invalid
     *  throws "Invalid device metadata"). */
    private fun captureMedia(video: Boolean): MediaDescription {
        val mic = if ((groupMode && groupMicEnabled) || (!groupMode && directMicEnabled)) AudioDescription(MediaSource.DEVICE, MIC_META, true, 48000, 2) else null
        // Portrait phone: we send frames with rotation=90/270; ntgcalls rotates
        // before encode → CAPTURE VideoDescription MUST be 720x1280 (not 1280x720)
        // or the encoder aborts. Desktop uses 1280x720.
        val camera = if (video) {
            VideoDescription(MediaSource.EXTERNAL, "", false, 720, 1280, 30)
        } else {
            null
        }
        val sharing = if (screenSender != null) {
            VideoDescription(MediaSource.EXTERNAL, "", false,
                CallScreenCapture.WIDTH, CallScreenCapture.HEIGHT, CallScreenCapture.FPS)
        } else null
        return if (groupMode) MediaDescription(mic, null, camera, sharing)
            else MediaDescription(mic, null, sharing ?: camera, null)
    }

    /** PLAYBACK media (what we receive). IMPORTANT: ntgcalls binds the remote
     *  audio track to the *microphone* slot of the PLAYBACK description
     *  (`addTrack(Playback, Microphone)`), and only enables incoming audio when
     *  that slot is configured — the speaker slot is ignored for P2P. So the
     *  output device (DEVICE + {"is_microphone":false} metadata → Oboe output)
     *  goes into the first (microphone) parameter. For a video call an EXTERNAL
     *  camera makes ntgcalls deliver decoded remote frames to the FrameCallback
     *  (it only fires for EXTERNAL-sourced streams); width/height 0 → native. */
    private fun playbackMedia(@Suppress("UNUSED_PARAMETER") video: Boolean): MediaDescription {
        val speaker = AudioDescription(MediaSource.DEVICE, SPK_META, true, 48000, 2)
        // Always accept remote video (even in audio calls) so the peer can
        // enable the camera mid-call; width/height 0 → frame native size.
        val camera = VideoDescription(MediaSource.EXTERNAL, "", false, 0, 0, 0)
        return MediaDescription(speaker, null, camera, null)
    }

    /** Wrap a tightly-packed-I420 ntgcalls Frame as a WebRTC VideoFrame and push it
     *  into the renderer. The renderer retains the frame if it needs it past
     *  onFrame; release() drops our reference. */
    private data class RemoteFrameCopy(
        val data: ByteArray,
        val width: Int,
        val height: Int,
        val rotation: Int,
        val timestampMs: Long,
    )

    private data class LocalPreviewFrame(
        val frame: VideoFrame,
        val generation: Long,
    )

    private val directVideoDimensions = mutableMapOf<String, Triple<Long, Int, Int>>()

    // Publish valid frame metadata before a renderer exists. The direct-call
    // surface waits for this first-frame signal before mounting AndroidView.
    private fun publishDirectVideoSize(role: String, width: Int, height: Int, rotation: Int, generation: Long) {
        if (groupMode || generation != sessionGeneration || width <= 0 || height <= 0) return
        val rotated = rotation == 90 || rotation == 270
        val displayWidth = if (rotated) height else width
        val displayHeight = if (rotated) width else height
        val shape = Triple(generation, displayWidth, displayHeight)
        if (directVideoDimensions[role] == shape) return
        directVideoDimensions[role] = shape
        emit(mapOf("type" to "videoSize", "role" to role, "width" to displayWidth, "height" to displayHeight))
    }

    private fun remoteSourceChanged(generation: Long, screen: Boolean, active: Boolean) {
        synchronized(previewLock) {
            if (generation != sessionGeneration || !remoteSources.update(screen, active)) return
            remoteSourceEpoch++
            pendingRemoteFrame = null
            remoteDrainGeneration = 0L
            // Post before allowing the next source to enqueue a frame. A stale
            // drain from this source must never consume the next source's frame.
            main.post {
                if (generation != sessionGeneration) return@post
                directVideoDimensions.remove("remote")
                unmountedFrames.remove("remote")
                renderers["remote"]?.let { renderer ->
                    renderer.alpha = 0f
                    if (renderer.isAvailable) renderCopiedFrame(renderer,
                        RemoteFrameCopy(byteArrayOf(16, 16, 16, 16, -128, -128), 2, 2, 0, 0L))
                }
                emit(mapOf("type" to "remoteVideoStopped"))
            }
        }
    }

    private fun enqueueRemoteFrame(frame: RemoteFrameCopy, generation: Long) {
        synchronized(previewLock) {
            if (generation != sessionGeneration || remoteSources.blocked) return
            pendingRemoteFrame = frame
            if (remoteDrainGeneration != generation) {
                remoteDrainGeneration = generation
                val sourceEpoch = remoteSourceEpoch
                main.post { drainRemoteFrame(generation, sourceEpoch) }
            }
        }
    }

    private fun drainRemoteFrame(generation: Long, sourceEpoch: Long) {
        val frame = synchronized(previewLock) {
            if (generation != sessionGeneration || remoteDrainGeneration != generation ||
                sourceEpoch != remoteSourceEpoch || remoteSources.blocked) return
            pendingRemoteFrame.also { pendingRemoteFrame = null }
        }
        if (frame != null && generation == sessionGeneration) {
            publishDirectVideoSize("remote", frame.width, frame.height, frame.rotation, generation)
            renderOrRetain("remote", frame, generation)
        }
        synchronized(previewLock) {
            if (remoteDrainGeneration != generation || sourceEpoch != remoteSourceEpoch) return
            if (generation != sessionGeneration) {
                pendingRemoteFrame = null
                remoteDrainGeneration = 0L
                return
            }
            if (pendingRemoteFrame != null) {
                main.post { drainRemoteFrame(generation, sourceEpoch) }
            } else {
                remoteDrainGeneration = 0L
            }
        }
    }

    private fun enqueueLocalFrame(frame: VideoFrame, generation: Long) {
        frame.retain()
        var replaced: VideoFrame? = null
        var rejected = false
        var shouldPost = false
        synchronized(previewLock) {
            if (generation != sessionGeneration) {
                rejected = true
            } else {
                replaced = pendingLocalFrame?.frame
                pendingLocalFrame = LocalPreviewFrame(frame, generation)
                if (localDrainGeneration != generation) {
                    localDrainGeneration = generation
                    shouldPost = true
                }
            }
        }
        replaced?.release()
        if (rejected) {
            frame.release()
        } else if (shouldPost) {
            main.post { drainLocalFrame(generation) }
        }
    }

    private fun drainLocalFrame(generation: Long) {
        val pending = synchronized(previewLock) {
            if (
                generation != sessionGeneration ||
                localDrainGeneration != generation
            ) {
                return
            }
            pendingLocalFrame.also { pendingLocalFrame = null }
        }
        if (pending != null) {
            try {
                if (generation == sessionGeneration) {
                    publishDirectVideoSize("local", pending.frame.buffer.width, pending.frame.buffer.height,
                                           pending.frame.rotation, generation)
                    renderers["local"]?.onFrame(pending.frame)
                }
            } finally {
                pending.frame.release()
            }
        }
        var postAgain = false
        var stale: VideoFrame? = null
        synchronized(previewLock) {
            if (localDrainGeneration != generation) return
            if (generation != sessionGeneration) {
                stale = pendingLocalFrame?.frame
                pendingLocalFrame = null
                localDrainGeneration = 0L
            } else if (pendingLocalFrame != null) {
                postAgain = true
            } else {
                localDrainGeneration = 0L
            }
        }
        stale?.release()
        if (postAgain) main.post { drainLocalFrame(generation) }
    }

    private fun clearPreviewMailboxes() {
        unmountedFrames.clear()
        val local = synchronized(previewLock) {
            remoteSources = DirectVideoSources()
            remoteSourceEpoch++
            pendingRemoteFrame = null
            remoteDrainGeneration = 0L
            val retained = pendingLocalFrame?.frame
            pendingLocalFrame = null
            localDrainGeneration = 0L
            retained
        }
        local?.release()
    }

    private fun copyRemoteFrame(f: Frame): RemoteFrameCopy? {
        val fd = f.frameData ?: return null
        val w = fd.width
        val h = fd.height
        val required = checkedI420ByteCount(w, h, f.data.size) ?: return null
        return RemoteFrameCopy(
            f.data.copyOf(required),
            w,
            h,
            fd.rotation,
            fd.absoluteCaptureTimestampMs,
        )
    }

    private fun renderCopiedFrame(renderer: TextureViewRenderer, copy: RemoteFrameCopy) {
        val w = copy.width
        val h = copy.height
        val data = copy.data
        val required = checkedI420ByteCount(w, h, data.size) ?: return
        val ySize = (w.toLong() * h.toLong()).toInt()
        val cSize = (required - ySize) / 2
        val buf = ByteBuffer.allocateDirect(data.size)
        buf.put(data)
        buf.rewind()
        val y = buf.duplicate().apply { position(0); limit(ySize) }.slice()
        val u = buf.duplicate().apply { position(ySize); limit(ySize + cSize) }.slice()
        val v = buf.duplicate().apply { position(ySize + cSize); limit(ySize + 2 * cSize) }.slice()
        val i420 = JavaI420Buffer.wrap(w, h, y, w, u, w / 2, v, w / 2, null)
        val frame = VideoFrame(i420, copy.rotation, copy.timestampMs * 1_000_000L)
        renderer.onFrame(frame)
        frame.release()
    }

    private fun renderFrame(renderer: TextureViewRenderer, f: Frame) {
        val copy = copyRemoteFrame(f) ?: return
        renderCopiedFrame(renderer, copy)
    }

    // MARK: - Server mapping (TDLib callServer → ntgcalls RTCServer)

    @Suppress("UNCHECKED_CAST")
    private fun toRtcServer(s: Map<String, Any?>): RTCServer? {
        val id = (s["id"] as? Number)?.toLong() ?: return null
        return RTCServer(
            id,
            s["ipv4"] as? String ?: "",
            s["ipv6"] as? String ?: "",
            (s["port"] as? Number)?.toInt() ?: 0,
            s["username"] as? String ?: "",
            s["password"] as? String ?: "",
            s["turn"] as? Boolean ?: false,
            s["stun"] as? Boolean ?: false,
            s["tcp"] as? Boolean ?: false,
            s["peerTag"] as? ByteArray,
        )
    }

    private fun startRingtone(bytes: ByteArray, incoming: Boolean) {
        stopRingtone()
        val player = MediaPlayer()
        ringtone = player
        try {
            player.setAudioAttributes(AudioAttributes.Builder()
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .setUsage(if (incoming) AudioAttributes.USAGE_NOTIFICATION_RINGTONE
                    else AudioAttributes.USAGE_MEDIA)
                .build())
            player.setDataSource(object : MediaDataSource() {
                override fun getSize(): Long = bytes.size.toLong()
                override fun close() {}
                override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
                    if (position >= bytes.size) return -1
                    val start = position.toInt()
                    val count = minOf(size, bytes.size - start)
                    bytes.copyInto(buffer, offset, start, start + count)
                    return count
                }
            })
            player.setOnPreparedListener {
                if (ringtone === player) {
                    player.isLooping = true
                    player.start()
                }
            }
            player.setOnErrorListener { _, what, extra ->
                android.util.Log.w("CallRingtone", "Playback failed: $what/$extra")
                if (ringtone === player) stopRingtone()
                true
            }
            player.prepareAsync()
        } catch (error: Exception) {
            stopRingtone()
            throw error
        }
    }

    private fun stopRingtone() {
        val player = ringtone
        ringtone = null
        player?.release()
    }

    // MARK: - Audio routing (earpiece default; speaker toggle)

    private fun beginAudioSession() {
        if (prevAudioMode == null) prevAudioMode = audio.mode
        audio.mode = AudioManager.MODE_IN_COMMUNICATION
        setSpeaker(false)
    }

    private fun endAudioSession() {
        val previousMode = prevAudioMode ?: return
        prevAudioMode = null
        runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) audio.clearCommunicationDevice()
            @Suppress("DEPRECATION")
            audio.isSpeakerphoneOn = false
            audio.mode = previousMode
        }
    }

    private fun setSpeaker(on: Boolean) {
        runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                if (on) {
                    val speaker = audio.availableCommunicationDevices.firstOrNull {
                        it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
                    }
                    if (speaker != null) audio.setCommunicationDevice(speaker)
                } else {
                    val earpiece = audio.availableCommunicationDevices.firstOrNull {
                        it.type == AudioDeviceInfo.TYPE_BUILTIN_EARPIECE
                    }
                    if (earpiece != null) {
                        audio.setCommunicationDevice(earpiece)
                    } else {
                        audio.clearCommunicationDevice()
                    }
                }
            }
            @Suppress("DEPRECATION")
            audio.isSpeakerphoneOn = on
        }
    }
}
