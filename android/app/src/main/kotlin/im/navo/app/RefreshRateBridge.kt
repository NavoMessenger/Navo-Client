package im.navo.app

import android.app.Activity
import android.os.Build
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Activity-owned hints only. No display settings, resolution changes or frame pump. */
class RefreshRateBridge(private val activity: Activity, messenger: BinaryMessenger) : SurfaceHolder.Callback {
    private val channel = MethodChannel(messenger, "navo/refresh_rate")
    private var wanted = false
    private var resumed = false
    private var pip = false
    private var holder: SurfaceHolder? = null
    private var requested: Float? = null
    private var modeOverride = false
    private var oldMode = 0

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "setInteraction" -> { wanted = call.arguments == true; apply(); result.success(snapshot()) }
                "snapshot" -> { apply(); result.success(snapshot()) }
                else -> result.notImplemented()
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun display() = if (Build.VERSION.SDK_INT >= 30) activity.display
        else activity.windowManager.defaultDisplay

    private fun surfaceView(view: View): SurfaceView? {
        if (view is io.flutter.embedding.android.FlutterSurfaceView) return view
        if (view is ViewGroup) for (i in 0 until view.childCount) {
            surfaceView(view.getChildAt(i))?.let { return it }
        }
        return null
    }

    private fun bindSurface() {
        val next = surfaceView(activity.window.decorView)?.holder
        if (next === holder) return
        clearHint()
        holder?.removeCallback(this)
        holder = next
        next?.addCallback(this)
    }

    private fun clearHint() {
        if (Build.VERSION.SDK_INT >= 30 && requested != null) {
            try { holder?.surface?.takeIf { it.isValid }?.setFrameRate(0f, Surface.FRAME_RATE_COMPATIBILITY_DEFAULT) }
            catch (_: RuntimeException) { }
        }
        if (modeOverride) {
            val attributes = activity.window.attributes
            attributes.preferredDisplayModeId = oldMode
            activity.window.attributes = attributes
            modeOverride = false
        }
        requested = null
    }

    private fun apply() {
        bindSurface()
        if (!wanted || !resumed || pip) { clearHint(); return }
        val power = activity.getSystemService(Activity.POWER_SERVICE) as android.os.PowerManager
        if (power.isPowerSaveMode || (Build.VERSION.SDK_INT >= 29 &&
                power.currentThermalStatus >= android.os.PowerManager.THERMAL_STATUS_SEVERE)) {
            clearHint(); return
        }
        val display = display() ?: run { clearHint(); return }
        val current = display.mode
        val best = display.supportedModes.filter {
            it.physicalWidth == current.physicalWidth && it.physicalHeight == current.physicalHeight
        }.maxByOrNull { it.refreshRate } ?: return
        if (best.refreshRate <= 60.5f) { clearHint(); return }
        if (requested == best.refreshRate) return
        clearHint()
        try {
            val surface = holder?.surface
            if (Build.VERSION.SDK_INT >= 30 && holder != null && (surface == null || !surface.isValid)) return
            if (Build.VERSION.SDK_INT >= 30 && surface != null && surface.isValid) {
                if (Build.VERSION.SDK_INT >= 31) surface.setFrameRate(best.refreshRate,
                    Surface.FRAME_RATE_COMPATIBILITY_DEFAULT, Surface.CHANGE_FRAME_RATE_ONLY_IF_SEAMLESS)
                else surface.setFrameRate(best.refreshRate, Surface.FRAME_RATE_COMPATIBILITY_DEFAULT)
            }
            // Some OEM policies keep a 60 Hz app render range despite a valid
            // Surface vote. Submit the same-size window mode as well; both are
            // advisory and are released together when interaction ends.
            val attributes = activity.window.attributes
            oldMode = attributes.preferredDisplayModeId
            attributes.preferredDisplayModeId = best.modeId
            activity.window.attributes = attributes
            modeOverride = true
            requested = best.refreshRate
        } catch (_: RuntimeException) { clearHint() }
    }

    private fun snapshot(): Map<String, Any?> {
        val display = display()
        val mode = display?.mode
        val maximum = if (mode == null) null else display.supportedModes.filter {
            it.physicalWidth == mode.physicalWidth && it.physicalHeight == mode.physicalHeight
        }.maxOfOrNull { it.refreshRate }?.toDouble()
        return mapOf("source" to "android_display", "systemHz" to display?.refreshRate?.toDouble(),
            "maximumHz" to maximum, "thermalStatus" to
                (if (Build.VERSION.SDK_INT >= 29) (activity.getSystemService(Activity.POWER_SERVICE) as android.os.PowerManager).currentThermalStatus else null), "requestedHz" to requested?.toDouble(),
            "displayToken" to display?.displayId, "powerSave" to
                (activity.getSystemService(Activity.POWER_SERVICE) as android.os.PowerManager).isPowerSaveMode)
    }

    fun resume() { resumed = true; apply() }
    fun pause() { resumed = false; clearHint() }
    fun pictureInPicture(value: Boolean) { pip = value; apply() }
    fun dispose() { wanted = false; clearHint(); holder?.removeCallback(this); channel.setMethodCallHandler(null) }
    override fun surfaceCreated(holder: SurfaceHolder) { apply() }
    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) { clearHint(); apply() }
    override fun surfaceDestroyed(holder: SurfaceHolder) { clearHint() }
}
