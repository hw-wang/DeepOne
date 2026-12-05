package io.github.ccch1mneyyy.dsh_app.icons

import android.content.Context
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import android.os.Build
import io.github.ccch1mneyyy.dsh_app.shortcuts.EntryActivity

/**
 * 首次启动请求桌面图标: asks the launcher once, on the first launch after install, to pin a
 * shortcut that opens the app (ShortcutManager.requestPinShortcut).
 *
 * - API 26+ only; older systems have no pin API and are skipped.
 * - The prefs flag is set after the first attempt (whether the user accepts or not), so the
 *   launcher dialog never comes back on later launches. A shortcut already pinned under
 *   [SHORTCUT_ID] (same install) is treated as done too.
 * - Nothing here needs a manifest permission: pinning is a request the launcher answers.
 * Called from MainActivity.onResume so the activity is in the foreground, which the API requires.
 */
internal object FirstLaunchPin {
    private const val PREFS = "dsh_first_launch"
    private const val KEY_DONE = "desktop_pin_requested"
    private const val SHORTCUT_ID = "deepone_desktop"
    private const val REQUEST_LABEL_MAX = 24

    fun maybeRequest(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val app = context.applicationContext
        val prefs = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (prefs.getBoolean(KEY_DONE, false)) return
        val manager = app.getSystemService(ShortcutManager::class.java) ?: return
        if (!manager.isRequestPinShortcutSupported) {
            prefs.edit().putBoolean(KEY_DONE, true).apply()
            return
        }
        try {
            if (manager.pinnedShortcuts.any { it.id == SHORTCUT_ID }) {
                prefs.edit().putBoolean(KEY_DONE, true).apply()
                return
            }
        } catch (_: Exception) {
        }
        val info = try {
            ShortcutInfo.Builder(app, SHORTCUT_ID)
                .setShortLabel(label(app))
                .setLongLabel(label(app))
                .apply { icon(app)?.let { setIcon(it) } }
                .setIntent(intentFor(app))
                .build()
        } catch (_: Exception) {
            prefs.edit().putBoolean(KEY_DONE, true).apply()
            return
        }
        try {
            manager.requestPinShortcut(info, null)
        } catch (_: Exception) {
            // Launcher refused or is missing its own permission: skip silently, never block launch.
        }
        prefs.edit().putBoolean(KEY_DONE, true).apply()
    }

    private fun label(context: Context): String =
        context.packageManager.getApplicationLabel(context.applicationInfo).toString()
            .take(REQUEST_LABEL_MAX)

    private fun icon(context: Context): Icon? =
        context.applicationInfo.icon.takeIf { it != 0 }
            ?.let { runCatching { Icon.createWithResource(context, it) }.getOrNull() }

    /** The activity the launcher opens; the launcher alias when one is enabled. */
    private fun intentFor(context: Context) =
        context.packageManager.getLaunchIntentForPackage(context.packageName)
            ?: EntryActivity.openApp(context)
}
