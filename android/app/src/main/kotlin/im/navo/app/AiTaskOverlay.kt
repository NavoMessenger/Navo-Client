package im.navo.app

import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.WindowManager
import android.widget.Chronometer
import android.widget.LinearLayout
import android.widget.TextView
import kotlin.math.abs

/** Only a generic activity indicator. No prompt, response, contact or notification text. */
internal class AiTaskOverlay(private val context: Context) {
    private val wm = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
    private val keyguard = context.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
    private val density = context.resources.displayMetrics.density
    private val slop = ViewConfiguration.get(context).scaledTouchSlop
    private var active: View? = null
    private var dismissed = false
    private var x = dp(14)
    private var y = dp(120)
    private fun dp(n: Int) = (n * density).toInt()

    fun hide() {
        val view = active ?: return
        active = null
        runCatching { wm.removeViewImmediate(view) }
    }

    fun show(label: String) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || dismissed ||
            active != null || keyguard.isKeyguardLocked) return
        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT, WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_SECURE,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = this@AiTaskOverlay.x
            y = this@AiTaskOverlay.y
        }
        val pill = LinearLayout(context).apply {
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(14), 0, 0, 0)
            background = GradientDrawable().apply {
                setColor(Color.rgb(33, 66, 160))
                cornerRadius = dp(26).toFloat()
            }
            elevation = dp(6).toFloat()
            contentDescription = "Navo AI · $label"
            addView(TextView(context).apply { text = "Navo AI   "; setTextColor(Color.WHITE) })
            addView(Chronometer(context).apply { setTextColor(Color.WHITE); start() })
            addView(TextView(context).apply {
                text = "×"
                textSize = 22f
                gravity = Gravity.CENTER
                setTextColor(Color.WHITE)
                contentDescription = context.getString(android.R.string.cancel)
                setOnClickListener { dismissed = true; hide() }
            }, dp(48), dp(48))
            setOnClickListener {
                context.packageManager.getLaunchIntentForPackage(context.packageName)?.let {
                    runCatching { context.startActivity(it.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
                }
            }
        }
        var startX = 0f
        var startY = 0f
        var dragging = false
        pill.setOnTouchListener { v, e ->
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    startX = e.rawX
                    startY = e.rawY
                    dragging = false
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = (e.rawX-startX).toInt()
                    val dy = (e.rawY-startY).toInt()
                    dragging = dragging || abs(dx) + abs(dy) > slop
                    if (dragging) {
                        val display = context.resources.displayMetrics
                        params.x = (x+dx).coerceIn(0, (display.widthPixels-v.width).coerceAtLeast(0))
                        params.y = (y+dy).coerceIn(0, (display.heightPixels-v.height-dp(42)).coerceAtLeast(0))
                        runCatching { wm.updateViewLayout(v,params) }.onFailure { hide() }
                    }
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    x = params.x
                    y = params.y
                    if (!dragging && e.actionMasked==MotionEvent.ACTION_UP) v.performClick()
                }
            }
            true
        }
        runCatching { wm.addView(pill, params) }.onSuccess { active = pill }
    }
}
