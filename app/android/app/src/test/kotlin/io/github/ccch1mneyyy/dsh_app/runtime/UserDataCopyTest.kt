package io.github.ccch1mneyyy.dsh_app.runtime

import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.Paths
import org.junit.After
import org.junit.Assert.*
import org.junit.Test

/**
 * The user-data migration used to copy a tawcroot token link as an empty
 * directory because it never followed the link to its store object. These
 * tests pin the two on-disk link layouts so that regression cannot return.
 */
class UserDataCopyTest {
    private val base: File = kotlin.io.path.createTempDirectory("user-data-copy").toFile()

    @After fun cleanup() {
        base.deleteRecursively()
    }

    /** `distros/x/{rootfs,tawcroot}`: tawcroot's store is a sibling of the rootfs. */
    private fun runtime(): Pair<File, File> {
        val dir = File(base, "distros/x")
        val rootfs = File(dir, "rootfs").apply { mkdirs() }
        val store = File(dir, "tawcroot/link").apply { mkdirs() }
        return rootfs to store
    }

    private fun tokenLink(name: File, token: String) {
        name.parentFile.mkdirs()
        Files.createSymbolicLink(name.toPath(), Paths.get("${TawcrootLinks.PREFIX}$token"))
    }

    @Test fun tokenLinkCopiesObjectBytesAsFile() {
        val (rootfs, store) = runtime()
        File(store, "12345").writeText("BACKUP-BYTES")
        val session = File(rootfs, "root/.dsh/sessions/session-a")
        File(session, "session.v4.jsonl.zstd").writeText("PRIMARY")
        tokenLink(File(session, "session.v4.jsonl.zstd.bak-20261210"), "12345")

        val out = File(base, "out")
        UserDataCopy.copyTree(rootfs, session, out)

        val copied = File(out, "session.v4.jsonl.zstd.bak-20261210")
        assertTrue("a token link must become a regular file, not a directory", copied.isFile)
        assertEquals("BACKUP-BYTES", copied.readText())
        assertEquals("PRIMARY", File(out, "session.v4.jsonl.zstd").readText())
    }

    @Test fun chainedTokenObjectResolves() {
        val (rootfs, store) = runtime()
        File(store, "777").writeText("REAL")
        Files.createSymbolicLink(File(store, "888").toPath(), Paths.get("${TawcrootLinks.PREFIX}777"))
        val session = File(rootfs, "root/.dsh/sessions/session-b")
        tokenLink(File(session, "data"), "888")

        val resolved = UserDataCopy.resolveGuestLink(rootfs, File(session, "data"))
        assertNotNull(resolved)
        assertEquals("REAL", resolved!!.readText())
    }

    @Test fun prunedGuestAbsoluteLinkCopiesInsideRootfs() {
        val (rootfs, _) = runtime()
        val real = File(rootfs, "root/.l2s/session.v4.jsonl.zstd").apply { parentFile.mkdirs() }
        real.writeText("L2S")
        val session = File(rootfs, "root/.dsh/sessions/session-c")
        session.mkdirs()
        Files.createSymbolicLink(
            File(session, "session.v4.jsonl.zstd").toPath(),
            Paths.get("/root/.l2s/session.v4.jsonl.zstd"),
        )

        val out = File(base, "out")
        UserDataCopy.copyTree(rootfs, session, out)
        assertEquals("L2S", File(out, "session.v4.jsonl.zstd").readText())
    }

    @Test fun missingTokenObjectFailsInsteadOfCountingZero() {
        val (rootfs, _) = runtime()
        val session = File(rootfs, "root/.dsh/sessions/session-d")
        tokenLink(File(session, "lost"), "404")

        assertThrows(IOException::class.java) { UserDataCopy.countTree(rootfs, session) }
        assertThrows(IOException::class.java) { UserDataCopy.copyTree(rootfs, session, File(base, "out")) }
    }

    @Test fun danglingUserSymlinkIsSkippedQuietly() {
        val (rootfs, _) = runtime()
        val session = File(rootfs, "root/.dsh/sessions/session-e")
        File(session, "keep.txt").apply { parentFile.mkdirs() }.writeText("KEEP")
        Files.createSymbolicLink(File(session, "gone").toPath(), Paths.get("does-not-exist"))

        val (files, _) = UserDataCopy.countTree(rootfs, session)
        assertEquals(1L, files)
        val out = File(base, "out")
        UserDataCopy.copyTree(rootfs, session, out)
        assertEquals("KEEP", File(out, "keep.txt").readText())
        assertFalse(File(out, "gone").exists())
    }

    @Test fun countMatchesAfterCopyForNestedTree() {
        val (rootfs, store) = runtime()
        File(store, "42").writeText("0123456789")
        val tree = File(rootfs, "root/workspace")
        File(tree, "sub").mkdirs()
        File(tree, "a.txt").writeText("hello")
        File(tree, "sub/b.txt").writeText("world!")
        tokenLink(File(tree, "sub/linked"), "42")

        val (files, bytes) = UserDataCopy.countTree(rootfs, tree)
        assertEquals(4L, files)
        assertEquals(("hello".length + "world!".length + 10).toLong(), bytes)

        val out = File(base, "out")
        UserDataCopy.copyTree(rootfs, tree, out)
        val (copiedFiles, copiedBytes) = UserDataCopy.countTree(rootfs, out)
        assertEquals(files, copiedFiles)
        assertEquals(bytes, copiedBytes)
        assertEquals("0123456789", File(out, "sub/linked").readText())
    }
}
