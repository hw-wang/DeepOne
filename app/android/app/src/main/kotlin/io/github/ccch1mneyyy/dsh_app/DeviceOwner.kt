package io.github.ccch1mneyyy.dsh_app

import android.app.admin.DeviceAdminReceiver
import android.app.admin.DevicePolicyManager
import android.content.ComponentName
import android.content.Context

/**
 * Device-owner helpers for factory-provisioned pads.
 *
 * On a factory-reset device with no accounts, provisioning sets this app as
 * device owner (`adb shell dpm set-device-owner
 * io.deeppad.deepone/.DeviceOwnerReceiver`). A device owner cannot be
 * uninstalled, and [DeviceOwner.blockUninstallIfOwner] additionally blocks
 * uninstalling the package from Settings, so the device keeps its
 * READ_DEVICE_IDENTIFIERS app op and app data through upgrades: only in-place
 * updates (`adb install -r`, in-app updater) are possible. On ordinary
 * installs this does nothing.
 */
class DeviceOwnerReceiver : DeviceAdminReceiver()

object DeviceOwner {
    private fun admin(context: Context) =
        ComponentName(context, DeviceOwnerReceiver::class.java)

    /** Blocks uninstalling this package when we are the device owner. */
    fun blockUninstallIfOwner(context: Context): Boolean {
        val dpm = context.getSystemService(Context.DEVICE_POLICY_SERVICE) as? DevicePolicyManager
            ?: return false
        if (!dpm.isDeviceOwnerApp(context.packageName)) return false
        return try {
            dpm.setUninstallBlocked(admin(context), context.packageName, true)
            true
        } catch (_: Throwable) {
            false
        }
    }
}
