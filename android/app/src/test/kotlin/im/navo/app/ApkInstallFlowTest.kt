package im.navo.app

import org.junit.Assert.*
import org.junit.Test

class ApkInstallFlowTest {
    private class Harness {
        var permitted = true
        var fileExists = true
        var settings = 0
        val installs = mutableListOf<String>()
        val events = mutableListOf<Pair<ApkInstallFlow.Request, ApkInstallFlow.Outcome>>()
        var installFailure: Exception? = null
        val flow = ApkInstallFlow(
            exists = { fileExists }, allowed = { permitted },
            launchSettings = { settings++ },
            launchInstaller = { installFailure?.let { throw it }; installs.add(it) },
            finished = { request, outcome -> events.add(request to outcome) },
        )
        fun open(id: String = "a", path: String = "/cache/hash") = flow.open(ApkInstallFlow.Request(id, path))
    }

    @Test fun authorizedOpensInstallerDirectly() {
        val h = Harness()
        assertEquals("opened", h.open().status)
        assertEquals(listOf("/cache/hash"), h.installs)
        assertEquals(0, h.settings)
    }
    @Test fun authorizationReturnContinuesExactlyOnce() {
        val h = Harness(); h.permitted = false
        assertTrue(h.open().pendingInstall)
        assertEquals(1, h.settings)
        assertTrue(h.installs.isEmpty())
        h.permitted = true
        h.flow.returnedFromSettings(); h.flow.returnedFromSettings()
        assertEquals(1, h.installs.size)
        assertEquals("opened", h.events.single().second.status)
    }
    @Test fun deniedReturnDoesNotReopenSettingsOrInstall() {
        val h = Harness(); h.permitted = false; h.open()
        h.flow.returnedFromSettings(); h.flow.returnedFromSettings()
        assertEquals(1, h.settings)
        assertTrue(h.installs.isEmpty())
        assertEquals("cancelled", h.events.single().second.status)
    }
    @Test fun repeatTapsAndReplacementUseOnlyLatestRequest() {
        val h = Harness(); h.permitted = false
        h.open(); h.open("b"); h.open("c", "/cache/new")
        assertEquals(1, h.settings)
        h.permitted = true; h.flow.returnedFromSettings()
        assertEquals(listOf("/cache/new"), h.installs)
        assertEquals("c", h.events.last().first.id)
    }
    @Test fun missingFileOnReturnReportsErrorOnce() {
        val h = Harness(); h.permitted = false; h.open()
        h.fileExists = false; h.permitted = true
        h.flow.returnedFromSettings(); h.flow.returnedFromSettings()
        assertEquals("missing", h.events.single().second.status)
        assertTrue(h.installs.isEmpty())
    }
    @Test fun missingFileInitiallyDoesNotLaunchSettings() {
        val h = Harness(); h.fileExists = false; h.permitted = false
        assertEquals("missing", h.open().status)
        assertEquals(0, h.settings)
    }
    @Test fun installerUnavailableMapsInitialAndDelayedFailure() {
        val h = Harness(); h.installFailure = ApkInstallFlow.Failure("noApp", "no installer")
        assertEquals("noApp", h.open().status)
        h.permitted = false; h.open("b")
        h.permitted = true; h.flow.returnedFromSettings()
        assertEquals("noApp", h.events.single().second.status)
    }
    @Test fun destroyedActivityDropsPendingRequest() {
        val h = Harness(); h.permitted = false; h.open()
        h.flow.cancel(); h.permitted = true; h.flow.returnedFromSettings()
        assertTrue(h.installs.isEmpty())
        assertEquals("cancelled", h.events.single().second.status)
        val replacement = Harness(); replacement.flow.returnedFromSettings()
        assertTrue(replacement.installs.isEmpty())
    }
    @Test fun settingsLaunchFailureClearsPendingRequest() {
        var attempts = 0
        val events = mutableListOf<ApkInstallFlow.Outcome>()
        val flow = ApkInstallFlow(exists = { true }, allowed = { false },
            launchSettings = { attempts++; throw ApkInstallFlow.Failure("noApp", "settings missing") },
            launchInstaller = { fail("Must not install") }, finished = { _, result -> events.add(result) })
        assertEquals("noApp", flow.open(ApkInstallFlow.Request("a", "/apk")).status)
        flow.returnedFromSettings()
        assertTrue(events.isEmpty())
        assertEquals("noApp", flow.open(ApkInstallFlow.Request("b", "/apk")).status)
        assertEquals(2, attempts)
    }
    @Test fun securityRestrictionsAreNotSuccessfulInstalls() {
        val h = Harness(); h.installFailure = SecurityException("blocked")
        assertEquals("permissionDenied", h.open().status)
    }
}
