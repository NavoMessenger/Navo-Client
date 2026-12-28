package im.navo.app

import android.provider.CalendarContract
import android.provider.Settings
import android.app.NotificationManager
import android.app.PictureInPictureParams
import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.content.ClipboardManager
import android.content.ComponentName
import android.content.Context
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import io.flutter.plugins.webviewflutter.WebViewFlutterAndroidExternalApi
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.StatFs
import android.content.res.Configuration
import android.provider.OpenableColumns
import android.provider.MediaStore
import android.util.Log
import android.util.Rational
import androidx.core.content.FileProvider
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import com.google.mlkit.common.model.DownloadConditions
import com.google.mlkit.nl.translate.TranslateLanguage
import com.google.mlkit.nl.translate.Translation
import com.google.mlkit.nl.translate.Translator
import com.google.mlkit.nl.translate.TranslatorOptions
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterShellArgs
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCodec
import io.flutter.plugin.common.StandardMethodCodec
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.security.MessageDigest
import java.util.Calendar
import java.util.TimeZone
import org.xmlpull.v1.XmlPullParser
import org.xmlpull.v1.XmlPullParserFactory

class MainActivity : FlutterActivity() {
    // tdjson's clients and receive queue are process-global. Destroying a UI
    // host must not create a second Dart owner against the same databases.
    override fun provideFlutterEngine(context: Context): FlutterEngine =
        (application as NavoApplication)
            .foregroundRuntime(FlutterShellArgs.fromIntent(intent).toArray()).engine

    override fun shouldDestroyEngineWithHost(): Boolean = false

    private var entryTasksChecked = false
    private val miniAppUploads = MiniAppUploads(this)
    private val activityChannels = mutableListOf<MethodChannel>()

    private fun activityChannel(
        messenger: BinaryMessenger,
        name: String,
        codec: MethodCodec = StandardMethodCodec.INSTANCE,
        taskQueue: BinaryMessenger.TaskQueue? = null,
    ): MethodChannel = MethodChannel(messenger, name, codec, taskQueue).also {
        activityChannels.add(it)
    }

    private var refreshRateBridge: RefreshRateBridge? = null
    private var fileOpenChannel: MethodChannel? = null
    private val apkInstallFlow by lazy {
        ApkInstallFlow(
            exists = { File(it).isFile },
            allowed = { Build.VERSION.SDK_INT < Build.VERSION_CODES.O || packageManager.canRequestPackageInstalls() },
            launchSettings = {
                apkActivityAction {
                    startActivityForResult(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.parse("package:$packageName")), APK_SOURCE_SETTINGS_REQUEST)
                }
            },
            launchInstaller = { path ->
                apkActivityAction {
                    val uri = FileProvider.getUriForFile(this,
                        "$packageName.fileProvider.com.crazecoder.openfile", File(path))
                    startActivity(Intent(Intent.ACTION_VIEW).apply {
                        setDataAndType(uri, "application/vnd.android.package-archive")
                        clipData = android.content.ClipData.newRawUri("APK", uri)
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    })
                }
            },
            finished = { request, outcome ->
                val error = outcome.status != "opened" && outcome.status != "cancelled"
                fileOpenChannel?.invokeMethod(if (error) "installError" else "installFinished",
                    outcome.toMap() + mapOf("requestId" to request.id))
            },
        )
    }
    private val clipboardIo = java.util.concurrent.Executors.newSingleThreadExecutor()
    private var documentExportResult: MethodChannel.Result? = null
    private var documentExportSource: String? = null
    private val documentExportIo = java.util.concurrent.Executors.newSingleThreadExecutor()
    private var groupCallMedia: CallMediaPlugin? = null
    private var callMedia: CallMediaPlugin? = null
    private var systemPictureInPictureChannel: MethodChannel? = null
    private var systemPictureInPictureOwner: String? = null
    private val translators = mutableMapOf<String, Translator>()

    companion object {
        private const val DOCUMENT_EXPORT_REQUEST = 0x4A72
        private const val APK_SOURCE_SETTINGS_REQUEST = 0x4A71
        private const val BADGE_CHANNEL_ID = "launcher_badge"
        private const val BADGE_NOTIFICATION_ID = 71001
    }

    private var linuxTerminal: LinuxTerminalBridge? = null
    private var aiInbox: IncomingShareHandler? = null
    private var aiTools: DeviceLocalToolsHandler? = null

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        aiInbox?.receive(intent)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        if (aiTools?.onRequestPermissionsResult(requestCode, grantResults) != true) {
            super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        }
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        // Re-apply before ads init in case properties were cleared.
        NavoApplication.suppressGoogleAdsLogNoise()
        android.util.Log.i("NavoStartup", "activity_create pid=${android.os.Process.myPid()} task=$taskId root=$isTaskRoot restored=${savedInstanceState != null}")
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null && intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY == 0) {
            aiInbox?.receive(intent)
        }
        clearLegacyLauncherBadgeNotification()
    }

    override fun onResume() {
        super.onResume()
        AiGenerationService.setHostVisible(true)
        if (!entryTasksChecked) {
            entryTasksChecked = true
            LauncherTaskCleanup.removeObsoleteTasks(this)
        }
        refreshRateBridge?.resume()
    }

    override fun onPause() {
        AiGenerationService.setHostVisible(false)
        refreshRateBridge?.pause()
        super.onPause()
    }

    override fun onDestroy() {
        aiInbox?.dispose()
        aiInbox = null
        aiTools?.detachActivity(this)
        aiTools?.dispose()
        aiTools = null
        refreshRateBridge?.dispose()
        refreshRateBridge = null
        webProxyPlugin?.dispose()
        android.util.Log.i("NavoStartup", "activity_destroy pid=${android.os.Process.myPid()} finishing=$isFinishing changing=$isChangingConfigurations")
        apkInstallFlow.cancel()
        fileOpenChannel = null
        documentExportResult?.success(null)
        documentExportResult = null
        documentExportSource = null
        documentExportIo.shutdown()
        clipboardIo.shutdown()
        super.onDestroy()
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (CallScreenCapture.handleResult(requestCode, resultCode, data)) return
        if (miniAppUploads.handleResult(requestCode, resultCode, data)) return
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == DOCUMENT_EXPORT_REQUEST) {
            val result = documentExportResult ?: return
            val source = documentExportSource
            val uri = data?.data
            // Keep the export lease until the asynchronous copy completes.
            if (resultCode != android.app.Activity.RESULT_OK || uri == null || source == null) {
                documentExportResult = null
                documentExportSource = null
                result.success(null)
                return
            }
            documentExportIo.execute {
                try {
                    contentResolver.openOutputStream(uri, "wt").use { output ->
                        requireNotNull(output) { "Unable to open selected file" }
                        File(source).inputStream().use { it.copyTo(output) }
                    }
                    val name = contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME),
                        null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null }
                    runOnUiThread {
                        if (documentExportResult === result) {
                            documentExportResult = null
                            documentExportSource = null
                            result.success(mapOf("location" to uri.toString(), "fileName" to name))
                        }
                    }
                } catch (error: Exception) {
                    // Do not delete a user-selected provider document on failure.
                    runOnUiThread {
                        if (documentExportResult === result) {
                            documentExportResult = null
                            documentExportSource = null
                            result.error("export_failed", error.message, null)
                        }
                    }
                }
            }
            return
        }
        if (requestCode == APK_SOURCE_SETTINGS_REQUEST) apkInstallFlow.returnedFromSettings()
    }

    private fun apkActivityAction(action: () -> Unit) {
        try {
            action()
        } catch (error: ActivityNotFoundException) {
            throw ApkInstallFlow.Failure("noApp", error.message)
        }
    }

    private var webProxyPlugin: WebProxyPlugin? = null

    private var updates: AppUpdates? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        val aiMessenger = flutterEngine.dartExecutor.binaryMessenger
        AiGenerationService.configure(applicationContext, MethodChannel(aiMessenger, "app.mobile_background"))
        linuxTerminal = LinuxTerminalBridge(applicationContext, aiMessenger)
        ScheduledTaskAlarms(applicationContext).register(aiMessenger)
        OAuthHandler.configure(this, aiMessenger)
        aiInbox = IncomingShareHandler(this, aiMessenger)
        aiTools = DeviceLocalToolsHandler(applicationContext).also {
            it.attachActivity(this)
            it.configure(aiMessenger)
        }
        UpdateInstallSource.register(this, activityChannel(flutterEngine.dartExecutor.binaryMessenger, "navo/install_source"))
        updates = AppUpdates(this, activityChannel(flutterEngine.dartExecutor.binaryMessenger, "navo/update"))
        activityChannel(flutterEngine.dartExecutor.binaryMessenger, "navo/mini_app_bridge")
            .setMethodCallHandler { call, result ->
                val id = call.argument<Number>("id")?.toLong()
                val source = call.argument<String>("source")
                if (call.method != "install" || id == null || source == null ||
                    !WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) {
                    result.notImplemented()
                } else {
                    try {
                        @Suppress("DEPRECATION")
                        val view = WebViewFlutterAndroidExternalApi.getWebView(flutterEngine, id)
                        if (view != null) WebViewCompat.addDocumentStartJavaScript(view, source, setOf("*"))
                        result.success(null)
                    } catch (_: Exception) {
                        result.error("script_unavailable", null, null)
                    }
                }
            }
        activityChannel(flutterEngine.dartExecutor.binaryMessenger, "navo/mini_app_upload")
            .setMethodCallHandler(miniAppUploads::handle)
        refreshRateBridge = RefreshRateBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        webProxyPlugin = WebProxyPlugin(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        val runtime = (application as NavoApplication).foregroundRuntime()
        check(runtime.engine === flutterEngine)
        android.util.Log.i("NavoStartup", "foreground_engine_attached engine=${flutterEngine.engineId} task=$taskId")
        activityChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "navo/telegram_protocol_handler",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "status" -> {
                    val probe = Intent(
                        Intent.ACTION_VIEW,
                        Uri.parse("tg://resolve?domain=navo_app"),
                    ).addCategory(Intent.CATEGORY_BROWSABLE)
                    val resolved = packageManager.resolveActivity(
                        probe,
                        PackageManager.MATCH_DEFAULT_ONLY,
                    )
                    result.success(
                        if (resolved?.activityInfo?.packageName == packageName) {
                            "default"
                        } else {
                            "other"
                        },
                    )
                }
                "requestDefault" -> {
                    val packageUri = Uri.parse("package:$packageName")
                    val action = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        Settings.ACTION_APP_OPEN_BY_DEFAULT_SETTINGS
                    } else {
                        Settings.ACTION_APPLICATION_DETAILS_SETTINGS
                    }
                    try {
                        startActivity(Intent(action, packageUri))
                        result.success(true)
                    } catch (_: ActivityNotFoundException) {
                        try {
                            startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, packageUri))
                            result.success(true)
                        } catch (_: ActivityNotFoundException) {
                            result.success(false)
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
        activityChannel(flutterEngine.dartExecutor.binaryMessenger, "navo/thermal")
            .setMethodCallHandler { call, result ->
                if (call.method != "snapshot") {
                    result.notImplemented()
                } else if (android.os.Build.VERSION.SDK_INT >= 29) {
                    val power = getSystemService(android.content.Context.POWER_SERVICE) as android.os.PowerManager
                    val labels = arrayOf("none", "light", "moderate", "severe", "critical", "emergency", "shutdown")
                    result.success(mapOf("supported" to true,
                        "status" to (labels.getOrNull(power.currentThermalStatus) ?: "unknown"),
                        "device_model" to android.os.Build.MODEL,
                        "os_version" to android.os.Build.VERSION.RELEASE))
                } else {
                    result.success(mapOf("supported" to false,
                        "device_model" to android.os.Build.MODEL,
                        "os_version" to android.os.Build.VERSION.RELEASE))
                }
            }

        val plugin = runtime.callMedia
        callMedia = plugin
        CallScreenCapture.attach(this)
        val groupPlugin = runtime.groupCallMedia
        groupCallMedia = groupPlugin

        systemPictureInPictureChannel = activityChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "navo/system_picture_in_picture",
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "isSupported" -> result.success(isSystemPictureInPictureSupported())
                    "start", "startPrepared" -> {
                        systemPictureInPictureOwner = "video"
                        result.success(enterSystemPictureInPicture(call.arguments))
                    }
                    "enterCall" -> {
                        systemPictureInPictureOwner = "videoCall"
                        result.success(enterSystemPictureInPicture(call.arguments))
                    }
                    "stop" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N &&
                            isInPictureInPictureMode) {
                            moveTaskToBack(false)
                        }
                        result.success(null)
                    }
                    "prepare", "update", "cancel" -> result.success(null)
                    else -> result.notImplemented()
                }
            }
        }

        // App info for the GitHub-release update checker: the device's supported
        // ABIs (preference-ordered, so we can match the right per-ABI APK asset)
        // and the installed version name (the semver compared to the latest tag).
        activityChannel(flutterEngine.dartExecutor.binaryMessenger, "navo/app_info")
            .setMethodCallHandler { call, result ->
                if (call.method == "info") {
                    val pkg = packageManager.getPackageInfo(packageName, 0)
                    result.success(
                        mapOf(
                            "abis" to Build.SUPPORTED_ABIS.toList(),
                            "version" to (pkg.versionName ?: ""),
                            "sdkInt" to Build.VERSION.SDK_INT,
                        ),
                    )
                } else {
                    result.notImplemented()
                }
            }

        activityChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "navo/google_play_services",
        ).setMethodCallHandler { call, result ->
            if (call.method != "availability") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val availability = GoogleApiAvailability.getInstance()
            val code = availability.isGooglePlayServicesAvailable(applicationContext)
            val status = when (code) {
                ConnectionResult.SUCCESS -> "available"
                ConnectionResult.SERVICE_MISSING -> "missing"
                ConnectionResult.SERVICE_VERSION_UPDATE_REQUIRED -> "update_required"
                ConnectionResult.SERVICE_DISABLED -> "disabled"
                ConnectionResult.SERVICE_UPDATING -> "updating"
                ConnectionResult.SERVICE_INVALID -> "invalid"
                else -> "unavailable"
            }
            result.success(
                mapOf(
                    "code" to code,
                    "status" to status,
                    "available" to (code == ConnectionResult.SUCCESS),
                    "userResolvable" to availability.isUserResolvableError(code),
                ),
            )
        }

        activityChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "navo/android_notifications",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "openNotificationSettings" -> {
                    val channel = call.argument<String>("channelId")
                    val intent = when {
                        Build.VERSION.SDK_INT < Build.VERSION_CODES.O ->
                            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))
                        channel == null -> Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                            .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                        else -> Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                            .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                            .putExtra(Settings.EXTRA_CHANNEL_ID, channel)
                    }
                    try {
                        startActivity(intent)
                        result.success(true)
                    } catch (_: ActivityNotFoundException) {
                        result.success(false)
                    }
                }
                "activeRemoteNotifications" -> {
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
                        result.success(emptyList<Map<String, Any?>>())
                        return@setMethodCallHandler
                    }
                    val manager = getSystemService(NotificationManager::class.java)
                    val values = manager.activeNotifications.mapNotNull { notification ->
                        val extras = notification.notification.extras
                        val messageId = extras.getString("google.message_id")
                            ?: extras.getString("gcm.message_id")
                        mapOf(
                            "systemNotificationId" to notification.id,
                            "tag" to notification.tag,
                            "remoteMessageId" to messageId,
                            "payloadDigest" to extras.get("p")?.toString()
                                ?.takeIf { it.isNotEmpty() }
                                ?.let { value -> sha256("p:$value") },
                            "chatId" to extras.get("chat_id")?.toString(),
                            "messageId" to extras.get("message_id")?.toString(),
                        )
                    }
                    result.success(values)
                }
                "cancelRemoteNotifications" -> {
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
                        result.success(0)
                        return@setMethodCallHandler
                    }
                    val ids = ((call.arguments as? Map<*, *>)?.get("messageIds") as? List<*>)
                        ?.mapNotNull { it?.toString() }
                        ?.toSet()
                        ?: emptySet()
                    val manager = getSystemService(NotificationManager::class.java)
                    var removed = 0
                    for (notification in manager.activeNotifications) {
                        val messageId = notification.notification.extras
                            .getString("google.message_id")
                            ?: notification.notification.extras.getString("gcm.message_id")
                        if (messageId != null && ids.contains(messageId)) {
                            manager.cancel(notification.tag, notification.id)
                            removed++
                        }
                    }
                    result.success(removed)
                }
                else -> result.notImplemented()
            }
        }

        activityChannel(flutterEngine.dartExecutor.binaryMessenger, "navo/app_icon")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    // Debug keeps a single LAUNCHER on MainActivity for `flutter run`;
                    // aliases are disabled there, so report unsupported honestly.
                    "isSupported" -> result.success(!isDebuggableBuild())
                    "currentIcon" -> result.success(currentLauncherIcon())
                    "setIcon" -> {
                        if (isDebuggableBuild()) {
                            result.error(
                                "unsupported_build",
                                "Alternate app icons require a release build",
                                null,
                            )
                            return@setMethodCallHandler
                        }
                        val args = call.arguments as? Map<*, *>
                        val name = args?.get("name") as? String ?: "default"
                        try {
                            setLauncherIcon(name)
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("app_icon_failed", e.localizedMessage, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        activityChannel(flutterEngine.dartExecutor.binaryMessenger, "navo/app_badge")
            .setMethodCallHandler { call, result ->
                if (call.method != "setBadge") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val args = call.arguments as? Map<*, *>
                val count = when (val raw = args?.get("count")) {
                    is Int -> raw
                    is Long -> raw.toInt()
                    is Number -> raw.toInt()
                    else -> 0
                }
                try {
                    setLauncherBadge(count)
                    result.success(null)
                } catch (e: Exception) {
                    result.error("app_badge_failed", e.localizedMessage, null)
                }
            }

        activityChannel(flutterEngine.dartExecutor.binaryMessenger, "navo/calendar")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "addEvent", "addReminder" -> {
                        val args = call.arguments as? Map<*, *>
                        val title = args?.get("title") as? String ?: ""
                        val unixTime = when (val raw = args?.get("unixTime")) {
                            is Int -> raw.toLong()
                            is Long -> raw
                            is Number -> raw.toLong()
                            else -> 0L
                        }
                        val includeTime = args?.get("includeTime") as? Boolean ?: true
                        val sourceMs = unixTime * 1000L
                        // Calendar providers store all-day boundaries at UTC
                        // midnight. Preserve the date chosen in the user's
                        // local zone instead of passing local midnight as an
                        // instant, which can display as the previous day.
                        val beginMs = if (includeTime) {
                            sourceMs
                        } else {
                            val local = Calendar.getInstance().apply {
                                timeInMillis = sourceMs
                            }
                            Calendar.getInstance(TimeZone.getTimeZone("UTC")).apply {
                                clear()
                                set(
                                    local.get(Calendar.YEAR),
                                    local.get(Calendar.MONTH),
                                    local.get(Calendar.DAY_OF_MONTH),
                                    0,
                                    0,
                                    0,
                                )
                            }.timeInMillis
                        }
                        val intent = Intent(Intent.ACTION_INSERT).apply {
                            data = CalendarContract.Events.CONTENT_URI
                            putExtra(CalendarContract.Events.TITLE, title)
                            putExtra(CalendarContract.EXTRA_EVENT_BEGIN_TIME, beginMs)
                            putExtra(
                                CalendarContract.EXTRA_EVENT_END_TIME,
                                beginMs + if (includeTime) 3_600_000L else 86_400_000L,
                            )
                            if (!includeTime) {
                                putExtra(CalendarContract.EXTRA_EVENT_ALL_DAY, true)
                            }
                            if (call.method == "addReminder") {
                                putExtra(CalendarContract.Events.HAS_ALARM, true)
                                // These keys are understood by calendar apps
                                // that support pre-populating an event alert.
                                // The editor remains visible so the user can
                                // confirm or change the notification before save.
                                putExtra(CalendarContract.Reminders.MINUTES, 0)
                                putExtra(
                                    CalendarContract.Reminders.METHOD,
                                    CalendarContract.Reminders.METHOD_ALERT,
                                )
                            }
                        }
                        try {
                            startActivity(intent)
                            result.success(null)
                        } catch (e: ActivityNotFoundException) {
                            result.error("no_calendar", e.localizedMessage, null)
                        } catch (e: Exception) {
                            result.error("calendar_failed", e.localizedMessage, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        activityChannel(flutterEngine.dartExecutor.binaryMessenger, "navo/native_translation")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "capabilities" -> {
                        result.success(listOf("android_mlkit"))
                        return@setMethodCallHandler
                    }
                    "translate" -> {
                        translateOnDevice(call.arguments as? Map<*, *>, result)
                        return@setMethodCallHandler
                    }
                    else -> {
                        result.notImplemented()
                        return@setMethodCallHandler
                    }
                }
            }

        activityChannel(
            flutterEngine.dartExecutor.binaryMessenger, "navo/fonts",
            io.flutter.plugin.common.StandardMethodCodec.INSTANCE,
            flutterEngine.dartExecutor.binaryMessenger.makeBackgroundTaskQueue(),
        )
            .setMethodCallHandler { call, result ->
                if (call.method == "listFonts") {
                    result.success(listSystemFonts())
                } else {
                    result.notImplemented()
                }
            }

        fileOpenChannel = activityChannel(flutterEngine.dartExecutor.binaryMessenger, "navo/open_local_file")
        fileOpenChannel!!.setMethodCallHandler { call, result ->
            val args = call.arguments as? Map<*, *>
            when (call.method) {
                "installApk" -> {
                    val path = args?.get("path") as? String
                    val id = args?.get("requestId") as? String
                    if (path.isNullOrBlank() || id.isNullOrBlank()) {
                        apkInstallFlow.cancel()
                        result.success(mapOf("status" to "missing"))
                    } else {
                        result.success(apkInstallFlow.open(ApkInstallFlow.Request(id, path)).toMap())
                    }
                }
                "open" -> result.success(openLocalFileWithChooser(
                    args?.get("path") as? String, args?.get("mimeType") as? String))
                else -> result.notImplemented()
            }
        }
        activityChannel(flutterEngine.dartExecutor.binaryMessenger, "navo/export_local_file",
            io.flutter.plugin.common.StandardMethodCodec.INSTANCE,
            flutterEngine.dartExecutor.binaryMessenger.makeBackgroundTaskQueue())
            .setMethodCallHandler { call, result ->
                if (call.method != "save" && call.method != "saveGallery") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val args = call.arguments as? Map<*, *>
                val path = args?.get("path") as? String
                val fileName = args?.get("fileName") as? String
                val mimeType = args?.get("mimeType") as? String
                val gallery = call.method == "saveGallery"
                if (gallery && Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                    result.error("gallery_legacy", null, null)
                    return@setMethodCallHandler
                }
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || args?.get("chooseLocation") == true) {
                    runOnUiThread { presentDocumentExporter(path, fileName, mimeType, result) }
                    return@setMethodCallHandler
                }
                try {
                    result.success(exportToDownloads(path, fileName, mimeType, gallery))
                } catch (error: Exception) {
                    Log.e("Navo", "exportToDownloads failed", error)
                    result.error("export_failed", error.message, null)
                }
            }
        activityChannel(flutterEngine.dartExecutor.binaryMessenger, "navo/download_storage")
            .setMethodCallHandler { call, result ->
                if (call.method != "availableBytes") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val requested = (call.arguments as? Map<*, *>)?.get("path") as? String
                val target = requested?.takeIf { it.isNotBlank() } ?: filesDir.path
                try {
                    result.success(StatFs(target).availableBytes)
                } catch (error: Exception) {
                    result.error("storage_unavailable", error.message, null)
                }
            }
        activityChannel(flutterEngine.dartExecutor.binaryMessenger, "navo/download_service")
            .also { DownloadForegroundService.commandChannel = it }
            .setMethodCallHandler { call, result ->
                val values = call.arguments as? Map<*, *> ?: emptyMap<String, Any>()
                when (call.method) {
                    "start", "update" -> {
                        DownloadForegroundService.startOrUpdate(applicationContext, values)
                        result.success(null)
                    }
                    "stop" -> {
                        DownloadForegroundService.stop(applicationContext)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        activityChannel(flutterEngine.dartExecutor.binaryMessenger, "navo/clipboard")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "readInsertedContent" -> {
                        val uriString = call.argument<String>("uri")
                        val mimeHint = call.argument<String>("mimeType")
                        val uri = uriString?.let { Uri.parse(it) }
                        if (uri == null || (uri.scheme != "content" && uri.scheme != "file")) {
                            result.success(null)
                            return@setMethodCallHandler
                        }
                        // Persist the exact IME URI off the UI thread; do not
                        // substitute a possibly unrelated current clipboard.
                        clipboardIo.execute {
                            var temp: File? = null
                            try {
                                val mime = contentResolver.getType(uri)?.takeIf { it.startsWith("image/") } ?: mimeHint
                                if (mime?.startsWith("image/") != true) {
                                    runOnUiThread { result.success(null) }
                                } else {
                                    val target = File.createTempFile("navo-keyboard-", ".${clipboardFileExtension(uri, mime)}", cacheDir)
                                    temp = target
                                    contentResolver.openInputStream(uri).use { input ->
                                        requireNotNull(input) { "Image URI is unavailable" }
                                        target.outputStream().use { out -> input.copyTo(out) }
                                    }
                                    require(target.length() > 0) { "Image URI is empty" }
                                    runOnUiThread { result.success(mapOf("path" to target.absolutePath, "mimeType" to mime, "owned" to true)) }
                                }
                            } catch (e: Exception) {
                                temp?.delete()
                                runOnUiThread { result.error("keyboard_image_unavailable", e.message, null) }
                            }
                        }
                    }
                    "readImage" -> {
                        val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                        val clip = clipboard.primaryClip
                        if (clip == null || clip.itemCount == 0) {
                            result.success(null)
                            return@setMethodCallHandler
                        }
                        val uri = clip.getItemAt(0).uri
                        if (uri == null) {
                            result.success(null)
                            return@setMethodCallHandler
                        }
                        val fallbackMime = clip.description?.getMimeType(0) ?: "image/png"
                        clipboardIo.execute {
                            try {
                                val mimeType = contentResolver.getType(uri) ?: fallbackMime
                                val bytes = if (mimeType.startsWith("image/")) {
                                    contentResolver.openInputStream(uri)?.use { input ->
                                        val output = ByteArrayOutputStream()
                                        input.copyTo(output)
                                        output.toByteArray()
                                    }
                                } else null
                                runOnUiThread {
                                    result.success(bytes?.let { mapOf("mimeType" to mimeType, "data" to it) })
                                }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("clipboard_unavailable", e.message, null) }
                            }
                        }
                    }
                    "readFiles" -> {
                        val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                        val clip = clipboard.primaryClip
                        // Snapshot clipboard ownership on the UI thread. Content
                        // provider reads and file copies use one bounded worker.
                        val uris = if (clip == null) emptyList() else
                            (0 until clip.itemCount).mapNotNull { clip.getItemAt(it).uri }
                        clipboardIo.execute {
                            val entries = mutableListOf<List<String>>()
                            var failed = false
                            for (uri in uris) {
                                var temp: File? = null
                                try {
                                    val mime = contentResolver.getType(uri)
                                    if (mime?.startsWith("text/") == true) continue
                                    val target = File.createTempFile(
                                        "navo-paste-", ".${clipboardFileExtension(uri, mime)}", cacheDir,
                                    )
                                    temp = target
                                    contentResolver.openInputStream(uri).use { input ->
                                        requireNotNull(input) { "Clipboard URI is unavailable" }
                                        target.outputStream().use { output -> input.copyTo(output) }
                                    }
                                    if (target.length() > 0) {
                                        entries.add(listOf(target.absolutePath, mime ?: "", "owned"))
                                    } else { target.delete(); failed = true }
                                } catch (_: Exception) {
                                    failed = true
                                    temp?.delete()
                                }
                            }
                            if (failed) {
                                for (entry in entries) File(entry[0]).delete()
                                runOnUiThread { result.error("clipboard_read_failed", "Unable to read selected clipboard files", null) }
                            } else runOnUiThread { result.success(entries) }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun sha256(value: String): String = MessageDigest
        .getInstance("SHA-256")
        .digest(value.toByteArray(Charsets.UTF_8))
        .joinToString("") { byte -> "%02x".format(byte) }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration,
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        refreshRateBridge?.pictureInPicture(isInPictureInPictureMode)
        systemPictureInPictureChannel?.invokeMethod(
            if (isInPictureInPictureMode) "didEnter" else "didStop",
            mapOf("id" to systemPictureInPictureOwner),
        )
        if (!isInPictureInPictureMode) systemPictureInPictureOwner = null
    }

    private fun isSystemPictureInPictureSupported(): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)

    private fun enterSystemPictureInPicture(rawArguments: Any?): Boolean {
        if (!isSystemPictureInPictureSupported()) return false
        val arguments = rawArguments as? Map<*, *>
        val requestedRatio = (arguments?.get("aspectRatio") as? Number)?.toDouble()
            ?: (16.0 / 9.0)
        // Android accepts ratios in [1 / 2.39, 2.39]. Keep malformed media
        // metadata from making the native request fail.
        val ratio = requestedRatio.coerceIn(1.0 / 2.39, 2.39)
        val denominator = 10_000
        val numerator = (ratio * denominator).toInt().coerceAtLeast(1)
        return try {
            enterPictureInPictureMode(
                PictureInPictureParams.Builder()
                    .setAspectRatio(Rational(numerator, denominator))
                    .build(),
            )
        } catch (error: Exception) {
            Log.w("Navo", "Unable to enter picture-in-picture", error)
            false
        }
    }

    /** 剪贴板条目落盘的扩展名：按 mime 推导，未知时取显示名扩展名。 */
    private fun clipboardFileExtension(uri: Uri, mime: String?): String {
        val m = mime?.lowercase() ?: ""
        val byMime = when {
            m.startsWith("video/") -> "mp4"
            m == "image/gif" -> "gif"
            m.startsWith("image/") -> "jpg"
            m.startsWith("audio/") -> "mp3"
            m == "application/pdf" -> "pdf"
            m.startsWith("text/") -> "txt"
            else -> null
        }
        if (byMime != null) return byMime
        val displayName = runCatching {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { c -> if (c.moveToFirst()) c.getString(0) else null }
        }.getOrNull()
        val dotExt = displayName?.substringAfterLast('.', "")
        if (!dotExt.isNullOrEmpty() && dotExt.length <= 8 &&
            dotExt.all { it.isLetterOrDigit() }) {
            return dotExt.lowercase()
        }
        return "bin"
    }

    private fun setLauncherBadge(@Suppress("UNUSED_PARAMETER") count: Int) {
        clearLegacyLauncherBadgeNotification()
    }

    private fun clearLegacyLauncherBadgeNotification() {
        val manager = getSystemService(NotificationManager::class.java) ?: return
        // Android launcher badges are derived from real notifications. The
        // previous workaround posted a synthetic ongoing notification whose
        // title was the app name and whose body was only the unread count.
        // Several OEM SystemUI implementations display low-importance/secret
        // notifications anyway, producing a visible "Navo / 4" row. Never
        // manufacture a notification for an icon badge; real Telegram alerts
        // continue to drive the launcher's native dot/count where supported.
        manager.cancel(BADGE_NOTIFICATION_ID)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.deleteNotificationChannel(BADGE_CHANNEL_ID)
        }
    }

    private fun launcherAliases(): Map<String, String> = mapOf(
        "default" to "$packageName.MainActivityDefault",
        "white" to "$packageName.MainActivityWhite",
        "blue" to "$packageName.MainActivityBlue",
        "purple" to "$packageName.MainActivityPurple",
        "pixel" to "$packageName.MainActivityPixel",
    )

    private fun isDebuggableBuild(): Boolean =
        (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0

    private fun currentLauncherIcon(): String {
        if (isDebuggableBuild()) return "default"
        val aliases = launcherAliases()
        for ((key, className) in aliases) {
            val component = ComponentName(packageName, className)
            val state = packageManager.getComponentEnabledSetting(component)
            val enabled = state == PackageManager.COMPONENT_ENABLED_STATE_ENABLED ||
                (state == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT &&
                    key == "default")
            if (enabled) return key
        }
        return "default"
    }

    private fun setLauncherIcon(name: String) {
        val aliases = launcherAliases()
        val target = if (aliases.containsKey(name)) name else "default"
        // Enable first on older Android. Disabling the current alias first can
        // leave no launchable component while PackageManager updates the task.
        val changes = listOf(target) + aliases.keys.filter { it != target }
        val updates = changes.mapNotNull { key ->
            val component = ComponentName(packageName, aliases.getValue(key))
            val desired = if (key == target) {
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED
            } else {
                PackageManager.COMPONENT_ENABLED_STATE_DISABLED
            }
            if (packageManager.getComponentEnabledSetting(component) == desired) {
                null
            } else {
                component to desired
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (updates.isNotEmpty()) {
                packageManager.setComponentEnabledSettings(updates.map { (component, state) ->
                    PackageManager.ComponentEnabledSetting(component, state, PackageManager.DONT_KILL_APP)
                })
            }
        } else for ((component, state) in updates) {
            packageManager.setComponentEnabledSetting(
                component,
                state,
                PackageManager.DONT_KILL_APP,
            )
        }
    }

    private fun listSystemFonts(): List<String> {
        val fonts = linkedSetOf(
            "sans-serif",
            "sans-serif-condensed",
            "serif",
            "monospace",
            "Roboto",
            "Noto Sans",
            "Noto Sans CJK SC",
            "Noto Sans CJK TC",
            "Noto Sans JP",
            "Noto Sans KR",
        )
        val paths = listOf(
            "/system/etc/fonts.xml",
            "/system/etc/system_fonts.xml",
            "/product/etc/fonts.xml",
            "/vendor/etc/fonts.xml",
        )
        for (path in paths) {
            val file = File(path)
            if (!file.exists() || !file.canRead()) continue
            try {
                FileInputStream(file).use { input ->
                    val parser = XmlPullParserFactory.newInstance().newPullParser()
                    parser.setInput(input, null)
                    var event = parser.eventType
                    while (event != XmlPullParser.END_DOCUMENT) {
                        if (event == XmlPullParser.START_TAG) {
                            when (parser.name) {
                                "family" -> parser.getAttributeValue(null, "name")
                                    ?.let { addFontFamily(fonts, it) }
                                "alias" -> {
                                    if (parser.getAttributeValue(null, "weight").isNullOrBlank()) {
                                        parser.getAttributeValue(null, "name")
                                            ?.let { addFontFamily(fonts, it) }
                                    }
                                    parser.getAttributeValue(null, "to")
                                        ?.let { addFontFamily(fonts, it) }
                                }
                            }
                        }
                        event = parser.next()
                    }
                }
            } catch (e: Exception) {
                Log.w("Navo", "Failed to read font list from $path", e)
            }
        }
        return fonts.sortedWith(String.CASE_INSENSITIVE_ORDER)
    }

    private fun addFontFamily(fonts: MutableSet<String>, name: String) {
        val family = name.trim()
        if (family.isEmpty() || isWeightedFontAlias(family)) return
        fonts.add(family)
    }

    private fun isWeightedFontAlias(name: String): Boolean {
        val normalized = name.lowercase()
        val suffixes = listOf(
            "-thin",
            "-extralight",
            "-ultralight",
            "-light",
            "-regular",
            "-medium",
            "-semibold",
            "-demibold",
            "-bold",
            "-extrabold",
            "-ultrabold",
            "-black",
            "-heavy",
            "-italic",
        )
        return suffixes.any { normalized.endsWith(it) }
    }

    /**
     * Opens [path] via Intent.createChooser so the user always sees an app
     * picker (or a clear ActivityNotFound). Uses open_filex's merged
     * FileProvider authority for sandbox files.
     *
     * Returns a map: status = opened | missing | noApp | failed.
     */
    private fun openLocalFileWithChooser(path: String?, mimeType: String?): Map<String, String?> {
        if (path.isNullOrBlank()) {
            return mapOf("status" to "missing", "message" to "path is empty")
        }
        val file = File(path)
        if (!file.exists()) {
            return mapOf("status" to "missing", "message" to "file does not exist")
        }
        return try {
            val authority = "$packageName.fileProvider.com.crazecoder.openfile"
            val uri: Uri = FileProvider.getUriForFile(this, authority, file)
            val mime = mimeType?.takeIf { it.isNotBlank() } ?: "*/*"
            val view = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, mime)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            val chooser = Intent.createChooser(view, null).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            // Grant read permission to all potential targets of the chooser.
            val resolves = packageManager.queryIntentActivities(view, PackageManager.MATCH_DEFAULT_ONLY)
            for (info in resolves) {
                grantUriPermission(
                    info.activityInfo.packageName,
                    uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION,
                )
            }
            if (resolves.isEmpty()) {
                mapOf("status" to "noApp", "message" to "No APP found to open this file")
            } else {
                startActivity(chooser)
                mapOf("status" to "opened", "message" to null)
            }
        } catch (e: ActivityNotFoundException) {
            mapOf("status" to "noApp", "message" to (e.message ?: "no app"))
        } catch (e: Exception) {
            Log.e("Navo", "openLocalFileWithChooser failed", e)
            mapOf("status" to "failed", "message" to (e.message ?: e.toString()))
        }
    }

    @Suppress("DEPRECATION")
    private fun presentDocumentExporter(path: String?, name: String?, mime: String?, result: MethodChannel.Result) {
        if (documentExportResult != null) {
            result.error("export_in_progress", null, null)
            return
        }
        if (path.isNullOrBlank() || !File(path).canRead()) {
            result.error("missing", "Source file is unavailable", null)
            return
        }
        documentExportResult = result
        documentExportSource = path
        try {
            startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = mime ?: "application/octet-stream"
                putExtra(Intent.EXTRA_TITLE, name ?: "file")
            }, DOCUMENT_EXPORT_REQUEST)
        } catch (error: Exception) {
            documentExportResult = null
            documentExportSource = null
            result.error("export_failed", error.message, null)
        }
    }

    private fun exportToDownloads(
        path: String?,
        fileName: String?,
        mimeType: String?,
        gallery: Boolean = false,
    ): Map<String, String> {
        require(!path.isNullOrBlank()) { "path is empty" }
        require(!fileName.isNullOrBlank()) { "fileName is empty" }
        val source = File(path)
        require(source.exists() && source.canRead()) { "source file is unavailable" }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            throw IllegalStateException("Choose a destination on Android 9 or earlier")
        }
        val mime = mimeType ?: "application/octet-stream"
        val isImage = mime.startsWith("image/")
        val isVideo = mime.startsWith("video/")
        val relativeDirectory = when {
            isImage -> Environment.DIRECTORY_PICTURES
            isVideo && !gallery -> Environment.DIRECTORY_MOVIES
            gallery -> Environment.DIRECTORY_PICTURES
            else -> Environment.DIRECTORY_DOWNLOADS
        }
        val relativePath = relativeDirectory + File.separator + "Navo/"
        val collection = when {
            isImage -> MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            isVideo -> MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            else -> MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        }
        val existing = mutableSetOf<String>()
        contentResolver.query(collection, arrayOf(MediaStore.MediaColumns.DISPLAY_NAME),
            "${MediaStore.MediaColumns.RELATIVE_PATH} = ?", arrayOf(relativePath), null)?.use { cursor ->
            while (cursor.moveToNext()) existing.add(cursor.getString(0))
        }
        val candidate = ExportFileNamePolicy.availableName(fileName, existing)
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, candidate)
            put(MediaStore.MediaColumns.MIME_TYPE, mime)
            put(
                MediaStore.MediaColumns.RELATIVE_PATH,
                relativePath,
            )
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri = contentResolver.insert(collection, values)
            ?: throw IllegalStateException("Unable to create Downloads entry")
        try {
            contentResolver.openOutputStream(uri, "w").use { output ->
                requireNotNull(output) { "Unable to open Downloads entry" }
                source.inputStream().use { input -> input.copyTo(output) }
            }
            values.clear()
            values.put(MediaStore.MediaColumns.IS_PENDING, 0)
            contentResolver.update(uri, values, null, null)
            val actualName = contentResolver.query(uri,
                arrayOf(MediaStore.MediaColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) cursor.getString(0) else null
            } ?: candidate
            return mapOf("location" to uri.toString(), "fileName" to actualName)
        } catch (error: Exception) {
            contentResolver.delete(uri, null, null)
            throw error
        }
    }

    private fun translateOnDevice(args: Map<*, *>?, result: MethodChannel.Result) {
        val text = args?.get("text") as? String
        val targetLanguageCode = args?.get("targetLanguageCode") as? String
        val requestedSourceLanguageCode = args?.get("sourceLanguageCode") as? String
        if (text.isNullOrBlank() || targetLanguageCode.isNullOrBlank()) {
            result.error("invalid_arguments", "缺少翻译文本或目标语言", null)
            return
        }

        val target = mlKitLanguage(targetLanguageCode)
        if (target == null) {
            result.error("unsupported_language", "不支持目标语言 $targetLanguageCode", null)
            return
        }

        val requestedSource = mlKitLanguageOrNull(requestedSourceLanguageCode)
        if (requestedSource != null) {
            translateWithLanguages(text, requestedSource, target, result)
            return
        }

        result.error("source_language_required", "ML Kit 本地翻译需要明确原文语言", null)
    }

    private fun translateWithLanguages(
        text: String,
        source: String,
        target: String,
        result: MethodChannel.Result,
    ) {
        if (source == target) {
            result.success(text)
            return
        }

        val translator = translatorFor(source, target)
        translator.downloadModelIfNeeded(DownloadConditions.Builder().build())
            .addOnSuccessListener {
                translator.translate(text)
                    .addOnSuccessListener { translated -> result.success(translated) }
                    .addOnFailureListener { e ->
                        result.error("translation_failed", e.localizedMessage, null)
                    }
            }
            .addOnFailureListener { e ->
                result.error("model_download_failed", e.localizedMessage, null)
            }
    }

    private fun translatorFor(source: String, target: String): Translator {
        val key = "$source|$target"
        return translators.getOrPut(key) {
            Translation.getClient(
                TranslatorOptions.Builder()
                    .setSourceLanguage(source)
                    .setTargetLanguage(target)
                    .build(),
            )
        }
    }

    private fun mlKitLanguageOrNull(code: String?): String? {
        val normalized = normalizeLanguageTag(code) ?: return null
        return TranslateLanguage.fromLanguageTag(normalized)
    }

    private fun mlKitLanguage(code: String?): String? {
        val normalized = normalizeLanguageTag(code) ?: return null
        return TranslateLanguage.fromLanguageTag(normalized)
    }

    private fun normalizeLanguageTag(code: String?): String? {
        val lower = code
            ?.trim()
            ?.replace('_', '-')
            ?.lowercase()
            ?: return null
        if (lower.isEmpty() || lower == "auto" || lower == "autodetect" || lower == "und") {
            return null
        }
        if (lower.startsWith("zh")) return "zh"
        return lower.substringBefore('-')
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        linuxTerminal?.dispose()
        linuxTerminal = null
        OAuthHandler.detachActivity(this)
        updates?.dispose()
        updates = null
        // Eviction runs before the replacement Activity installs its channels.
        // Clear Activity-owned handlers here, so a late onDestroy cannot erase
        // the replacement host's handlers on the retained messenger.
        refreshRateBridge?.dispose()
        refreshRateBridge = null
        webProxyPlugin?.dispose()
        webProxyPlugin = null
        miniAppUploads.cancel()
        activityChannels.forEach { it.setMethodCallHandler(null) }
        activityChannels.clear()
        fileOpenChannel = null
        systemPictureInPictureChannel?.setMethodCallHandler(null)
        systemPictureInPictureChannel = null
        systemPictureInPictureOwner = null
        translators.values.forEach { it.close() }
        translators.clear()
        CallScreenCapture.detach(this)
        groupCallMedia = null
        callMedia = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
