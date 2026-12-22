package im.navo.app

import org.junit.Assert.assertEquals
import org.junit.Test

class UpdateInstallSourceTest {
    @Test fun distinguishesStoreRecordsFromOrdinaryApkOpens() {
        assertEquals("play", UpdateInstallSource.classify("com.android.vending", true, false))
        assertEquals("other", UpdateInstallSource.classify("com.huawei.appmarket", false, false))
        assertEquals("other", UpdateInstallSource.classify("new.store", true, false))
        assertEquals("file", UpdateInstallSource.classify("com.android.packageinstaller", false, false))
        assertEquals("file", UpdateInstallSource.classify(null, false, true))
        assertEquals("unknown", UpdateInstallSource.classify(null, false, false))
        assertEquals("unknown", UpdateInstallSource.classify("browser", false, false))
    }
}
