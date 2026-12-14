#!/usr/bin/env bash
# Google Play's Wear OS screenshots, taken from the app itself: the Wear app's
# debug build on a large round Wear OS emulator, fed fictional projections
# through its DebugBridgeReceiver (docs/watch-apps.md § The Wear OS app) and
# driven with adb's taps and swipes, as a user would.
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
#   06-tile     the tile, the timer running, swiped to from the watch face
# Each screen is its own step: one that fails is reported and the rest still
# run (the script fails only with no screenshot at all). Every step's UI tree
# and a screenshot of a failure go to out-dir/work. The clock is set to a
# morning (10:xx local) through the zone, so the times read like a workday.
set -uo pipefail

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
# A step that didn't get there: said, and what the screen showed kept.
missed() {
  echo "MISSED: $*" >&2
  misses+=("$*")
  adb exec-out screencap >"$work/missed-${#misses[@]}.raw" 2>/dev/null &&
    py png "$work/missed-${#misses[@]}.raw" "$work/missed-${#misses[@]}.png" >/dev/null 2>&1
  cp "$work/ui.xml" "$work/missed-${#misses[@]}.xml" 2>/dev/null || true
}
misses=()

adb wait-for-device
adb shell 'while [[ -z "$(getprop sys.boot_completed)" ]]; do sleep 1; done'

# Play takes 1:1 at 384x384 or larger.
size="$(adb shell wm size | sed -n 's/.*Physical size: //p' | tr -d '\r')"
w="${size%x*}"
h="${size#*x}"
[[ "$w" == "$h" && "$w" -ge 384 ]] || fail "screen is $size; Play wants 1:1, at least 384x384"
say "screen ${w}x${h}"
cx=$((w / 2))
edge_y=$((h * 92 / 100))

# A morning: the zone whose local hour is 10 now (Etc/GMT's sign is inverted).
off=$(((10 - 10#$(date -u +%H) + 36) % 24 - 12))
if ((off > 0)); then zone="Etc/GMT-$off"; elif ((off < 0)); then zone="Etc/GMT+$((-off))"; else zone=Etc/UTC; fi
adb shell settings put global auto_time_zone 0 >/dev/null 2>&1
adb shell service call alarm 3 s16 "$zone" >/dev/null 2>&1
devzone="$(adb shell getprop persist.sys.timezone | tr -d '\r')"
say "zone $zone, device $devzone, local $(adb shell date +%H:%M | tr -d '\r')"
tz="${devzone:-UTC}"

# A fresh Wear image boots into its setup and, on the emulator's power, its
# charging screen; both cover the app. Test mode skips the setup, an unplugged
# battery has no charging screen, and the screen stays on.
adb shell am broadcast -a com.google.android.clockwork.action.TEST_MODE >/dev/null 2>&1
adb shell dumpsys battery unplug >/dev/null 2>&1
adb shell dumpsys battery set level 80 >/dev/null 2>&1
adb shell svc power stayon true >/dev/null 2>&1
adb shell settings put system screen_off_timeout 1800000 >/dev/null 2>&1
adb shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1
sleep 3

adb install -r -g "$apk" >/dev/null || fail "install"
adb shell pm grant "$pkg" android.permission.POST_NOTIFICATIONS >/dev/null 2>&1
anchor=$(($(date +%s) * 1000))

# The phone's stand-in: a projection through the debug receiver.
send_state() {
  adb shell am broadcast -n "$bridge" --es state64 "$(base64 <"$1" | tr -d '\n')" >/dev/null
}
projection() {
  py projection "$@" --tz "$tz" --anchor-ms "$anchor"
}
launch() {
  adb shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1
  adb shell am start -W -n "$activity" >/dev/null 2>&1
}

# The window's tree; false when uiautomator couldn't take it.
ui() {
  adb shell rm -f /sdcard/wear-ui.xml >/dev/null 2>&1
  adb shell uiautomator dump /sdcard/wear-ui.xml 2>/dev/null | grep -q "dumped" || return 1
  adb exec-out cat /sdcard/wear-ui.xml >"$work/ui.xml"
}
# Waits for $1 on screen, bringing the app back to the front on the way (a
# system screen can cover it), back out of a screen the app pushed, and past
# Wear's first run with Done.
wait_for() {
  local i
  for i in $(seq 1 15); do
    if ui; then
      grep -qF "$1" "$work/ui.xml" && return 0
      if grep -qF "Your timers are here" "$work/ui.xml"; then
        tap "Done" "$cx" "$edge_y"
      elif ! grep -qF "package=\"$pkg\"" "$work/ui.xml"; then
        launch
      elif ((i % 4 == 0)); then
        # A screen the app pushed: back to its root.
        adb shell input keyevent KEYCODE_BACK
      fi
    fi
    sleep 2
  done
  return 1
}
# Taps the node saying $1 (text, or its description), else at $2 $3.
tap() {
  local xy=""
  if ui; then xy="$(py find "$work/ui.xml" "$1")"; fi
  [[ -n "$xy" ]] || { say "no \"$1\" in the tree: tapping $2 $3"; xy="$2 $3"; }
  # shellcheck disable=SC2086
  adb shell input tap $xy
}
# A slow swipe: slow enough that the list doesn't fling past where it ends.
drag() {
  local d=$(($3 - $2))
  ((d < 0)) && d=$((-d))
  adb shell input swipe "$1" "$2" "$1" "$3" $((d * 12 + 300))
  sleep 1.5
}
# Scrolls until the node saying $1 has its top edge at $2 (px from the top).
# Every swipe starts above the edge button, which would take the touch.
scroll_to() {
  local top delta i low=$((h * 62 / 100)) high=$((h * 15 / 100))
  for i in $(seq 1 10); do
    if ! ui || ! top="$(py top "$work/ui.xml" "$1")"; then
      drag "$cx" "$low" "$high"
      continue
    fi
    delta=$((top - $2))
    # Close enough: a shorter swipe could stay inside the touch slop and
    # land as a tap on whatever is under it.
    ((delta > -40 && delta < 40)) && return 0
    # The touch slop (8 dp) is the swipe's, not the list's.
    if ((delta > 0)); then
      delta=$((delta + 16))
      ((delta > low - high)) && delta=$((low - high))
      drag "$cx" "$low" $((low - delta))
    else
      delta=$((16 - delta))
      ((delta > low - high)) && delta=$((low - high))
      drag "$cx" "$high" $((high + delta))
    fi
  done
  return 1
}
to_top() {
  local i
  for i in 1 2 3; do drag "$cx" $((h * 15 / 100)) $((h * 80 / 100)); done
}
shot() {
  sleep "${2:-3}"
  ui
  cp "$work/ui.xml" "$work/$1.xml" 2>/dev/null
  adb exec-out screencap >"$work/$1.raw" && say "$1: $(py png "$work/$1.raw" "$out/$1.png")"
}

# 01: the running timer. Taken whatever happens, for a look.
timer() {
  projection running >"$work/running.json" || return 1
  launch
  sleep 3
  send_state "$work/running.json"
  wait_for "Kitchen lighting install" || missed "01-timer: the running timer never showed"
  shot 01-timer
}

# 02: Switch to, at the top of the screen (under the time).
switch_list() {
  scroll_to "Switch to" $((h * 16 / 100)) || { missed "02-switch: Switch to not brought to the top"; return 1; }
  shot 02-switch
}

# 06: the tile: added through the Wear emulator's debug surface (index 0,
# the first after the watch face), then shown as a user would, by swiping
# left from the watch face.
tile_shot() {
  local added
  added="$(adb shell am broadcast -a com.google.android.wearable.app.DEBUG_SURFACE --es operation add-tile --ecn component "$tile" 2>&1)"
  echo "$added" >"$work/add-tile.txt"
  grep -q "result=1" <<<"$added" || { missed "06-tile: the debug surface didn't add it"; return 1; }
  adb shell input keyevent KEYCODE_HOME
  sleep 3
  adb shell input swipe $((w * 85 / 100)) $((h / 2)) $((w * 15 / 100)) $((h / 2)) 300
  shot 06-tile 6
  adb shell am broadcast -a com.google.android.wearable.app.DEBUG_SURFACE --es operation clear-tiles >/dev/null 2>&1
}

# 05: Stop, as a tap on the edge button, then the phone's projection saying
# it is saved (its result carries the stop's own id, from the watch's log).
stopped() {
  local stop_id stop_at
  launch
  wait_for "Kitchen lighting install" || { missed "05-stopped: the running timer was gone"; return 1; }
  to_top
  tap "Stop Kitchen lighting install" "$cx" "$edge_y"
  sleep 2
  adb logcat -c
  adb shell am broadcast -n "$bridge" --ez dump true >/dev/null
  sleep 1
  adb logcat -d -s WristDebug:I >"$work/wrist-debug.txt"
  read -r stop_id stop_at < <(py stop "$work/wrist-debug.txt") || { missed "05-stopped: the Stop tap made no stop"; return 1; }
  projection stopped --stop-id "$stop_id" --stop-at "$stop_at" >"$work/stopped.json" || return 1
  send_state "$work/stopped.json"
  wait_for "Saved to Invoice Ninja" || { missed "05-stopped: the stop never read as saved"; return 1; }
  shot 05-stopped
}

# 03: nothing running, a fresh watch: the start list.
start_list() {
  adb shell am broadcast -n "$bridge" --ez reset true >/dev/null
  projection idle >"$work/idle.json" || return 1
  launch
  send_state "$work/idle.json"
  wait_for "Nothing running" || { missed "03-start: Nothing running never showed"; return 1; }
  shot 03-start
}

# 04: the booked job: its row in the start list, then the choice.
booked() {
  wait_for "Nothing running" || { missed "04-booked: not on the start list"; return 1; }
  local xy
  scroll_to "Safety inspection" $((h * 40 / 100)) || { missed "04-booked: its row not brought up"; return 1; }
  xy="$(py find "$work/ui.xml" "Safety inspection")" || { missed "04-booked: no row"; return 1; }
  # shellcheck disable=SC2086
  adb shell input tap $xy
  wait_for "From the booking" || { missed "04-booked: the booked job's choice never showed"; return 1; }
  shot 04-booked
}

timer
switch_list
tile_shot
stopped
start_list
booked

adb logcat -d -v threadtime >"$work/logcat.txt"
rm -f "$work"/*.raw
ls -l "$out"/*.png 2>/dev/null
for m in "${misses[@]}"; do echo "MISSED: $m"; done
compgen -G "$out/0*.png" >/dev/null || fail "no screenshot taken"
