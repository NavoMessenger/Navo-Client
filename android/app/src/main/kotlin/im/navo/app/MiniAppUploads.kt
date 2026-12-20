package im.navo.app

import android.app.Activity
import android.content.ClipData
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** One pending system picker per Activity. Only return user-selected content URIs. */
internal class MiniAppUploads(private val host: Activity) {
    private var pending: MethodChannel.Result? = null
    private var multiple = false
    private var capture: Pair<File, Uri>? = null

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "choose") return result.notImplemented()
        if (pending != null || host.isFinishing || host.isDestroyed) return result.success(emptyList<String>())
        pending = result
        multiple = call.argument<Boolean>("multiple") == true
        try {
            val types = call.argument<List<String>>("types").orEmpty().mapNotNull { value ->
                if (value.startsWith(".")) MimeTypeMap.getSingleton()
                    .getMimeTypeFromExtension(value.drop(1)) else value
            }.distinct()
            val kind = call.argument<String>("capture")
            if (kind == "image" || kind == "video") {
                try {
                    launchCamera(kind == "video")
                    return
                } catch (_: Exception) {
                    discardCapture()
                }
            }
            if (tryPhotoPicker(types)) return
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = types.singleOrNull() ?: "*/*"
                if (types.size > 1) putExtra(Intent.EXTRA_MIME_TYPES, types.toTypedArray())
                putExtra(Intent.EXTRA_ALLOW_MULTIPLE, multiple)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            host.startActivityForResult(intent, REQUEST)
        } catch (_: Exception) {
            cancel()
        }
    }

    // Prefer Android's permission-free gallery for visual inputs. DocumentsUI
    // preserves mixed file filters and also works without a photo picker.
    private fun tryPhotoPicker(types: List<String>): Boolean {
        if (Build.VERSION.SDK_INT < 33) return false
        val both = types.toSet() == setOf("image/*", "video/*")
        val mime = types.singleOrNull()
        if (!both && mime?.startsWith("image/") != true && mime?.startsWith("video/") != true) {
            return false
        }
        return try {
            val intent = Intent(MediaStore.ACTION_PICK_IMAGES).apply {
                if (!both) type = mime
                if (multiple) putExtra(MediaStore.EXTRA_PICK_IMAGES_MAX, MediaStore.getPickImagesMaxLimit())
            }
            host.startActivityForResult(intent, REQUEST)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun launchCamera(video: Boolean) {
        val file = File.createTempFile("miniapp-", if (video) ".mp4" else ".jpg", host.cacheDir)
        val uri = FileProvider.getUriForFile(host, "${host.packageName}.fileProvider.com.crazecoder.openfile", file)
        capture = file to uri
        val intent = Intent(if (video) MediaStore.ACTION_VIDEO_CAPTURE else MediaStore.ACTION_IMAGE_CAPTURE).apply {
            putExtra(MediaStore.EXTRA_OUTPUT, uri)
            clipData = ClipData.newRawUri("output", uri)
            addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        host.startActivityForResult(intent, REQUEST)
    }

    fun handleResult(request: Int, code: Int, data: Intent?): Boolean {
        if (request != REQUEST) return false
        val reply = pending ?: return true
        pending = null
        val selected = linkedSetOf<String>()
        try {
            if (code == Activity.RESULT_OK) {
                val output = capture
                if (output != null && output.first.length() > 0) {
                    selected.add(output.second.toString())
                    capture = null // WebView reads it asynchronously from the app cache.
                } else {
                    fun add(uri: Uri?) {
                        if (uri == null || uri.scheme != "content" || (!multiple && selected.isNotEmpty())) return
                        // A third-party picker must not hand back this app's private providers.
                        val authority = uri.authority?.substringAfterLast('@') ?: return
                        val provider = host.packageManager.resolveContentProvider(authority, 0) ?: return
                        if (provider.applicationInfo.uid == host.applicationInfo.uid) return
                        selected.add(uri.toString())
                    }
                    add(data?.data)
                    data?.clipData?.let { clip ->
                        for (i in 0 until clip.itemCount) add(clip.getItemAt(i).uri)
                    }
                }
            }
        } catch (_: Exception) {
            selected.clear()
        } finally {
            discardCapture()
            reply.success(selected.toList())
        }
        return true
    }

    private fun discardCapture() {
        capture?.first?.delete()
        capture = null
    }

    fun cancel() {
        discardCapture()
        pending?.success(emptyList<String>())
        pending = null
    }

    private companion object {
        const val REQUEST = 0x4A73
    }
}
