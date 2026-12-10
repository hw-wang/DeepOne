package io.github.ccch1mneyyy.dsh_app.runtime

import android.content.Context
import java.io.File
import java.io.InputStream
import org.json.JSONObject
import org.tukaani.xz.SeekableFileInputStream
import org.tukaani.xz.SeekableInputStream

data class RuntimeArchive(
    val asset: String,
    val bytes: Long,
    val sha256: String?,
    val uncompressedBytes: Long,
)

/**
 * Where the runtime bundle (manifest.json + archives) is read from.
 *
 * A thin APK carries no runtime of its own: the bundle is a device-local
 * directory, `/product/deeppad` on a factory image or `/sdcard/DeepOne/runtime`
 * for adb push. A normal build still bundles it as assets, which is the last
 * resort (release, development machines).
 */
sealed class RuntimeSource {
    abstract val label: String
    abstract fun manifestText(): String
    abstract fun open(name: String): InputStream
    /** Compressed size, or -1 when it cannot be known up front (compressed asset). */
    abstract fun length(name: String): Long
    abstract fun seekable(name: String): SeekableInputStream

    class Dir(val dir: File) : RuntimeSource() {
        override val label: String = dir.absolutePath
        private fun file(name: String) = File(dir, name)
        override fun manifestText(): String = file("manifest.json").readText()
        override fun open(name: String): InputStream = file(name).inputStream()
        override fun length(name: String): Long = file(name).length()
        override fun seekable(name: String): SeekableInputStream = SeekableFileInputStream(file(name))
    }

    class Assets(private val context: Context) : RuntimeSource() {
        override val label: String = "assets"
        private fun asset(name: String) = "${RuntimeManifest.ASSET_DIR}/$name"
        override fun manifestText(): String =
            context.assets.open(asset("manifest.json")).bufferedReader().use { it.readText() }
        override fun open(name: String): InputStream =
            context.assets.open(asset(name), android.content.res.AssetManager.ACCESS_STREAMING)
        override fun length(name: String): Long = try {
            context.assets.openFd(asset(name)).use { it.length }
        } catch (_: Exception) {
            -1L // compressed asset; fall back to the manifest
        }
        override fun seekable(name: String): SeekableInputStream =
            AssetSeekableInputStream(context.assets.openFd(asset(name)))
    }

    companion object {
        /** Device-local bundle directories, in order: the factory image, then shared storage. */
        private val DIRS = listOf("/product/deeppad", "/sdcard/DeepOne/runtime")

        fun resolve(context: Context): RuntimeSource {
            for (path in DIRS) {
                val dir = File(path)
                if (File(dir, "manifest.json").isFile) return Dir(dir)
            }
            return Assets(context)
        }
    }
}

/**
 * Describes the Linux runtime this app runs (manifest.json, written by
 * runtime/build-runtime.sh). Read from [RuntimeSource]: the device's own copy on
 * a thin build, the APK's assets otherwise.
 */
data class RuntimeManifest(
    val runtimeVersion: String,
    val abi: String,
    /** Legacy rootfs, or base followed by engine. Upgrades only need the final archive. */
    val archives: List<RuntimeArchive>,
    val dshVersion: String,
    val nodeVersion: String,
    /** proot argv template; placeholders are expanded by [LaunchSpec]. */
    val launchArgv: List<String>,
    val launchEnv: Map<String, String>,
    val raw: JSONObject,
    /** Where this manifest came from (see [RuntimeSource]); shown in the runtime log. */
    val sourceLabel: String = "bundled",
) {
    fun archivesForInstall(hasRootfs: Boolean): List<RuntimeArchive> =
        if (hasRootfs) archives.takeLast(1) else archives

    companion object {
        const val ASSET_DIR = "runtime"

        fun load(context: Context, source: RuntimeSource = RuntimeSource.resolve(context)): RuntimeManifest =
            fromJson(JSONObject(source.manifestText())).copy(sourceLabel = source.label)

        internal fun fromJson(json: JSONObject): RuntimeManifest {
            val schema = try { if (json.has("schema")) json.getInt("schema") else 1 }
                catch (_: Exception) { throw RuntimeUpgradeBlocked("manifest") }
            if (schema == 1 && json.has("layers")) throw RuntimeUpgradeBlocked("manifest")
            val archives = when (schema) {
                1 -> listOf(RuntimeArchive(json.getString("rootfs"), json.optLong("rootfsBytes", -1L),
                    json.optString("rootfsSha256").ifEmpty { null }, json.optLong("uncompressedBytes", -1L)))
                2 -> try {
                    require(!json.has("rootfs") && !json.has("rootfsSha256") && !json.has("rootfsFormat"))
                    val abi = json.getString("abi")
                    require(abi in listOf("arm64-v8a", "x86_64"))
                    val layers = json.getJSONObject("layers")
                    listOf("base", "engine").map { name ->
                        val layer = layers.getJSONObject(name)
                        val digest = layer.getString("sha256")
                        val tarDigest = layer.getString("tarSha256")
                        RuntimeArchive(layer.getString("asset"), layer.getLong("bytes"),
                            digest, layer.getLong("uncompressedBytes")).also {
                            require(it.bytes > 0 && it.uncompressedBytes >= 0 &&
                                layer.getLong("tarBytes") >= 0 &&
                                it.asset in listOf("$name-$abi.tar.xz", "$name-$abi.tar.gz") &&
                                listOf(digest, tarDigest).all { hash -> hash.matches(Regex("[0-9a-f]{64}")) })
                        }
                    }
                } catch (_: Exception) {
                    throw RuntimeUpgradeBlocked("manifest")
                }
                else -> throw RuntimeUpgradeBlocked("manifest")
            }
            val launch = json.optJSONObject("launch") ?: JSONObject()
            val argvJson = launch.optJSONArray("argv")
            val argv = if (argvJson != null) List(argvJson.length()) { argvJson.getString(it) } else emptyList()
            val envJson = launch.optJSONObject("env") ?: JSONObject()
            val env = envJson.keys().asSequence().associateWith { envJson.getString(it) }
            return RuntimeManifest(
                runtimeVersion = json.getString("runtimeVersion"),
                abi = json.optString("abi"),
                archives = archives,
                dshVersion = json.optString("dshVersion"),
                nodeVersion = json.optString("nodeVersion"),
                launchArgv = argv,
                launchEnv = env,
                raw = json,
            )
        }
    }
}
