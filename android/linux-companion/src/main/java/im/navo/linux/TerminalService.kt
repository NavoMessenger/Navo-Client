package im.navo.linux

import android.app.Service
import android.content.Intent
import android.content.pm.PackageManager
import android.os.*
import android.os.Process
import android.system.Os
import java.io.File
import java.util.zip.ZipInputStream

/** A separate package/UID is the security boundary. The host grants no mounts,
 * URI permissions, credentials or network permission to this offline terminal. */
class TerminalService : Service() {
    private var pid = 0
    private var master: ParcelFileDescriptor? = null
    private val gate = Any()
    @Volatile private var bound = false

    private val api = object : Binder() {
        override fun onTransact(code: Int, data: Parcel, reply: Parcel?, flags: Int): Boolean {
            if (code !in 1..3 || reply == null) return super.onTransact(code, data, reply, flags)
            data.enforceInterface("im.navo.linux.v1")
            val caller = getCallingUid()
            val pm = packageManager
            if (caller == Process.myUid() || pm.getPackagesForUid(caller)?.contains("im.navo.app") != true ||
                pm.checkSignatures(caller, Process.myUid()) != PackageManager.SIGNATURE_MATCH)
                throw SecurityException("Untrusted client")
            synchronized(gate) {
                check(bound)
                when (code) {
                    1 -> {
                        check(master == null && pid == 0)
                        val fd = open(data.readInt(), data.readInt())
                        reply.writeNoException()
                        fd.writeToParcel(reply, 0)
                    }
                    2 -> {
                        master?.let { PtyJni.setPtyWindowSize(it.fd, data.readInt().coerceIn(2,512),
                            data.readInt().coerceIn(2,512)) }
                        reply.writeNoException()
                    }
                    3 -> {
                        closeTerminal()
                        reply.writeNoException()
                    }
                }
            }
            return true
        }
    }

    // Never follow links created by a previous guest, even during cleanup.
    private fun remove(file: File) {
        if (java.nio.file.Files.isDirectory(file.toPath(), java.nio.file.LinkOption.NOFOLLOW_LINKS)) {
            file.listFiles()?.forEach { remove(it) }
        }
        java.nio.file.Files.deleteIfExists(file.toPath())
    }

    private fun unpack(root: File) {
        val links = mutableListOf<Pair<File,String>>()
        ZipInputStream(assets.open("alpine.zip")).use { zip ->
            while (true) {
                val entry = zip.nextEntry ?: break
                val target = File(root, entry.name.substringAfter('/'))
                check(target.canonicalPath.startsWith(root.canonicalPath + "/"))
                target.parentFile!!.mkdirs()
                when (entry.name.substringBefore('/')) {
                    "dir" -> target.mkdirs()
                    "link" -> links += target to zip.readBytes().toString(Charsets.UTF_8)
                    "file", "bin" -> {
                        target.outputStream().use { zip.copyTo(it) }
                        if (entry.name.startsWith("bin/")) target.setExecutable(true)
                    }
                    else -> error("Invalid entry")
                }
            }
        }
        for ((target, link) in links) Os.symlink(link, target.path)
    }

    private fun open(rows: Int, cols: Int): ParcelFileDescriptor {
        val work = File(noBackupFilesDir, "terminal")
        remove(work)
        val root = File(work, "alpine")
        val tmp = File(work, "tmp")
        check(root.mkdirs() && tmp.mkdir())
        unpack(root)
        val libs = File(applicationInfo.nativeLibraryDir)
        File(libs,"libtalloc.so").copyTo(File(tmp,"libtalloc.so.2"))
        val child = IntArray(1)
        val fd = PtyJni.createSubprocess(File(libs,"libproot_exec.so").path, work.path,
            arrayOf("--root-id", "--link2symlink", "--kill-on-exit", "-r", root.path,
                "-w", "/root", "-b", "/dev", "-b", "/proc", "/usr/bin/env", "-i",
                "HOME=/root", "PATH=/usr/local/bin:/usr/bin:/bin:/sbin:/usr/sbin",
                "TERM=xterm-256color", "LANG=C.UTF-8", "/bin/sh", "-i"),
            arrayOf("LD_LIBRARY_PATH=$tmp:$libs", "TMPDIR=$tmp", "PROOT_TMP_DIR=$tmp",
                "PROOT_LOADER=$libs/libproot_loader.so"), child, rows.coerceIn(2,512), cols.coerceIn(2,512))
        check(fd >= 0 && child[0] > 0)
        val session = ParcelFileDescriptor.adoptFd(fd)
        pid = child[0]
        master = session
        Thread {
            PtyJni.waitFor(child[0])
            synchronized(gate) {
                if (pid == child[0]) {
                    pid = 0
                    session.close()
                    master = null
                    runCatching { remove(work) }
                }
            }
        }.start()
        return session
    }

    private fun closeTerminal() {
        master?.close()
        master = null
        if (pid > 0) runCatching { Os.kill(pid, android.system.OsConstants.SIGTERM) }
    }

    override fun onBind(intent: Intent): IBinder { bound = true; return api }
    override fun onUnbind(intent: Intent): Boolean {
        bound = false
        Thread { synchronized(gate) { if (!bound) closeTerminal() } }.start()
        return false
    }
}
