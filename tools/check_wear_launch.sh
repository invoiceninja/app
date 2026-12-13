#!/usr/bin/env bash
# Starts the Wear OS app's release build (R8 included) on a Wear OS emulator
# and fails if it crashes, ANRs or shows an R8 symptom (docs/watch-apps.md §
# The Wear OS app).
#
#   tools/check_wear_launch.sh <apk> [out-dir]
#
# Run by ci.yaml's `wear-smoke` job inside reactivecircus/android-emulator-
# runner with an android-wear image. There is no phone, so the app shows its
# first state (Looking for your phone); the point is everything that runs as
# it starts: the activity and Compose, the tile service (added and shown
# through the emulator's debug surface), the complication service bound by
# the system, the notification channels and the alarm. Steps:
#   1. A cold launch, the screen drawn.
#   2. Home and back, in the same process.
#   3. The tile added and shown, its service bound in the app's process.
#   4. A force-stop, then a cold launch again.
# Writes logcat, screenshots and summary.txt to out-dir.
set -euo pipefail

apk="${1:?usage: tools/check_wear_launch.sh <apk> [out-dir]}"
out="${2:-wear-smoke}"
settle="${WEAR_SMOKE_SETTLE_SECONDS:-15}"

pkg=com.invoiceninja.admin
pkg_re='com\.invoiceninja\.admin'
activity="$pkg/com.invoiceninja.admin.wear.MainActivity"
tile="$pkg/com.invoiceninja.admin.wear.tile.TimerTileService"

mkdir -p "$out"
log="$out/logcat.txt"
summary="$out/summary.txt"
: >"$summary"

ok() {
  echo "ok: $*"
  echo "ok: $*" >>"$summary"
}
note() {
  echo "note: $*"
  echo "note: $*" >>"$summary"
}

dump() {
  adb logcat -d -v threadtime >"$log" || true
}

fail() {
  echo "FAIL: $*" | tee -a "$summary" >&2
  dump
  grep -E "AndroidRuntime|ANR in|FATAL" "$log" | tail -40 >&2 || true
  exit 1
}

crashes() {
  dump
  grep -E "AndroidRuntime: Process: ${pkg_re}[,:]|ANR in $pkg_re|>>> ${pkg_re}[: ]|am_(crash|anr): \[[^]]*$pkg_re" "$log" || true
  # R8 symptoms in the app's own lines.
  local pid
  pid="$(adb shell pidof "$pkg" 2>/dev/null | tr -d '\r' || true)"
  if [[ -n "$pid" ]]; then
    grep -E " $pid +[0-9]+ [VDIWEF] " "$log" |
      grep -E 'FATAL EXCEPTION|ClassNotFoundException|NoClassDefFoundError|NoSuchMethodError|NoSuchFieldError|AbstractMethodError|IncompatibleClassChangeError' || true
  fi
}

check() {
  local step="$1"
  local found
  found="$(crashes)"
  [[ -z "$found" ]] || fail "$step: $found"
  adb shell pidof "$pkg" >/dev/null 2>&1 || fail "$step: the app's process is gone"
  ok "$step"
}

shot() {
  adb exec-out screencap -p >"$out/$1.png" || note "no screenshot for $1"
}

adb wait-for-device
adb shell 'while [[ -z "$(getprop sys.boot_completed)" ]]; do sleep 1; done'
adb logcat -c || true

adb install -r -g "$apk" >/dev/null || fail "install"
ok "installed $(basename "$apk")"
# The notification prompt would cover the first screen.
adb shell pm grant "$pkg" android.permission.POST_NOTIFICATIONS 2>/dev/null || true

# 1. Cold launch.
adb shell am start -W -n "$activity" >/dev/null || fail "launch"
sleep "$settle"
adb shell dumpsys activity activities | grep -q "topResumedActivity.*$pkg_re" ||
  adb shell dumpsys activity activities | grep -q "mResumedActivity.*$pkg_re" ||
  fail "cold launch: the activity is not on top"
shot 1-cold-launch
check "cold launch"

# 2. Home and back.
adb shell input keyevent KEYCODE_HOME
sleep 3
adb shell am start -W -n "$activity" >/dev/null || fail "relaunch"
sleep 5
shot 2-back
check "home and back"

# 3. The tile, through the Wear emulator's debug surface (absent on some
# images: noted, not failed).
if adb shell am broadcast -a com.google.android.wearable.app.DEBUG_SURFACE --es operation add-tile --ecn component "$tile" 2>&1 | grep -q "result=1\|Broadcast completed"; then
  adb shell am broadcast -a com.google.android.wearable.app.DEBUG_SURFACE --es operation show-tile --ei index 0 >/dev/null 2>&1 || true
  sleep 8
  shot 3-tile
  check "tile added and shown"
  adb shell am broadcast -a com.google.android.wearable.app.DEBUG_SURFACE --es operation clear-tiles >/dev/null 2>&1 || true
else
  note "no debug surface on this image: the tile was not added"
  adb shell am start -W -n "$activity" >/dev/null || true
fi

# 4. Force-stop, cold launch again.
adb shell am force-stop "$pkg"
sleep 2
adb shell am start -W -n "$activity" >/dev/null || fail "launch after force-stop"
sleep "$settle"
shot 4-cold-again
check "cold launch after a force-stop"

# The system's own exit records.
adb shell dumpsys activity exit-info "$pkg" >"$out/exit-info.txt" 2>/dev/null || true
bad="$(grep -E 'reason=[0-9]+ \((CRASH|CRASH_NATIVE|ANR|INITIALIZATION_FAILURE)\)' "$out/exit-info.txt" || true)"
[[ -z "$bad" ]] || fail "exit records: $bad"
ok "no crash, native crash or ANR in the system's exit records"
dump
echo "Wear OS launch smoke passed."
