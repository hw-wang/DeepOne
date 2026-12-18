package io.github.ccch1mneyyy.dsh_app.runtime

import org.junit.Assert.*
import org.junit.Test

class EnginePowerPolicyTest {
    @Test fun idleEngineReleasesTheWakeLock() {
        assertFalse(EnginePowerPolicy.holdWakeLock(
            installing = false,
            starting = false,
            resident = false,
            turnRunning = false,
            phoneTaskRunning = false,
        ))
    }

    @Test fun eachActiveReasonHoldsTheWakeLock() {
        assertTrue(EnginePowerPolicy.holdWakeLock(false, true, false, false, false))
        assertTrue(EnginePowerPolicy.holdWakeLock(false, false, true, false, false))
        assertTrue(EnginePowerPolicy.holdWakeLock(false, false, false, true, false))
        assertTrue(EnginePowerPolicy.holdWakeLock(false, false, false, false, true))
        assertTrue(EnginePowerPolicy.holdWakeLock(true, false, false, false, false))
    }

    @Test fun powerModeDefaultsToEcoAndOnlyAcceptsResident() {
        assertEquals("eco", EnginePowerPolicy.normalizeMode(null))
        assertEquals("eco", EnginePowerPolicy.normalizeMode(""))
        assertEquals("eco", EnginePowerPolicy.normalizeMode("unknown"))
        assertEquals("resident", EnginePowerPolicy.normalizeMode("resident"))
        assertEquals("eco", EnginePowerPolicy.normalizeMode("eco"))
    }
}
