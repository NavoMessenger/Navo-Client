package im.navo.app

import org.junit.Assert.*
import org.junit.Test

class CallScreenFramesTest {
    @Test fun aStaticScreenIsSentOnlyAfterJoining() {
        val frames = CallScreenFrames()
        val sent = mutableListOf<Pair<Byte, Long>>()
        frames.offer(byteArrayOf(1), 10)
        frames.offer(byteArrayOf(2), 20)
        frames.publish { bytes, timestamp -> sent.add(bytes.first() to timestamp) }
        assertEquals(listOf(2.toByte() to 20L), sent)
        frames.offer(byteArrayOf(3), 30)
        assertEquals(listOf(2.toByte() to 20L, 3.toByte() to 30L), sent)
    }

    @Test fun cancellingBeforeOrAfterTheFirstFrameDiscardsFurtherFrames() {
        for (pending in listOf(false, true)) {
            val frames = CallScreenFrames()
            frames.offer(byteArrayOf(1), 10)
            var sent = 0
            if (!pending) frames.publish { _, _ -> sent++ }
            frames.close()
            if (pending) frames.publish { _, _ -> sent++ }
            frames.offer(byteArrayOf(2), 20)
            assertEquals(if (pending) 0 else 1, sent)
        }
    }

    @Test fun remoteStopBlocksLateFramesUntilCameraOrScreenResumes() {
        val sources = DirectVideoSources()
        assertFalse(sources.blocked)
        assertFalse(sources.update(screen = false, active = true))
        assertFalse(sources.update(screen = true, active = true))
        assertFalse(sources.update(screen = false, active = false))
        assertTrue(sources.update(screen = true, active = false))
        assertTrue(sources.blocked)
        assertFalse(sources.update(screen = true, active = false))
        assertFalse(sources.update(screen = true, active = true))
        assertFalse(sources.blocked)
    }
}
