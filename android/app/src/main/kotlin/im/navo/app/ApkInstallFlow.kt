package im.navo.app

/** One user-initiated install, without holding a Flutter result across Settings. */
internal class ApkInstallFlow(
    private val exists: (String) -> Boolean,
    private val allowed: () -> Boolean,
    private val launchSettings: () -> Unit,
    private val launchInstaller: (String) -> Unit,
    private val finished: (Request, Outcome) -> Unit,
) {
    data class Request(val id: String, val path: String)
    data class Outcome(val status: String, val message: String? = null, val pendingInstall: Boolean = false) {
        fun toMap(): Map<String, Any?> = mapOf("status" to status, "message" to message, "pendingInstall" to pendingInstall)
    }
    class Failure(val status: String, message: String?) : RuntimeException(message)
    private var pending: Request? = null

    fun open(request: Request): Outcome {
        val previous = pending
        if (previous?.path == request.path) {
            // The Dart caller may have allocated a new ID for a repeated tap.
            pending = request
            if (previous.id != request.id) finished(previous, Outcome("cancelled"))
            return Outcome("opened", pendingInstall = true)
        }
        pending = null
        previous?.let { finished(it, Outcome("cancelled")) }
        return attempt {
            if (!exists(request.path)) return@attempt Outcome("missing")
            if (!allowed()) {
                pending = request
                // A new file selected while Settings is already open replaces
                // the pending file without stacking another Settings activity.
                if (previous == null) launchSettings()
                Outcome("opened", pendingInstall = true)
            } else {
                launchInstaller(request.path)
                Outcome("opened")
            }
        }.also { if (it.status != "opened") pending = null }
    }

    fun returnedFromSettings() {
        val request = pending ?: return
        pending = null // Consume before any external activity or callback.
        val outcome = attempt {
            if (!allowed()) Outcome("cancelled")
            else if (!exists(request.path)) Outcome("missing")
            else {
                launchInstaller(request.path)
                Outcome("opened")
            }
        }
        finished(request, outcome)
    }

    fun cancel() {
        val request = pending ?: return
        pending = null
        finished(request, Outcome("cancelled"))
    }

    private fun attempt(action: () -> Outcome): Outcome = try {
        action()
    } catch (error: Failure) {
        Outcome(error.status, error.message)
    } catch (error: SecurityException) {
        Outcome("permissionDenied", error.message)
    } catch (error: Exception) {
        Outcome("failed", error.message)
    }
}
