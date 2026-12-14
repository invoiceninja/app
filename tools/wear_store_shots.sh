#!/usr/bin/env bash
# Google Play's Wear OS screenshots, taken from the app itself: the Wear app's
# debug build on a large round Wear OS emulator, fed fictional projections
# through its DebugBridgeReceiver (docs/watch-apps.md § The Wear OS app) and
# driven with adb's taps and drags, as a user would.
#
#   tools/wear_store_shots.sh <debug-apk> [out-dir]
#
# Run by .github/workflows/wear-shots.yml inside reactivecircus/android-
# emulator-runner. Play's Wear rules: 1:1, at least 384x384, no frame, mask or
# transparency, the current UI only. A screencap of a round display is the
# square framebuffer with black corners, written as 24-bit RGB PNG (no alpha).
#   01-timer    the running timer
#   02-switch   Switch to, scrolled to its top
#   03-start    nothing running: the start list
#   04-booked   a job booked for now: From the booking / From now
#   05-stopped  just stopped: Saved to Invoice Ninja, Undo Stop
#   06-tile     the tile, the timer running
# Each step's UI tree goes to out-dir/work for a look; the clock is set to a
# morning (10:xx local) through the zone, so the times read like a workday.
set -euo pipefail

apk="${1:?usage: tools/wear_store_shots.sh <debug-apk> [out-dir]}"
out="${2:-wear-shots}"
here="$(cd "$(dirname "$0")" && pwd)"
work="$out/work"
mkdir -p "$work"

pkg=com.invoiceninja.admin
activity="$pkg/com.invoiceninja.admin.wear.MainActivity"
bridge="$pkg/com.invoiceninja.admin.wear.DebugBridgeReceiver"
tile="$pkg/com.invoiceninja.admin.wear.tile.TimerTileService"

py() { python3 "$here/wear_store_shots.py" "$@"; }
say() { echo "== $*"; }
fail() {
  echo "FAIL: $*" >&2
  adb logcat -d -v threadtime >"$work/logcat.txt" 2>/dev/null || true
  exit 1
}

adb wait-for-device
adb shell 'while [[ -z "$(getprop sys.boot_completed)" ]]; do sleep 1; done'

# Play takes 1:1 at 384x384 or larger.
size="$(adb shell wm size | sed -n 's/.*Physical size: //p' | tr -d '\r')"
w="${size%x*}"
h="${size#*x}"
[[ "$w" == "$h" && "$w" -ge 384 ]] || fail "screen is $size; Play wants 1:1, at least 384x384"
say "screen ${w}x${h}"
cx=$((w / 2))

# A morning: the zone whose local hour is 10 now (Etc/GMT's sign is inverted).
off=$(((10 - 10#$(date -u +%H) + 36) % 24 - 12))
if ((off > 0)); then zone="Etc/GMT-$off"; elif ((off < 0)); then zone="Etc/GMT+$((-off))"; else zone=Etc/UTC; fi
adb shell settings put global auto_time_zone 0 >/dev/null 2>&1 || true
adb shell service call alarm 3 s16 "$zone" >/dev/null 2>&1 || true
devzone="$(adb shell getprop persist.sys.timezone | tr -d '\r')"
say "zone $zone, device $devzone, local $(adb shell date +%H:%M | tr -d '\r')"
tz="${devzone:-UTC}"

adb install -r -g "$apk" >/dev/null || fail "install"
adb shell pm grant "$pkg" android.permission.POST_NOTIFICATIONS 2>/dev/null || true
anchor=$(($(date +%s) * 1000))

# The phone's stand-in: a projection (or reset) through the debug receiver.
send_state() {
  adb shell am broadcast -n "$bridge" --es state64 "$(base64 <"$1" | tr -d '\n')" >/dev/null
}
projection() {
  py projection "$@" --tz "$tz" --anchor-ms "$anchor"
}

# The window's tree; false when uiautomator couldn't take it.
ui() {
  adb shell rm -f /sdcard/wear-ui.xml >/dev/null 2>&1 || true
  adb shell uiautomator dump /sdcard/wear-ui.xml 2>/dev/null | grep -q "dumped" || return 1
  adb exec-out cat /sdcard/wear-ui.xml >"$work/ui.xml"
}
wait_for() {
  local i
  for i in $(seq 1 20); do
    if ui && grep -qF "$1" "$work/ui.xml"; then return 0; fi
    sleep 2
  done
  return 1
}
# Taps the node saying $1 (text, or the start of its description), else at $2 $3.
tap() {
  local xy=""
  if ui; then xy="$(py find "$work/ui.xml" "$1" || true)"; fi
  [[ -n "$xy" ]] || { say "no \"$1\" in the tree: tapping $2 $3"; xy="$2 $3"; }
  # shellcheck disable=SC2086
  adb shell input tap $xy
}
# A drag held still before lifting, so the list stops where the finger does.
drag() {
  local x="$1" from="$2" to="$3" i
  adb shell input motionevent DOWN "$x" "$from"
  for i in 1 2 3 4 5 6; do
    adb shell input motionevent MOVE "$x" $((from + (to - from) * i / 6))
  done
  sleep 0.5
  adb shell input motionevent UP "$x" "$to"
  sleep 1.5
}
# Scrolls until the node saying $1 has its top edge at $2 (px from the top).
scroll_to() {
  local top delta i
  for i in $(seq 1 10); do
    ui || { drag "$cx" $((h * 3 / 4)) $((h / 4)); continue; }
    if ! top="$(py top "$work/ui.xml" "$1")"; then
      drag "$cx" $((h * 3 / 4)) $((h / 4))
      continue
    fi
    delta=$((top - $2))
    ((delta > -10 && delta < 10)) && return 0
    # The touch slop (8 dp) is the drag's, not the list's.
    if ((delta > 0)); then delta=$((delta + 16)); else delta=$((delta - 16)); fi
    ((delta > h * 3 / 5)) && delta=$((h * 3 / 5))
    ((delta < -h * 3 / 5)) && delta=$((-h * 3 / 5))
    drag "$cx" $((h / 2 + delta / 2)) $((h / 2 - delta / 2))
  done
  say "\"$1\" not brought to $2"
}
to_top() {
  local i
  for i in 1 2 3; do drag "$cx" $((h / 5)) $((h * 4 / 5)); done
}
shot() {
  sleep "${2:-3}"
  ui || true
  cp "$work/ui.xml" "$work/$1.xml" 2>/dev/null || true
  adb exec-out screencap >"$work/$1.raw"
  say "$1: $(py png "$work/$1.raw" "$out/$1.png")"
}
# Waits for $1, going past Wear's first run (where the tile lives) with Done.
first_run() {
  local i
  for i in $(seq 1 20); do
    if ui; then
      grep -qF "$1" "$work/ui.xml" && return 0
      grep -qF "Your timers are here" "$work/ui.xml" && tap "Done" "$cx" $((h * 92 / 100))
    fi
    sleep 2
  done
  fail "\"$1\" never showed"
}

# 1. The running timer.
projection running >"$work/running.json"
adb shell am start -W -n "$activity" >/dev/null || fail "launch"
sleep 3
send_state "$work/running.json"
first_run "Kitchen lighting install"
shot 01-timer

# 2. Switch to, at the top of the screen (under the time).
scroll_to "Switch to" $((h * 16 / 100))
shot 02-switch

# 6. The tile, through the Wear emulator's debug surface.
adb shell am broadcast -a com.google.android.wearable.app.DEBUG_SURFACE --es operation add-tile --ecn component "$tile" >"$work/add-tile.txt" 2>&1 || true
adb shell am broadcast -a com.google.android.wearable.app.DEBUG_SURFACE --es operation show-tile --ei index 0 >"$work/show-tile.txt" 2>&1 || true
shot 06-tile 6
adb shell am broadcast -a com.google.android.wearable.app.DEBUG_SURFACE --es operation clear-tiles >/dev/null 2>&1 || true

# 5. Stop, as a tap on the edge button, then the phone's projection saying
# it is saved (the result carries the stop's own id, from the watch's log).
adb shell am start -W -n "$activity" >/dev/null || fail "back to the app"
sleep 2
to_top
tap "Stop Kitchen lighting install" "$cx" $((h * 92 / 100))
sleep 2
adb logcat -c || true
adb shell am broadcast -n "$bridge" --ez dump true >/dev/null
sleep 1
adb logcat -d -s WristDebug:I >"$work/wrist-debug.txt" || true
read -r stop_id stop_at < <(py stop "$work/wrist-debug.txt") || fail "the Stop tap made no stop (see work/)"
projection stopped --stop-id "$stop_id" --stop-at "$stop_at" >"$work/stopped.json"
send_state "$work/stopped.json"
wait_for "Saved to Invoice Ninja" || fail "the stop never read as saved"
shot 05-stopped

# 3. Nothing running: a fresh watch, the start list.
adb shell am broadcast -n "$bridge" --ez reset true >/dev/null
projection idle >"$work/idle.json"
send_state "$work/idle.json"
first_run "Nothing running"
shot 03-start

# 4. The booked job: its row in the start list, then the choice.
scroll_to "Safety inspection" $((h * 40 / 100))
tap "Safety inspection" "$cx" $((h / 2))
wait_for "From the booking" || fail "the booked job's choice never showed"
shot 04-booked

adb logcat -d -v threadtime >"$work/logcat.txt" || true
rm -f "$work"/*.raw
ls -l "$out"/*.png
