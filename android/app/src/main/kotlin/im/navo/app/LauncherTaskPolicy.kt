package im.navo.app

import android.content.Intent

/** Routing/upgrade policy, independent of a running Activity or Flutter engine. */
internal object LauncherTaskPolicy {
    fun mainFlags(flags: Int): Int {
        val unwanted = Intent.FLAG_ACTIVITY_MULTIPLE_TASK or
            Intent.FLAG_ACTIVITY_NEW_DOCUMENT or Intent.FLAG_ACTIVITY_CLEAR_TASK or
            Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS or Intent.FLAG_ACTIVITY_RETAIN_IN_RECENTS or
            Intent.FLAG_ACTIVITY_LAUNCH_ADJACENT
        return (flags and unwanted.inv()) or Intent.FLAG_ACTIVITY_NEW_TASK or
            Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
    }

    fun isObsoleteEntry(
        packageName: String,
        rootClass: String?,
        activityCount: Int,
    ): Boolean {
        val launchers = setOf(
            "$packageName.LauncherActivity", "$packageName.MainActivityDefault",
            "$packageName.MainActivityWhite", "$packageName.MainActivityBlue",
            "$packageName.MainActivityPurple", "$packageName.MainActivityPixel",
        )
        if (rootClass !in launchers && rootClass != "$packageName.MainActivity") return false
        // Old versions can leave an empty MainActivity or alias task behind.
        // Even a single launcher Activity may still be forwarding a notification
        // or link. Only completely empty history records are safe to remove.
        return activityCount == 0
    }
}
