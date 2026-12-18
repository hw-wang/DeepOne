package io.github.ccch1mneyyy.dsh_app.runtime

import io.github.ccch1mneyyy.dsh_app.files.GuestFiles
import java.io.File
import java.nio.file.Files
import java.security.MessageDigest
import org.json.JSONObject

/**
 * 历史兼容：dsh-app → deepone 改名迁移（只做一次）。
 * 旧版 rootfs 的 /etc/dsh-app/runtime.json 等路径必须迁移到新路径后，
 * 引擎升级才能读取旧版本信息并完成升级。
 */
private fun migrateLegacyLayout(rootfs: File) {
    if (!rootfs.isDirectory) return
    val pairs = listOf(
        "opt/dsh-app" to "opt/deepone",
        "etc/dsh-app" to "etc/deepone",
        "var/lib/dsh-app" to "var/lib/deepone",
        "etc/profile.d/dsh-app.sh" to "etc/profile.d/deepone.sh",
        "root/.dsh/dsh-app" to "root/.dsh/deepone",
    )
    for ((oldRel, newRel) in pairs) {
        val old = File(rootfs, oldRel)
        val new = File(rootfs, newRel)
        if (!old.exists() || new.exists()) continue
        new.parentFile?.mkdirs()
        if (!old.renameTo(new)) {
            runCatching {
                old.copyRecursively(new, overwrite = false)
                old.deleteRecursively()
            }
        }
    }
    rewriteLegacyRuntimeInfo(File(rootfs, "etc/deepone/runtime.json"))
}

/** 旧 runtime.json 的 upgrade.paths 仍是 dsh-app 路径；改写成新路径，否则升级校验会拒绝。 */
private fun rewriteLegacyRuntimeInfo(file: File) {
    if (!file.isFile) return
    val json = runCatching { JSONObject(file.readText()) }.getOrNull() ?: return
    val upgrade = json.optJSONObject("upgrade") ?: return
    val paths = upgrade.optJSONArray("paths") ?: return
    val rewritten = org.json.JSONArray()
    val map = mapOf(
        "opt/dsh-app" to "opt/deepone",
        "etc/dsh-app" to "etc/deepone",
        "etc/profile.d/dsh-app.sh" to "etc/profile.d/deepone.sh",
        "var/lib/dsh-app" to "var/lib/deepone",
    )
    for (i in 0 until paths.length()) {
        val path = paths.optString(i)
        rewritten.put(map[path] ?: path)
    }
    upgrade.put("paths", rewritten)
    file.writeText(json.toString())
}

internal fun checkEngineCompatibility(
    baseDir: File, raw: JSONObject, version: String, abi: String,
    payloadTree: File = File(baseDir, "staging"),
): EngineUpgradeSpec {
    val rootfs = File(baseDir, "rootfs")
    if (Files.isSymbolicLink(rootfs.toPath()) || File(baseDir, "home.carry").exists()) {
        throw RuntimeUpgradeBlocked("legacy_interrupted")
    }
    migrateLegacyLayout(rootfs)
    val next = parseUpgrade(raw)
    val shipped = readRuntimeInfo(payloadTree)
    if (parseUpgrade(shipped) != next || shipped.optString("runtimeVersion") != version) {
        throw RuntimeUpgradeBlocked("manifest")
    }
    val base = if (raw.optInt("schema", 1) == 2) {
        parseBaseCompatibility(raw).also {
            if (parseBaseCompatibility(shipped) != it) throw RuntimeUpgradeBlocked("manifest")
        }
    } else null
    val previous = readRuntimeInfo(rootfs)
    if (File(baseDir, "rootfs.old").exists()) {
        // Legacy activation wrote this marker after restoring home and syncing data,
        // before deleting rootfs.old. A matching marker leaves only retired-tree cleanup.
        val committed = runCatching { File(baseDir, "rootfs.version").readText() }.getOrNull()
        if (committed.isNullOrEmpty() || committed != previous.optString("runtimeVersion")) {
            throw RuntimeUpgradeBlocked("legacy_interrupted")
        }
        File(baseDir, "rootfs.old").deleteRecursivelySafely()
    }
    if (previous.optString("abi") != abi || shipped.optString("abi") != abi ||
        osIdentity(rootfs) != (base?.osRelease ?: osIdentity(payloadTree))) throw RuntimeUpgradeBlocked("base")
    if (previous.has("upgrade")) {
        if (parseUpgrade(previous).baseId != next.baseId) throw RuntimeUpgradeBlocked("base")
    } else {
        // One-time adoption of old bundles. Do not infer compatibility just
        // from rNN or Node versions. Keep Python and all user pip packages.
        if (previous.optString("ubuntuVersion") != next.ubuntuVersion ||
            !(if (base != null) matchesPython(rootfs, base.python3Sha256) else samePython(rootfs, payloadTree))) {
            throw RuntimeUpgradeBlocked("base")
        }
    }
    return next
}

/** Both layers have been extracted; verify their shared base identity before the first activation. */
internal fun checkLayeredFirstInstall(tree: File, raw: JSONObject, version: String, abi: String) {
    val shipped = readRuntimeInfo(tree)
    if (parseUpgrade(shipped) != parseUpgrade(raw) || shipped.optString("runtimeVersion") != version) {
        throw RuntimeUpgradeBlocked("manifest")
    }
    val base = parseBaseCompatibility(raw)
    if (parseBaseCompatibility(shipped) != base) throw RuntimeUpgradeBlocked("manifest")
    if (shipped.optString("abi") != abi || osIdentity(tree) != base.osRelease) {
        throw RuntimeUpgradeBlocked("base")
    }
    val pythonMatches = if (base.python3Sha256 != null) matchesPython(tree, base.python3Sha256)
        else !Files.exists(File(tree, "opt/python/bin/python3").toPath(), java.nio.file.LinkOption.NOFOLLOW_LINKS)
    if (!pythonMatches) throw RuntimeUpgradeBlocked("base")
}

private data class BaseCompatibility(val osRelease: List<String>, val python3Sha256: String?)

private fun parseBaseCompatibility(raw: JSONObject): BaseCompatibility = try {
    val base = raw.getJSONObject("baseCompatibility")
    if (base.getInt("schema") != 1 || !base.has("python3Sha256")) throw RuntimeUpgradeBlocked("manifest")
    val os = base.getJSONObject("osRelease")
    val python = if (base.isNull("python3Sha256")) null else base.getString("python3Sha256")
    if (python != null && !python.matches(Regex("[0-9a-f]{64}"))) throw RuntimeUpgradeBlocked("manifest")
    BaseCompatibility(listOf(os.getString("ID"), os.getString("VERSION_ID")), python)
} catch (_: Exception) {
    throw RuntimeUpgradeBlocked("manifest")
}

private fun readRuntimeInfo(tree: File): JSONObject = try {
    // An existing image may still hold a tawc backup token before any new launch.
    val file = File(tree, "etc/deepone/runtime.json").takeIf { it.isFile }
        ?: GuestFiles.resolve(tree, "/etc/deepone/runtime.json", PhoneStorage.GUEST_PATH)
        ?: throw RuntimeUpgradeBlocked("manifest")
    JSONObject(file.readText())
} catch (_: Exception) {
    throw RuntimeUpgradeBlocked("manifest")
}

private fun parseUpgrade(json: JSONObject): EngineUpgradeSpec = try {
    val upgrade = json.getJSONObject("upgrade")
    if (upgrade.getInt("schema") != 1) throw RuntimeUpgradeBlocked("manifest")
    val paths = upgrade.getJSONArray("paths")
    EngineUpgradeSpec(upgrade.getString("baseId"), upgrade.getString("ubuntuVersion"),
        List(paths.length()) { paths.getString(it) }).also { it.validate() }
} catch (_: Exception) {
    throw RuntimeUpgradeBlocked("manifest")
}

private fun osIdentity(tree: File): List<String> = try {
    val file = File(tree, "etc/os-release").takeIf { it.isFile }
        ?: io.github.ccch1mneyyy.dsh_app.files.GuestFiles.resolve(
            tree, "/etc/os-release", PhoneStorage.GUEST_PATH,
        )
        ?: throw RuntimeUpgradeBlocked("base")
    val rows = file.readLines()
    listOf("ID", "VERSION_ID").map { key ->
        rows.single { it.startsWith("$key=") }.substringAfter('=').trim().trim('"', '\'')
    }
} catch (_: Exception) {
    throw RuntimeUpgradeBlocked("base")
}

private fun pythonDigest(tree: File): List<Byte> {
    val hash = MessageDigest.getInstance("SHA-256")
    File(tree, "opt/python/bin/python3").inputStream().use { input ->
        val buffer = ByteArray(65536)
        while (true) {
            val count = input.read(buffer)
            if (count < 0) break
            hash.update(buffer, 0, count)
        }
    }
    return hash.digest().toList()
}

private fun samePython(old: File, next: File): Boolean = try {
    pythonDigest(old) == pythonDigest(next)
} catch (_: Exception) { false }

private fun matchesPython(tree: File, expected: String?): Boolean = try {
    expected != null && pythonDigest(tree).joinToString("") { "%02x".format(it) } == expected
} catch (_: Exception) { false }

