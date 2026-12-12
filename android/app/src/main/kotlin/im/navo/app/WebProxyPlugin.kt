package im.navo.app

import android.content.Context
import android.net.Uri
import android.net.http.SslError
import android.os.Build
import android.webkit.*
import androidx.webkit.ProfileStore
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.ByteArrayInputStream
import java.util.UUID

/** Private WEB carrier. All entry points execute on Android's UI thread. */
class WebProxyPlugin(private val context: Context, private val messenger: BinaryMessenger,
                     private val channelName: String = "navo/web_proxy") {
    private val channel = MethodChannel(messenger, channelName)
    private val probes = mutableMapOf<String, WebProxyPlugin>()
    private var view: WebView? = null
    private var profile: String? = null
    private var generation = 0
    private var origin = ""
    private var initialUrl = ""
    private var nonce = ""

    init {
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "createProbe" -> {
                        val id = (call.arguments as Map<*, *>)["id"] as String
                        check(channelName == "navo/web_proxy" && id.matches(Regex("^[0-9]{1,20}$")) && !probes.containsKey(id) && probes.size < 2)
                        probes[id] = WebProxyPlugin(context, messenger, "navo/web_proxy/probe/$id")
                        result.success(null)
                    }
                    "disposeProbe" -> {
                        val id = (call.arguments as Map<*, *>)["id"] as String
                        if (channelName == "navo/web_proxy") probes.remove(id)?.dispose()
                        result.success(null)
                    }
                    "stop" -> { stop(); result.success(null) }
                    "start" -> {
                        stop()
                        val args = call.arguments as Map<*, *>
                        generation = (args["generation"] as Number).toInt()
                        origin = args["origin"] as String
                        initialUrl = args["url"] as String
                        nonce = args["nonce"] as String
                        val script = args["script"] as String
                        val required = listOf(WebViewFeature.WEB_MESSAGE_LISTENER, WebViewFeature.DOCUMENT_START_SCRIPT, WebViewFeature.MULTI_PROFILE)
                        check(required.all { WebViewFeature.isFeatureSupported(it) })
                        check(allowed(Uri.parse(initialUrl)))
                        val web = WebView(context)
                        view = web
                        // A disposable profile avoids touching cookies/storage used by Mini Apps.
                        for (name in ProfileStore.getInstance().allProfileNames) {
                            if (name.startsWith("navo-web-proxy-")) {
                                try { ProfileStore.getInstance().deleteProfile(name) } catch (_: Exception) {}
                            }
                        }
                        profile = "navo-web-proxy-" + UUID.randomUUID().toString()
                        WebViewCompat.setProfile(web, profile!!)
                        web.settings.apply {
                            javaScriptEnabled = true
                            domStorageEnabled = false
                            databaseEnabled = false
                            cacheMode = WebSettings.LOAD_NO_CACHE
                            allowFileAccess = false
                            allowContentAccess = false
                            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
                            blockNetworkImage = true
                            loadsImagesAutomatically = false
                            javaScriptCanOpenWindowsAutomatically = false
                            setSupportMultipleWindows(false)
                            setGeolocationEnabled(false)
                            mediaPlaybackRequiresUserGesture = true
                            if (Build.VERSION.SDK_INT >= 26) safeBrowsingEnabled = true
                        }
                        web.isFocusable = false
                        web.setDownloadListener { _, _, _, _, _ -> }
                        WebViewCompat.addWebMessageListener(web, "TelegramWebProxyNative", setOf(origin)) { source, message, sourceOrigin, mainFrame, _ ->
                            if (source === view && mainFrame && allowed(sourceOrigin) && allowedDocument(Uri.parse(source.url ?: ""))) {
                                val raw = message.data
                                if (raw != null && raw.length <= 1_400_000) {
                                    try {
                                        if (JSONObject(raw).optString("n") == nonce) {
                                            channel.invokeMethod("event", mapOf("generation" to generation, "kind" to "message", "message" to raw))
                                        }
                                    } catch (_: Exception) { fail() }
                                } else fail()
                            }
                        }
                        WebViewCompat.addDocumentStartJavaScript(web, script, setOf(origin))
                        web.webViewClient = object : WebViewClient() {
                            override fun shouldOverrideUrlLoading(v: WebView, request: WebResourceRequest): Boolean =
                                !request.isForMainFrame || !allowed(request.url) || request.url.toString() != initialUrl
                            override fun shouldInterceptRequest(v: WebView, request: WebResourceRequest): WebResourceResponse? =
                                if (allowed(request.url)) null else WebResourceResponse("text/plain", "utf-8", 403, "Blocked", emptyMap(), ByteArrayInputStream(byteArrayOf()))
                            override fun onPageStarted(v: WebView, url: String?, icon: android.graphics.Bitmap?) {
                                if (v === view && url != initialUrl) fail()
                            }
                            override fun onReceivedError(v: WebView, request: WebResourceRequest, error: WebResourceError) { if (v === view && request.isForMainFrame) fail() }
                            override fun onReceivedHttpError(v: WebView, request: WebResourceRequest, error: WebResourceResponse) { if (v === view && request.isForMainFrame && error.statusCode >= 400) fail() }
                            override fun onReceivedSslError(v: WebView, handler: SslErrorHandler, error: SslError) { handler.cancel(); if (v === view) fail() }
                            override fun onReceivedHttpAuthRequest(v: WebView, handler: HttpAuthHandler, host: String?, realm: String?) { handler.cancel(); if (v === view) fail() }
                            override fun onRenderProcessGone(v: WebView, detail: RenderProcessGoneDetail): Boolean { if (v === view) fail(); return true }
                        }
                        web.webChromeClient = object : WebChromeClient() {
                            override fun onPermissionRequest(request: PermissionRequest) { request.deny() }
                            override fun onGeolocationPermissionsShowPrompt(o: String?, callback: GeolocationPermissions.Callback) { callback.invoke(o, false, false) }
                            override fun onShowFileChooser(v: WebView?, callback: android.webkit.ValueCallback<Array<Uri>>, params: FileChooserParams?): Boolean { callback.onReceiveValue(null); return true }
                            override fun onCreateWindow(v: WebView?, dialog: Boolean, gesture: Boolean, message: android.os.Message?): Boolean = false
                            override fun onJsAlert(v: WebView?, u: String?, m: String?, r: JsResult): Boolean { r.cancel(); return true }
                            override fun onJsConfirm(v: WebView?, u: String?, m: String?, r: JsResult): Boolean { r.cancel(); return true }
                            override fun onJsPrompt(v: WebView?, u: String?, m: String?, d: String?, r: JsPromptResult): Boolean { r.cancel(); return true }
                        }
                        web.loadUrl(initialUrl)
                        result.success(null)
                    }
                    "send" -> {
                        val args = call.arguments as Map<*, *>
                        if ((args["generation"] as Number).toInt() == generation) {
                            val raw = args["message"] as String
                            check(raw.length <= 1_400_000)
                            val json = JSONObject(raw).toString()
                            view?.evaluateJavascript("window.__navoWebProxyReceive($json);", null)
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                if (call.method == "start" || call.method == "send") stop()
                result.error("web_proxy_unavailable", "WEB carrier unavailable", null)
            }
        }
    }
    private fun allowed(uri: Uri): Boolean = uri.scheme == "https" && uri.userInfo == null &&
        (uri.port == -1 || uri.port == 443) && "https://${uri.host?.lowercase()}" == origin
    private fun allowedDocument(uri: Uri): Boolean {
        val initial = Uri.parse(initialUrl)
        return allowed(uri) && uri.path == initial.path &&
            (uri.query == null || uri.query == initial.query) &&
            (uri.fragment == null || uri.fragment == initial.fragment)
    }
    private fun fail() {
        val g = generation
        stop()
        channel.invokeMethod("event", mapOf("generation" to g, "kind" to "failed"))
    }
    fun dispose() {
        probes.values.forEach { it.dispose() }
        probes.clear()
        stop()
        channel.setMethodCallHandler(null)
    }
    fun stop() {
        val old = view
        view = null
        if (old != null) {
            try { WebViewCompat.removeWebMessageListener(old, "TelegramWebProxyNative") } catch (_: Exception) {}
            old.stopLoading()
            old.destroy()
        }
        profile?.let { try { ProfileStore.getInstance().deleteProfile(it) } catch (_: Exception) {} }
        profile = null
    }
}
