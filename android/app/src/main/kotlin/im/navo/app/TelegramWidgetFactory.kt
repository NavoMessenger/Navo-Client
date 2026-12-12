package im.navo.app

import android.content.Context
import android.os.Build
import android.view.View
import android.widget.TextView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import org.json.JSONObject
import org.telegram.widgetsandbox.*

/** Hosts validated output from the official QuickJS sandbox, never raw bot HTML. */
class TelegramWidgetFactory(private val messenger: BinaryMessenger) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        TelegramWidgetView(context, messenger, viewId, args as? Map<*, *> ?: emptyMap<Any, Any>())

    companion object {
        fun register(context: Context, engine: FlutterEngine) {
            engine.platformViewsController.registry.registerViewFactory("navo/telegram_widget", TelegramWidgetFactory(engine.dartExecutor.binaryMessenger))
            MethodChannel(engine.dartExecutor.binaryMessenger, "navo/widgets").setMethodCallHandler { call, result ->
                val prefs = context.getSharedPreferences("telegram_widget_storage", Context.MODE_PRIVATE)
                when (call.method) {
                    "clearStorage" -> {
                        val owner = (call.argument<Number>("owner"))?.toLong()
                        val prefix = owner?.let { "$it/" }
                        val edit = prefs.edit()
                        prefs.all.keys.filter { prefix == null || it.startsWith(prefix) }.forEach { edit.remove(it) }
                        edit.apply()
                        WidgetStorageCache.sessions.keys.removeAll { prefix == null || it.startsWith(prefix) }
                        result.success(null)
                    }
                    "deleteMessages" -> {
                        val keys = call.argument<List<String>>("keys") ?: emptyList()
                        val edit = prefs.edit()
                        keys.forEach { edit.remove(it); WidgetStorageCache.sessions.remove(it) }
                        edit.apply()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }
}

private object WidgetStorageCache {
    val sessions = LinkedHashMap<String, Map<String, String>>()
}

private class TelegramWidgetView(context: Context, messenger: BinaryMessenger, id: Int, args: Map<*, *>) : PlatformView {
    private val channel = MethodChannel(messenger, "navo/telegram_widget/$id")
    private val prefs = context.getSharedPreferences("telegram_widget_storage", Context.MODE_PRIVATE)
    private val storageKey = args["storageKey"] as? String ?: ""
    private var disposed = false
    private var host: WidgetHost? = null
    private val fallback = TextView(context).apply { text = args["failedLabel"] as? String ?: "Unable to load game" }

    init {
        if (Build.VERSION.SDK_INT >= 26) {
            try {
                val viewer = args["viewer"] as? Map<*, *>
                val options = WidgetHost.Options(
                    features = setOf("webAnimations"), pools = true, sharedValidatorThread = true,
                    locale = args["locale"] as? String ?: "en",
                    stoppedLabel = args["failedLabel"] as? String ?: "Game stopped",
                    storage = WidgetStorage(local = readStorage(), session = WidgetStorageCache.sessions[storageKey] ?: emptyMap()),
                    data = WidgetData(args["chatData"] as? String, args["publicData"] as? String),
                    context = WidgetContext(
                        isCopy = args["isCopy"] == true, canQuery = args["canQuery"] == true,
                        backgroundQuery = args["backgroundQuery"] == true,
                        chatType = args["chatType"] as? String,
                        viewer = viewer?.let { WidgetViewer((it["id"] as? Number)?.toLong() ?: 0L,
                            it["firstName"] as? String, it["lastName"] as? String,
                            it["username"] as? String, it["isPremium"] == true) },
                    ),
                )
                val runtime = WidgetHost(context, args["html"] as? String ?: "", theme(args),
                    (args["width"] as? Number)?.toDouble() ?: 300.0, options)
                host = runtime
                var publishedState: List<Any?>? = null
                runtime.onChange = { state ->
                    val next = listOf(state.height, state.loaded, state.dead != null,
                        state.watchesPublicData, state.resizeAnchor)
                    // Animation frames stay inside the native renderer. Only
                    // layout/lifecycle changes cross into Flutter.
                    if (!disposed && next != publishedState) {
                        publishedState = next
                        channel.invokeMethod("change", mapOf("height" to state.height,
                            "loaded" to state.loaded, "dead" to (state.dead != null), "watch" to state.watchesPublicData,
                            "anchor" to state.resizeAnchor))
                    }
                }
                runtime.onAction = { action ->
                    if (!disposed) when (action) {
                        is WidgetAction.OpenLink -> channel.invokeMethod("openLink", action.url)
                        is WidgetAction.OpenTelegramLink -> channel.invokeMethod("openTelegramLink", action.url)
                        is WidgetAction.Haptic -> channel.invokeMethod("haptic", mapOf("kind" to action.kind, "value" to action.value))
                        WidgetAction.Ready -> Unit
                    }
                }
                runtime.onCopyText = { text -> if (!disposed) channel.invokeMethod("copyText", text) }
                runtime.onStorageCommit = { area, values ->
                    if (area == "local") writeStorage(values)
                    else {
                        WidgetStorageCache.sessions[storageKey] = values.toMap()
                    }
                }
                runtime.onRequest = { request, complete ->
                    if (disposed) complete(Result.failure(WidgetRequestException(WidgetRequestFailure.FAILED)))
                    else channel.invokeMethod("request", mapOf("data" to request.data, "wallet" to request.wallet), object : MethodChannel.Result {
                        override fun success(result: Any?) { complete(Result.success(WidgetRequestAnswer((result as? Map<*, *>)?.get("result") as? String))) }
                        override fun error(code: String, message: String?, details: Any?) { complete(Result.failure(WidgetRequestException(when(code) {
                            "timeout" -> WidgetRequestFailure.TIMEOUT
                            "rateLimited" -> WidgetRequestFailure.RATE_LIMITED
                            else -> WidgetRequestFailure.FAILED
                        }))) }
                        override fun notImplemented() { complete(Result.failure(WidgetRequestException(WidgetRequestFailure.FAILED))) }
                    })
                }
            } catch (error: Throwable) {
                android.util.Log.e("NavoWidget", "bootstrap_failed:${error.javaClass.simpleName}")
                host?.destroy(); host = null
            }
        }
        channel.setMethodCallHandler { call, result ->
            val values = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
            when(call.method) {
                "data" -> { host?.setData(WidgetData(values["chatData"] as? String, values["publicData"] as? String)); result.success(null) }
                "visible" -> { host?.setVisible(call.arguments == true); result.success(null) }
                "theme" -> { host?.setTheme(theme(values)); result.success(null) }
                else -> result.notImplemented()
            }
        }
    }

    private fun theme(args: Map<*, *>): WidgetTheme = WidgetTheme(
        colorScheme = args["colorScheme"] as? String ?: "light",
        params = (args["theme"] as? Map<*, *>)?.entries?.mapNotNull { (k,v) ->
            if(k is String && v is String) k to v else null }?.toMap() ?: emptyMap(),
        text = WidgetTextTokens(fontSize = (args["fontSize"] as? Number)?.toDouble()),
    )
    private fun readStorage(): Map<String, String> = try {
        val obj = JSONObject(prefs.getString(storageKey, "{}") ?: "{}")
        obj.keys().asSequence().associateWith { obj.getString(it) }
    } catch (_: Exception) { emptyMap() }
    private fun writeStorage(values: Map<String, String>) {
        if (disposed || storageKey.isEmpty()) return
        val edit = prefs.edit().putString(storageKey, JSONObject(values).toString())
        edit.apply()
    }
    override fun getView(): View = host?.view ?: fallback
    override fun dispose() {
        if (disposed) return
        disposed = true
        channel.setMethodCallHandler(null)
        host?.destroy()
        host = null
    }
}
