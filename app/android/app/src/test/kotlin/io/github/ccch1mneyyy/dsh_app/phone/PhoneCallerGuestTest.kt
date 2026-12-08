package io.github.ccch1mneyyy.dsh_app.phone

import java.io.File
import java.nio.file.Files
import org.junit.Assert.*
import org.junit.Test

class PhoneCallerGuestTest {
    @Test fun onlyInstalledCallerPatchEnablesManagedStdioOptIn() {
        val root = Files.createTempDirectory("phone-caller-guest").toFile()
        try {
            val info = File(root, "etc/dsh-app/runtime.json")
            assertEquals(PhoneGuest.PATCH_YAML, PhoneGuest.patchYaml(root))
            info.parentFile.mkdirs()
            for (text in listOf("not json", "{}", "{\"dshPatches\":[\"unrelated.diff\"]}")) {
                info.writeText(text)
                assertEquals(PhoneGuest.PATCH_YAML, PhoneGuest.patchYaml(root))
            }
            info.writeText(Json.write(mapOf("dshPatches" to listOf(PhoneGuest.CALLER_PATCH))))
            PhoneGuest.writeFiles(root, "export const name = 'phone-skills-test';")
            val overlay = PhoneGuest.guestFile(root, PhoneGuest.PATCH).readText()
            assertEquals(PhoneGuest.PATCH_YAML + "        dshGoPhoneCaller: true\n" +
                "    - id: dsh-app-phone-skills\n      name: '" + PhoneGuest.SKILLS + "'\n", overlay)
            assertFalse(overlay.contains("dsh-agent-preset"))
            assertFalse(overlay.contains("dsh-go-diagnostics"))
            assertEquals(PhoneGuest.RELAY_JS, PhoneGuest.guestFile(root, PhoneGuest.RELAY).readText())
            assertEquals("export const name = 'phone-skills-test';", PhoneGuest.guestFile(root, PhoneGuest.SKILLS).readText())
        } finally {
            root.deleteRecursively()
        }
    }
}
