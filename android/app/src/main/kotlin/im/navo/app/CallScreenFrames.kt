package im.navo.app

/** A static projection may only produce one frame before the presentation connects. */
internal class CallScreenFrames {
    private var pending: ByteArray? = null
    private var timestampMs = 0L
    private var sink: ((ByteArray, Long) -> Unit)? = null
    private var closed = false

    @Synchronized fun offer(bytes: ByteArray, timestampMs: Long) {
        if (closed) return
        val send = sink
        if (send != null) send(bytes, timestampMs)
        else {
            pending = bytes
            this.timestampMs = timestampMs
        }
    }

    @Synchronized fun publish(send: (ByteArray, Long) -> Unit) {
        if (closed) return
        sink = send
        pending?.let { send(it, timestampMs) }
        pending = null
    }

    @Synchronized fun close() {
        closed = true
        sink = null
        pending = null
    }
}

/** Camera and screen share the P2P playback slot. Access under the preview lock. */
internal class DirectVideoSources {
    private var cameraActive = false
    private var screenActive = false
    var blocked = false
        private set

    /** Returns true only on a transition to no active video source. */
    fun update(screen: Boolean, active: Boolean): Boolean {
        if (screen) screenActive = active else cameraActive = active
        val wasBlocked = blocked
        blocked = !cameraActive && !screenActive
        return blocked && !wasBlocked
    }
}
