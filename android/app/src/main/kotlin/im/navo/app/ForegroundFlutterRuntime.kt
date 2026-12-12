package im.navo.app

import android.content.Context
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel

/** Process-owned foreground runtime; Activities borrow its engine and plugins. */
class ForegroundFlutterRuntime(
    context: Context,
    shellArgs: Array<String>,
    visibility: ActivityVisibility,
) {
    val engine = FlutterEngine(context.applicationContext, shellArgs, false)
    val callMedia: CallMediaPlugin
    val groupCallMedia: CallMediaPlugin

    init {
        io.flutter.plugins.GeneratedPluginRegistrant.registerWith(engine)
        val messenger = engine.dartExecutor.binaryMessenger
        EventChannel(messenger, "navo/activity_visibility").setStreamHandler(visibility)
        TelegramWidgetFactory.register(context.applicationContext, engine)
        callMedia = CallMediaPlugin(context.applicationContext, messenger)
        groupCallMedia = CallMediaPlugin(context.applicationContext, messenger, true)
        engine.platformViewsController.registry
            .registerViewFactory("navo/video_view", VideoViewFactory(callMedia))
        engine.platformViewsController.registry
            .registerViewFactory("navo/group_video_view", VideoViewFactory(groupCallMedia))
        engine.addEngineLifecycleListener(object : FlutterEngine.EngineLifecycleListener {
            override fun onPreEngineRestart() = Unit
            override fun onEngineWillDestroy() {
                groupCallMedia.dispose()
                callMedia.dispose()
            }
        })
        Log.i("NavoStartup", "foreground_engine_created engine=${engine.engineId}")
    }
}
