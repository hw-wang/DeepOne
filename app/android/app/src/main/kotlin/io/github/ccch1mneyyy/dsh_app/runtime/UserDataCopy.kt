package io.github.ccch1mneyyy.dsh_app.runtime

import java.io.File
import java.io.IOException
import java.nio.file.Files

/**
 * Copies the user-data tree a previous version kept inside the private rootfs
 * out to shared storage. Pure java.io/nio, no Android APIs, so a JVM unit test
 * can drive every layout the guest produces.
 *
 * Two link flavours appear in a guest tree:
 *  - PRoot `--link2symlink`: the name is a symlink to a guest-absolute
 *    `/root/.l2s/...` path (the real data lives at that path inside the rootfs).
 *  - tawcroot hard-link emulation: the name is a symlink whose target is the
 *    opaque literal `tawcroot:link:<token>`; the data lives at
 *    `<rootfs>/../tawcroot/link/<token>` (a sibling of the rootfs).
 * Both must be read through the rootfs and copied as bytes; copying the link
 * itself yields an empty or dangling entry on shared storage.
 */
object UserDataCopy {
    /** Maximum length of a symlink chain we are willing to follow. */
    private const val MAX_HOPS = 8

    /**
     * Resolves [file] to the concrete file or directory that holds its bytes.
     * Returns null when a link cannot be resolved (missing target/object).
     */
    fun resolveGuestLink(rootfs: File, file: File): File? {
        val rootPath = rootfs.canonicalPath
        var current = file
        repeat(MAX_HOPS) {
            if (!Files.isSymbolicLink(current.toPath())) return current
            val value = runCatching { Files.readSymbolicLink(current.toPath()).toString() }.getOrNull() ?: return null
            if (value.startsWith(TawcrootLinks.PREFIX)) {
                val token = value.removePrefix(TawcrootLinks.PREFIX)
                // tawcroot tokens are decimal inode numbers, optionally `-<k>`.
                if (token.isEmpty() || token.any { it !in '0'..'9' && it != '-' }) return null
                val objectPath = File(TawcrootLinks.storeOf(rootfs), "link/$token")
                if (!objectPath.exists()) return null
                current = objectPath
                return@repeat
            }
            val next = when {
                !value.startsWith("/") -> current.parentFile?.resolve(value)
                value == rootPath || value.startsWith("$rootPath/") -> File(value)
                else -> File(rootPath + value)
            } ?: return null
            if (!next.exists()) return null
            current = next
        }
        return null
    }

    /**
     * Counts files and bytes below [file], resolving guest links. A tawcroot
     * token link whose store object is gone is a real loss (not a dangling user
     * symlink), so it fails the migration instead of silently counting zero.
     */
    fun countTree(rootfs: File, file: File): Pair<Long, Long> {
        val target = resolveGuestLink(rootfs, file)
        if (target == null) {
            if (isUnresolvedTokenLink(file)) throw IOException("tawcroot link object missing: ${file.name}")
            return 0L to 0L
        }
        if (target.isFile) return 1L to target.length()
        var files = 0L
        var bytes = 0L
        target.listFiles()?.forEach { child ->
            val (f, b) = countTree(rootfs, child)
            files += f
            bytes += b
        }
        return files to bytes
    }

    /** Copies the resolved tree of [from] into [to], creating regular files. */
    fun copyTree(rootfs: File, from: File, to: File) {
        val source = resolveGuestLink(rootfs, from)
        if (source == null) {
            if (isUnresolvedTokenLink(from)) throw IOException("tawcroot link object missing: ${from.name}")
            return
        }
        if (source.isFile) {
            to.parentFile?.mkdirs()
            source.inputStream().use { input -> to.outputStream().use { output -> input.copyTo(output) } }
            return
        }
        to.mkdirs()
        source.listFiles()?.forEach { child -> copyTree(rootfs, child, File(to, child.name)) }
    }

    private fun isUnresolvedTokenLink(file: File): Boolean = try {
        Files.isSymbolicLink(file.toPath()) &&
            Files.readSymbolicLink(file.toPath()).toString().startsWith(TawcrootLinks.PREFIX)
    } catch (_: Exception) {
        false
    }
}
