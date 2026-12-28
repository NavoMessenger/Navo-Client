package im.navo.app

import android.content.*
import android.content.pm.PackageManager
import android.os.*
import android.os.Process
import android.system.Os
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/** The sole data path is a terminal descriptor. No directories, tokens,
 * host environment variables, commands or account IDs are supplied at bind. */
class LinuxTerminalBridge(private val app: Context, engine: BinaryMessenger) {
    private val main = Handler(Looper.getMainLooper())
    private val channel = MethodChannel(engine, "navo/linux_terminal")
    private val io = Executors.newSingleThreadExecutor()
    private val pkg = "im.navo.linux"
    private var current: Link? = null

    private fun trusted(): Boolean = runCatching {
        val pm = app.packageManager
        val uid = pm.getApplicationInfo(pkg, 0).uid
        uid != Process.myUid() && pm.checkSignatures(Process.myUid(), uid) == PackageManager.SIGNATURE_MATCH
    }.getOrDefault(false)

    init {
        channel.setMethodCallHandler { call, result ->
            val key = call.argument<String>("session")
            val link = current?.takeIf { it.id == key }
            when (call.method) {
                "available" -> result.success(trusted())
                "open" -> {
                    if (!trusted() || key.isNullOrBlank()) {
                        result.error("missing", "Navo Linux", null)
                        return@setMethodCallHandler
                    }
                    if (current != null) {
                        result.error("busy", null, null)
                        return@setMethodCallHandler
                    }
                    val next = Link(key, result)
                    current = next
                    val intent = Intent().setClassName(pkg, "$pkg.TerminalService")
                    next.bound = runCatching { app.bindService(intent, next, Context.BIND_AUTO_CREATE) }.getOrDefault(false)
                    if (!next.bound) next.end()
                    else main.postDelayed({ if (next.pending != null) next.end() }, 15000)
                }
                "write" -> {
                    val bytes = call.argument<ByteArray>("data")
                    if (link != null && bytes != null && bytes.size <= 262144) link.write(bytes)
                    result.success(null)
                }
                "resize" -> {
                    val rows = call.argument<Int>("rows") ?: 24
                    val cols = call.argument<Int>("cols") ?: 80
                    link?.resize(rows,cols)
                    result.success(null)
                }
                "close" -> { link?.end(); result.success(null) }
                else -> result.notImplemented()
            }
        }
    }

    private inner class Link(val id: String, var pending: MethodChannel.Result?) : ServiceConnection {
        var bound = false
        @Volatile var closed = false
        @Volatile var master: ParcelFileDescriptor? = null
        @Volatile var remote: IBinder? = null

        private fun rpc(code: Int, rows: Int = 24, cols: Int = 80): ParcelFileDescriptor? {
            val data = Parcel.obtain()
            val reply = Parcel.obtain()
            try {
                data.writeInterfaceToken("im.navo.linux.v1")
                data.writeInt(rows)
                data.writeInt(cols)
                check(remote?.transact(code, data, reply, 0) == true)
                reply.readException()
                return if (code == 1) ParcelFileDescriptor.CREATOR.createFromParcel(reply) else null
            } finally { reply.recycle(); data.recycle() }
        }

        override fun onServiceConnected(name: ComponentName, binder: IBinder) {
            if (closed || name.packageName != pkg || !trusted()) { end(); return }
            remote = binder
            io.execute {
                val descriptor = runCatching { rpc(1) }.getOrNull()
                main.post {
                    if (closed || descriptor == null) {
                        descriptor?.close()
                        end()
                    } else {
                        master = descriptor
                        pending?.success(true)
                        pending = null
                        Thread({ read(descriptor) }, "NavoTerminal").start()
                    }
                }
            }
        }

        fun write(bytes: ByteArray) = io.execute {
            runCatching {
                val fd = master?.fileDescriptor ?: return@execute
                var at = 0
                while (!closed && at < bytes.size) {
                    val n = Os.write(fd, bytes, at, bytes.size - at)
                    if (n <= 0) break
                    at += n
                }
            }.onFailure { main.post { end() } }
        }

        fun resize(rows: Int, cols: Int) = io.execute {
            if (!closed && master != null) runCatching { rpc(2, rows, cols) }
        }

        private fun read(fd: ParcelFileDescriptor) {
            val buf = ByteArray(16384)
            val backlog = java.util.concurrent.Semaphore(8)
            runCatching {
                while (!closed) {
                    val count = Os.read(fd.fileDescriptor,buf,0,buf.size)
                    if (count <= 0) break
                    val chunk = buf.copyOf(count)
                    backlog.acquire()
                    main.post {
                        if (!closed) channel.invokeMethod("output", mapOf("session" to id, "data" to chunk))
                        backlog.release()
                    }
                }
            }
            main.post { end() }
        }

        override fun onServiceDisconnected(name: ComponentName) = end()
        override fun onBindingDied(name: ComponentName) = end()
        override fun onNullBinding(name: ComponentName) = end()

        fun end() {
            if (closed) return
            closed = true
            if (current === this) current = null
            pending?.error("unavailable", null, null)
            pending = null
            runCatching { master?.close() }
            if (bound) runCatching { app.unbindService(this) }
            channel.invokeMethod("exit", mapOf("session" to id))
        }
    }

    fun dispose() {
        current?.end()
        channel.setMethodCallHandler(null)
        io.shutdown()
    }
}
