#!/usr/bin/env bash
# Install a built DeepOne APK with `adb install -r` and grant the device
# verification and shared-storage permissions/app ops. Run after every install
# (factory line, reprovisioning, local upgrade); never use `adb uninstall` + install.
#
#   tooling/install-apk.sh                    release APK, the one connected device
#   tooling/install-apk.sh -s SERIAL          pick a device
#   tooling/install-apk.sh --device-owner     also make the app device owner (fresh/factory-reset device)
#   tooling/install-apk.sh path/to/app.apk    install another built APK
#
# Why: on Android 16 `Build.getSerial()` is gated by the system app op
# READ_DEVICE_IDENTIFIERS (default deny). It is not a manifest permission and
# the APK cannot grant it; without it the app cannot read the hardware serial
# and device verification fails. `adb install -r` keeps app data and existing
# app ops; reinstalling after an uninstall clears the app op, so this script
# sets it again (idempotent) and verifies the result. --device-owner makes the
# app the device owner so it cannot be uninstalled (upgrades only).
#
# Every runtime permission / app op the Pad needs is granted here so the app
# starts with them already on (no permission dialog): shared storage, device
# serial, notifications, calendar, camera, location, secure settings, usage
# stats, install packages. Shared storage holds sessions/attachments/workspace
# in /sdcard/DeepOne; without it the runtime cannot mount them and old
# conversations look missing.
set -euo pipefail

ROOT=$(CDPATH= cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
PKG=io.deeppad.deepone
ADMIN="$PKG/io.github.ccch1mneyyy.dsh_app.DeviceOwnerReceiver"
APK="$ROOT/app/build/app/outputs/flutter-apk/app-arm64-release.apk"

usage() { sed -n '2,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }
die() { echo "install-apk: $*" >&2; exit 1; }

serial='' owner=0
while (($#)); do
  case "$1" in
    -s) serial=${2:?-s needs a serial}; shift 2 ;;
    --device-owner) owner=1; shift ;;
    -h | --help) usage; exit 0 ;;
    -*) usage >&2; die "unknown option: $1" ;;
    *) APK=$1; shift ;;
  esac
done

[[ -f $APK ]] || die "APK not found: $APK"
command -v adb >/dev/null || die "adb not found"

phone() {
  if [[ -n $serial ]]; then adb -s "$serial" "$@"; else adb "$@"; fi
}

if [[ -z $serial ]]; then
  mapfile -t devices < <(adb devices | tr -d '\r' | awk 'NR > 1 && $2 == "device" { print $1 }')
  ((${#devices[@]} == 1)) || die "expected exactly one device, found ${#devices[@]}; pass -s SERIAL"
  serial=${devices[0]}
fi

phone install -r "$APK"
phone shell appops set "$PKG" READ_DEVICE_IDENTIFIERS allow
state=$(phone shell appops get "$PKG" READ_DEVICE_IDENTIFIERS | tr -d '\r')
case "$state" in
  *allow*) echo "install-apk: ok on $serial ($state)" ;;
  *) die "READ_DEVICE_IDENTIFIERS is not allow on $serial: $state" ;;
esac

# Pre-grant every runtime permission and app op the app can normally ask for at
# runtime, so a provisioned Pad never shows a permission dialog:
#   storage: DeepOne/sessions, attachments, workspace, all-files mode
#   notifications, calendar, camera, location (foreground/background), secure
#   settings (a11y auto-restore), usage stats, install packages (self-update).
PERMISSIONS=(
  READ_EXTERNAL_STORAGE
  WRITE_EXTERNAL_STORAGE
  POST_NOTIFICATIONS
  READ_CALENDAR
  CAMERA
  ACCESS_COARSE_LOCATION
  ACCESS_BACKGROUND_LOCATION
  WRITE_SECURE_SETTINGS
)
APP_OPS=(
  READ_DEVICE_IDENTIFIERS
  MANAGE_EXTERNAL_STORAGE
  GET_USAGE_STATS
  REQUEST_INSTALL_PACKAGES
)
for perm in "${PERMISSIONS[@]}"; do
  phone shell pm grant "$PKG" "android.permission.$perm"
done
for op in "${APP_OPS[@]}"; do
  phone shell appops set "$PKG" "$op" allow
done

perms=$(phone shell dumpsys package "$PKG" | tr -d '\r')
for perm in "${PERMISSIONS[@]}"; do
  case "$perms" in
    *"android.permission.$perm: granted=true"*) ;;
    *) die "$perm is not granted on $serial" ;;
  esac
done
for op in "${APP_OPS[@]}"; do
  state=$(phone shell appops get "$PKG" "$op" | tr -d '\r')
  case "$state" in
    *allow*) ;;
    *) die "$op is not allow on $serial: $state" ;;
  esac
done
echo "install-apk: all permissions and app ops ok on $serial"

if ((owner)); then
  phone shell dpm set-device-owner "$ADMIN"
  phone shell dpm list-owners
fi
