package io.github.ccch1mneyyy.dsh_app.runtime

/**
 * Whether the local engine holds a partial wake lock. Pure decision, no Android
 * state: installing, starting, the user's 常驻 mode, a running session, or a
 * running phone-control task. Charging and screen state do not hold it.
 */
object EnginePowerPolicy {
    const val MODE_ECO = "eco"
    const val MODE_RESIDENT = "resident"

    fun normalizeMode(value: String?): String = if (value == MODE_RESIDENT) MODE_RESIDENT else MODE_ECO

    fun holdWakeLock(
        installing: Boolean,
        starting: Boolean,
        resident: Boolean,
        turnRunning: Boolean,
        phoneTaskRunning: Boolean,
    ): Boolean = installing || starting || resident || turnRunning || phoneTaskRunning
}
