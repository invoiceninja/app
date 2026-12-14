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

# The app's first screen, as drawn: its words in the window's tree (a fresh
# Wear image can still be "Starting…" well after boot_completed, so ask again
# for up to two minutes, relaunching on the way). With no phone that is
# Looking, or Still looking once a minute has passed since the first look
# (lookingSince is stored, so a later cold launch opens on Still looking).
drawn() {
  local i
  for i in $(seq 1 24); do
    adb shell uiautomator dump /sdcard/wear-ui.xml >/dev/null 2>&1 || true
    if adb shell cat /sdcard/wear-ui.xml 2>/dev/null | grep -qE "Looking for your phone|Still looking"; then
      return 0
    fi
    sleep 5
    if ((i % 4 == 0)); then adb shell am start -n "$activity" >/dev/null 2>&1 || true; fi
  done
  return 1
}

# 1. Cold launch.
adb shell am start -W -n "$activity" >/dev/null || fail "launch"
drawn || fail "cold launch: the app's first screen was never drawn"
sleep "$settle"
shot 1-cold-launch
check "cold launch"

# 2. Home and back.
adb shell input keyevent KEYCODE_HOME
sleep 3
adb shell am start -W -n "$activity" >/dev/null || fail "relaunch"
drawn || fail "home and back: the app's screen was never drawn"
shot 2-back
check "home and back"

# 3. The tile, through the Wear emulator's debug surface: added (result=1),
# shown, and our TimerTileService bound and asked for it (its own log line).
added="$(adb shell am broadcast -a com.google.android.wearable.app.DEBUG_SURFACE --es operation add-tile --ecn component "$tile" 2>&1 || true)"
echo "$added" >"$out/add-tile.txt"
echo "$added" | grep -q "result=1" || fail "tile: the debug surface didn't add it: $added"
adb shell am broadcast -a com.google.android.wearable.app.DEBUG_SURFACE --es operation show-tile --ei index 0 >"$out/show-tile.txt" 2>&1 || true
asked=0
for i in $(seq 1 15); do
  if adb logcat -d -s TimerTile:I 2>/dev/null | grep -q "Tile requested"; then
    asked=1
    break
  fi
  sleep 2
done
((asked)) || fail "tile: added, but TimerTileService was never asked for it"
sleep 3
shot 3-tile
check "tile added, shown and built"
adb shell am broadcast -a com.google.android.wearable.app.DEBUG_SURFACE --es operation clear-tiles >/dev/null 2>&1 || true

# 4. Force-stop, cold launch again.
adb shell am force-stop "$pkg"
sleep 2
adb shell am start -W -n "$activity" >/dev/null || fail "launch after force-stop"
drawn || fail "cold launch after a force-stop: the screen was never drawn"
shot 4-cold-again
check "cold launch after a force-stop"

# The system's own exit records.
adb shell dumpsys activity exit-info "$pkg" >"$out/exit-info.txt" 2>/dev/null || true
bad="$(grep -E 'reason=[0-9]+ \((CRASH|CRASH_NATIVE|ANR|INITIALIZATION_FAILURE)\)' "$out/exit-info.txt" || true)"
[[ -z "$bad" ]] || fail "exit records: $bad"
ok "no crash, native crash or ANR in the system's exit records"
dump
echo "Wear OS launch smoke passed."
