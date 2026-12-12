package im.navo.app

import android.content.Intent
import org.junit.Assert.*
import org.junit.Test

class LauncherTaskPolicyTest {
    @Test fun launcherFlagsCannotCreateDocumentsOrHideTheMainTask() {
        val flags = LauncherTaskPolicy.mainFlags(
            Intent.FLAG_ACTIVITY_NEW_DOCUMENT or Intent.FLAG_ACTIVITY_MULTIPLE_TASK or
                Intent.FLAG_ACTIVITY_CLEAR_TASK or Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS or
                Intent.FLAG_ACTIVITY_RETAIN_IN_RECENTS or Intent.FLAG_ACTIVITY_LAUNCH_ADJACENT or
                Intent.FLAG_GRANT_READ_URI_PERMISSION,
        )
        assertEquals(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or
            Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_GRANT_READ_URI_PERMISSION, flags)
    }

    @Test fun emptyOldMainAndEveryIconAliasAreRemovable() {
        for (entry in listOf("MainActivity", "LauncherActivity", "MainActivityDefault",
            "MainActivityWhite", "MainActivityBlue", "MainActivityPurple", "MainActivityPixel")) {
            assertTrue(LauncherTaskPolicy.isObsoleteEntry("im.navo.app", "im.navo.app.$entry", 0))
        }
    }

    @Test fun nonEmptyTasksIncludingAnInflightLauncherArePreserved() {
        for (root in listOf("MainActivity", "MainActivityDefault", "LauncherActivity")) {
            for (count in listOf(1, 2)) {
                assertFalse(LauncherTaskPolicy.isObsoleteEntry("im.navo.app", "im.navo.app.$root", count))
            }
        }
    }

    @Test fun unknownRootsAreNeverRemoved() {
        assertFalse(LauncherTaskPolicy.isObsoleteEntry("im.navo.app", "com.other.MainActivity", 0))
        assertFalse(LauncherTaskPolicy.isObsoleteEntry("im.navo.app", null, 0))
        assertFalse(LauncherTaskPolicy.isObsoleteEntry("im.navo.app", "im.navo.app.CallActivity", 0))
    }
}
