package io.github.ccch1mneyyy.dsh_app.runtime

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.Settings

/**
 * Optional access to the phone's shared storage from the Linux environment.
 *
 * With targetSdk 28 the app keeps legacy external storage, so the classic
 * READ/WRITE_EXTERNAL_STORAGE grant is enough; "All files access" is the fallback
 * for devices that don't honour legacy mode.
 */
object PhoneStorage {
    /** Guest path the phone's internal storage appears at. */
    const val GUEST_PATH = "/sdcard"

    fun hostRoot(): String = Environment.getExternalStorageDirectory().absolutePath // /storage/emulated/0

    fun isGranted(context: Context): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && Environment.isExternalStorageManager()) return true
        val write = context.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED
        if (!write) return false
        // Legacy view: the permission really grants file-path access to shared storage.
        return Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || Environment.isExternalStorageLegacy()
    }

    fun status(context: Context): Map<String, Any?> = mapOf(
        "granted" to isGranted(context),
        "permission" to (context.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED),
        "legacy" to (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || Environment.isExternalStorageLegacy()),
        "guestPath" to GUEST_PATH,
        "hostPath" to hostRoot(),
    )

    /** proot `-b` values: the phone's storage at /sdcard, plus /storage for absolute paths apps share. */
    fun binds(): List<String> {
        // Skip the mount rather than fail the launch when the path isn't readable.
        if (!java.io.File(hostRoot()).canRead()) return emptyList()
        return listOf("${hostRoot()}:$GUEST_PATH", "/storage")
    }

    /** `/root/手机存储` → `/sdcard` inside the rootfs, present only while the mode is on. */
    fun syncShortcut(rootfs: java.io.File, enabled: Boolean) {
        // l10n:keep guest filesystem path
        val link = java.io.File(rootfs, "root/手机存储")
        try {
            val info = android.system.Os.lstat(link.path)
            if (!enabled && android.system.OsConstants.S_ISLNK(info.st_mode) &&
                android.system.Os.readlink(link.path) == GUEST_PATH) {
                link.delete()
            }
            return
        } catch (_: Exception) {
            // absent
        }
        if (enabled) runCatching { android.system.Os.symlink(GUEST_PATH, link.path) }
    }

    /** Opens the system "All files access" page for this app (Android 11+). */
    fun allFilesAccessIntent(context: Context): Intent? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return null
        return Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, Uri.parse("package:${context.packageName}"))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    }

    // ---- User data on shared storage: attachments / sessions / workspace ----

    /**
     * Shared-storage root for the user's own files. Outside the app's private
     * directory, so an uninstall keeps it; `.nomedia` keeps it out of galleries.
     */
    fun userDataRoot(): java.io.File = java.io.File(hostRoot(), "DeepOne")

    /** App-managed output folder: AI deliverables, scanned by [FilesPlugin.listOutputs]. */
    fun appDownloadRoot(): java.io.File = java.io.File(userDataRoot(), "Download")

    /** Legacy shared-storage output folders, relative to the storage root; merged into [appDownloadRoot]. */
    val LEGACY_OUTPUT_DIRS = listOf("Download/DSH-Go", "Download/DSH", "Download/DeepOne")

    /** Marker written once the legacy output folders have been merged into [appDownloadRoot]. */
    fun outputsMigrated(context: Context): Boolean =
        java.io.File(context.filesDir, "runtime/path-layout-v2.migrated").isFile

    /** Shared subdirectory -> guest path inside the rootfs. Also the tawcroot bind whitelist. */
    internal val userDataMap: List<Pair<String, String>> = listOf(
        "attachments" to "/root/.dsh/attachments",
        "sessions" to "/root/.dsh/sessions",
        "archived-sessions" to "/root/.dsh/archived-sessions",
        "workspace" to "/root/workspace",
    )

    fun userDataGuests(): Set<String> = userDataMap.map { it.second }.toSet()

    /** proot `-b host:guest` values for user data; only valid once [prepareUserData] returned true. */
    fun userDataBinds(): List<String> =
        userDataMap.map { (name, guest) -> "${java.io.File(userDataRoot(), name).absolutePath}:$guest" }

    /**
     * Creates the shared directories and the guest mount points, then copies the
     * data a previous version kept in the private rootfs across, once.
     *
     * Every directory is copied and counted first; only when all of them match are
     * the private copies removed. A failure anywhere returns false with every
     * private copy intact, and the caller then skips the binds so the guest keeps
     * using the private copy exactly as before.
     */
    fun prepareUserData(context: Context, rootfs: java.io.File): Boolean = try {
        val root = userDataRoot()
        check(root.isDirectory || root.mkdirs()) { "cannot create ${root.absolutePath}" }
        val download = appDownloadRoot()
        check(download.isDirectory || download.mkdirs()) { "cannot create ${download.absolutePath}" }
        // Users may delete this; it is recreated (no media scan either way without it).
        java.io.File(root, ".nomedia").let { if (!it.exists()) it.writeText("") }
        val marker = java.io.File(context.filesDir, "runtime/userdata.migrated")
        val migrated = marker.isFile
        val copied = mutableListOf<java.io.File>()
        for ((name, guestPath) in userDataMap) {
            val host = java.io.File(root, name)
            val guest = java.io.File(rootfs, guestPath.removePrefix("/"))
            check(host.isDirectory || host.mkdirs()) { "cannot create ${host.absolutePath}" }
            check(guest.isDirectory || guest.mkdirs()) { "cannot create ${guest.absolutePath}" }
            if (migrated) continue
            // Nothing to move, or a previous run already published this directory.
            if (host.list()?.isNotEmpty() == true) continue
            if (guest.list()?.isNotEmpty() != true) continue
            val (sourceFiles, sourceBytes) = UserDataCopy.countTree(rootfs, guest)
            UserDataCopy.copyTree(rootfs, guest, host)
            val (copiedFiles, copiedBytes) = UserDataCopy.countTree(rootfs, host)
            check(sourceFiles == copiedFiles && sourceBytes == copiedBytes) { "copy of $name did not match" }
            copied += guest
        }
        if (!migrated) {
            // Every copy is verified: the shared copy is the authority, the private one retires.
            for (guest in copied) guest.listFiles()?.forEach { it.deleteRecursively() }
            marker.parentFile?.mkdirs()
            marker.writeText(System.currentTimeMillis().toString())
        }
        true
    } catch (_: Exception) {
        false
    }

    /**
     * One-time, idempotent merge of the legacy public-Download folders
     * (`DSH-Go`, `DSH`, `DeepOne`) into [appDownloadRoot]. Source files are kept
     * on any failure; the marker is written only after every folder is done.
     * Failures are logged by the caller and retried on the next start.
     */
    fun migrateLegacyOutputs(context: Context): Boolean {
        if (!isGranted(context)) return false
        if (outputsMigrated(context)) return true
        return try {
            val hostRoot = java.io.File(hostRoot())
            val targetRoot = appDownloadRoot()
            check(targetRoot.isDirectory || targetRoot.mkdirs()) { "cannot create ${targetRoot.absolutePath}" }
            var complete = true
            for (relative in LEGACY_OUTPUT_DIRS) {
                val source = java.io.File(hostRoot, relative)
                if (!source.exists()) continue
                if (source.isFile) {
                    if (!moveFile(source, java.io.File(targetRoot, renamedOutput(source.name)))) complete = false
                    continue
                }
                if (!migrateTree(source, source, targetRoot)) complete = false
                if (source.list()?.isEmpty() == true) source.delete()
            }
            if (complete) {
                val marker = java.io.File(context.filesDir, "runtime/path-layout-v2.migrated")
                marker.parentFile?.mkdirs()
                marker.writeText(System.currentTimeMillis().toString())
            }
            complete
        } catch (_: Exception) {
            false
        }
    }

    /** App-generated names that change as their files move. */
    private fun renamedOutput(name: String): String = when {
        name.startsWith("dsh-go-diagnostics-") -> "deepone-diagnostics-" + name.removePrefix("dsh-go-diagnostics-")
        name == "dsh-phone-self-check.md" -> "deepone-phone-self-check.md"
        else -> name
    }

    private fun migrateTree(sourceRoot: java.io.File, dir: java.io.File, targetRoot: java.io.File): Boolean {
        val children = dir.listFiles() ?: return false
        var ok = true
        for (child in children) {
            if (!child.name.startsWith(".")) {
                if (child.isDirectory) {
                    if (!migrateTree(sourceRoot, child, targetRoot)) ok = false
                } else if (child.isFile) {
                    val relative = child.relativeTo(sourceRoot)
                    val parent = relative.parentFile
                    val name = renamedOutput(relative.name)
                    val target = if (parent == null) java.io.File(targetRoot, name)
                    else java.io.File(java.io.File(targetRoot, parent.path), name)
                    if (!moveFile(child, target)) ok = false
                } else {
                    ok = false
                }
            } else if (child.isFile && child.name == ".nomedia") {
                child.delete()
            } else {
                ok = false
            }
        }
        if (ok && dir != sourceRoot && dir.list()?.isEmpty() == true) dir.delete()
        return ok
    }

    private fun moveFile(source: java.io.File, target: java.io.File): Boolean = try {
        target.parentFile?.let { if (!it.isDirectory && !it.mkdirs()) return false }
        when {
            target.exists() && sameContent(source, target) -> source.delete()
            target.exists() -> place(source, uniqueFile(target))
            else -> place(source, target)
        }
    } catch (_: Exception) {
        false
    }

    /** Moves [source] to [target], which must not exist; deletes [source] only after [target] is verified. */
    private fun place(source: java.io.File, target: java.io.File): Boolean {
        if (source.renameTo(target)) return true
        val temp = java.io.File(target.parentFile, ".${target.name}.dsh-tmp")
        return try {
            source.inputStream().use { input -> temp.outputStream().use { out -> input.copyTo(out) } }
            if (temp.length() != source.length() || !temp.renameTo(target)) {
                temp.delete()
                return false
            }
            source.delete()
        } catch (_: Exception) {
            temp.delete()
            false
        }
    }

    private fun sameContent(a: java.io.File, b: java.io.File): Boolean {
        if (a.length() != b.length()) return false
        return try {
            a.inputStream().buffered().use { x ->
                b.inputStream().buffered().use { y ->
                    val bx = ByteArray(8192)
                    val by = ByteArray(8192)
                    while (true) {
                        val nx = x.read(bx)
                        if (nx < 0) break
                        var read = 0
                        while (read < nx) {
                            val n = y.read(by, read, nx - read)
                            if (n < 0) return false
                            read += n
                        }
                        if (!bx.copyOf(nx).contentEquals(by.copyOf(nx))) return false
                    }
                    y.read() < 0
                }
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun uniqueFile(target: java.io.File): java.io.File {
        val name = target.name
        val dir = target.parentFile ?: return target
        val dot = name.lastIndexOf('.').takeIf { it > 0 } ?: name.length
        val stem = name.substring(0, dot)
        val ext = name.substring(dot)
        var n = 2
        var candidate = target
        while (candidate.exists()) candidate = java.io.File(dir, "$stem ($n)$ext").also { n++ }
        return candidate
    }
}
