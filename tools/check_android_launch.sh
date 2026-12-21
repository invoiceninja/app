#!/usr/bin/env bash
# Puts the Android release build through what could crash it as it starts, on
# an emulator, and fails if it does (docs/android-launch-smoke.md).
#
#   tools/check_android_launch.sh <apk> [out-dir]
#
# Run by ci.yaml's `android-smoke` job inside reactivecircus/android-emulator-
# runner, with one emulator attached (a google_apis image: `adb root` must
# work, since the timer's drain service is not exported). Steps:
#   1. A cold launch.
#   2. A rotation, a configuration change that recreates the activity (bold
#      text) and a trip to the background and back, in the same process.
#   3. A force-stop, then the timer notification's Stop broadcast and the
#      drain service it starts, each into a cold process with no UI.
#   3b. The reminders' boot receiver (flutter_local_notifications), as after
#      an update, into a cold process: with nothing scheduled and with one
#      reminder planted, whose alarm must come back.
#   3c. The Wear OS relay: its receiver given a junk and a signed-out command
#      in a cold process, and the store build's Data Layer listener started
#      (docs/watch-apps.md).
#   3d. A reminder's tap and each of its buttons, as the notifications plugin
#      launches the activity for them, into a cold and a live process: the
#      activity keeps the plugin's fields (ReminderIntentExtras) and drops the
#      rest, and a forged payload keeps nothing (docs/tracking-reminders.md).
#   4. A normal launch after that, then a launch while a drain is booting
#      Dart (the activity adopts the drain's engine).
#   4b. Each widget provider's update, the rollover and the widget's Stop
#      into a cold process, then the running timer notification posted from a
#      snapshot alone, and its Stop (docs/native-tests.md).
#   4c. The Quick Settings tile: added, drawn as the shade opens and tapped,
#      each into a cold process; with no snapshot a tap opens the app; then
#      its long-press (docs/timer-everywhere.md).
# Every step fails on a crash (Java, native, ANR), an R8 symptom in the app's
# own log lines, a dead process, or a screen the app never drew on. Steps whose
# components a build doesn't have (main before the Android Live Update) are
# skipped with a note. Writes logcat, screenshots and summary.txt to out-dir.
#
# ANDROID_SMOKE_ALLOW: an ERE of log lines to ignore, for a benign library
# message that matches a crash pattern (say why next to it in ci.yaml).
set -euo pipefail

apk="${1:?usage: tools/check_android_launch.sh <apk> [out-dir]}"
out="${2:-android-smoke}"
settle="${ANDROID_SMOKE_SETTLE_SECONDS:-25}"
drain_limit="${ANDROID_SMOKE_DRAIN_LIMIT_SECONDS:-60}"
allow="${ANDROID_SMOKE_ALLOW:-}"

pkg=com.invoiceninja.admin
pkg_re='com\.invoiceninja\.admin'
activity="$pkg/.MainActivity"
receiver="$pkg/.homewidgets.TimerActionReceiver"
drain="$pkg/.homewidgets.TimerDrainService"
# The golden snapshots the Dart builder writes (docs/home-screen-widgets.md).
fixtures="$(cd "$(dirname "$0")/.." && pwd)/test/fixtures/home_widgets"
# TimerDrainService.BOOT_BUDGET_MS: a drain still running this long never
# heard back from Dart.
boot_budget=40
# AppEngine's line when the last holder lets the engine go.
engine_gone='AppEngine: No activity and no drain: destroying the engine'
# Dart's own lines (tag `flutter`): its errors are warned about, not read as
# R8 symptoms (Dart has a NoSuchMethodError of its own).
dart_tag=' [VDIWEF] flutter +: '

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
warn() {
  echo "::warning::$*"
  echo "warning: $*" >>"$summary"
}

logcat_pid=
cleanup() {
  if [ -n "$logcat_pid" ]; then kill "$logcat_pid" 2>/dev/null || true; fi
}
trap cleanup EXIT

# Never fails on its own: callers read what the device said.
sh_() { { adb shell "$@" 2>&1 || true; } | tr -d '\r'; }
pid_now() { { adb shell pidof "$pkg" 2>/dev/null || true; } | tr -d '\r' | awk '{print $1}'; }
lines() { wc -l <"$log" | tr -d ' '; }
# Waits up to $1 seconds for the app to have a process, however it started.
wait_running() {
  local i
  for ((i = 0; i < $1; i++)); do
    if [ -n "$(pid_now)" ]; then return 0; fi
    sleep 1
  done
  [ -n "$(pid_now)" ]
}
# Force-stops the app so the next step meets a cold process. A job the system
# had already dispatched (Google's datatransport JobInfoSchedulerService, seen
# on API 36 at 0.2 s) can start the package again just after a force-stop, so
# it is stopped again, named in a warning; three tries, then a real failure.
stop_cold() {
  local try why
  for try in 1 2 3; do
    sh_ am force-stop "$pkg" >/dev/null
    sleep 1
    [ -z "$(pid_now)" ] && return 0
    [ "$try" = 3 ] && fail "$1: force-stop: the process is still there after 3 tries"
    why="$({ grep -E "Start proc [0-9]+:$pkg_re/" "$log" || true; } | tail -1 | sed 's/.* for //')"
    warn "$1: force-stop: the process came back (${why:-no Start proc line}), stopping it again"
  done
}
since() { tail -n "+$(($1 + 1))" "$log"; }
# Whether the log since line $1 has a line matching $2. No grep -q on a pipe:
# under pipefail its early exit fails the writer, and the answer with it.
logged_since() { since "$1" | grep -E -- "$2" >/dev/null; }
# The same, waiting up to $3 seconds for it.
wait_logged() {
  local i
  for ((i = 0; i < $3; i++)); do
    if logged_since "$1" "$2"; then return 0; fi
    sleep 1
  done
  logged_since "$1" "$2"
}

# Every pid the app has had: the system's "Start proc" lines, and the live one.
app_pids() {
  {
    grep -oE "Start proc [0-9]+:$pkg_re/" "$log" | grep -oE '[0-9]+' || true
    pid_now
  } | sort -u
}

# The app's own log lines (threadtime: the pid is the third field).
app_lines() {
  awk -v pids="$(app_pids | tr '\n' ' ')" \
    'BEGIN { n = split(pids, a, " "); for (i = 1; i <= n; i++) p[a[i]] = 1 } ($3 in p)' "$log"
}

unallowed() {
  if [ -n "$allow" ]; then grep -vE "$allow" || true; else cat; fi
}

# To stderr: it may run inside a $(...), whose exit status set -e then acts on.
fail() {
  {
    echo "::error::$*"
    echo "FAILED: $*" >>"$summary"
    adb exec-out screencap -p >"$out/failure.png" 2>/dev/null || true
    sleep 2
    echo "--- the app's last log lines ---"
    app_lines | tail -n 150 || true
  } >&2
  exit 1
}

# A crash anywhere so far: the system's records of it for this package, and in
# the app's own lines the exceptions R8 leaves behind when it strips or renames
# something reached by name.
crashes() {
  sleep 2 # logcat reaches the file a moment late
  local found
  found="$(
    {
      grep -E "AndroidRuntime: Process: ${pkg_re}[,:]|ANR in $pkg_re|>>> ${pkg_re}[: ]|am_(crash|anr): \[[^]]*$pkg_re" "$log" || true
      app_lines | grep -vE "$dart_tag" | grep -E 'FATAL EXCEPTION|ClassNotFoundException|NoClassDefFoundError|NoSuchMethodError|NoSuchFieldError|AbstractMethodError|IncompatibleClassChangeError|Didn.t find class' || true
    } | unallowed
  )"
  if [ -n "$found" ]; then
    head -n 60 <<<"$found"
    fail "$1: the app crashed (above)"
  fi
}

alive() {
  local pid
  pid="$(pid_now)"
  [ -n "$pid" ] || fail "$1: the app's process is gone"
  echo "$pid"
}

same_pid() {
  local pid
  pid="$(alive "$1")"
  [ "$pid" = "$2" ] || fail "$1: the process restarted ($2 -> $pid)"
}

shot() { adb exec-out screencap -p >"$out/$1.png" 2>/dev/null || warn "no screenshot for $1"; }

# Fails if the screen, between the system bars, is one colour: the app never
# drew (a blank window, or a black surface the engine never reached).
drew() {
  shot "$2"
  adb exec-out screencap >"$out/.raw" 2>/dev/null || {
    warn "$1: no raw screenshot to check"
    return
  }
  local colours
  colours="$(
    python3 -I - "$out/.raw" <<'PY'
import struct, sys
data = open(sys.argv[1], 'rb').read()
w, h, fmt = struct.unpack_from('<III', data, 0)
header = len(data) - w * h * 4
if w == 0 or h == 0 or fmt not in (1, 2, 5) or header not in (12, 16):
    print('unknown')
    sys.exit(0)
seen = set()
for y in range(int(h * 0.12), int(h * 0.88), max(1, h // 120)):
    row = header + y * w * 4
    for x in range(int(w * 0.05), int(w * 0.95), max(1, w // 60)):
        seen.add(data[row + x * 4:row + x * 4 + 3])
print(len(seen))
PY
  )"
  rm -f "$out/.raw"
  case "$colours" in
    unknown | '') warn "$1: screenshot format unknown, not checked" ;;
    1) fail "$1: the screen is one colour, so the app drew nothing (see $2.png)" ;;
    *) echo "  $2.png: $colours colours" ;;
  esac
}

launch() {
  local said
  said="$(sh_ am start -W -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -n "$activity")"
  if grep -qE '^Error' <<<"$said"; then fail "$1: am start said: $said"; fi
  grep -E 'TotalTime|WaitTime' <<<"$said" | tr '\n' ' ' || true
}

# The hash of the live MainActivity object (Activity.dump's "Local Activity"),
# which a recreation changes.
activity_id() {
  sh_ dumpsys activity top |
    awk -v a="ACTIVITY $activity" 'index($0, a) { on = 1 } on && !id && match($0, /Local (Fragment)?Activity [0-9a-f]+/) { s = substr($0, RSTART, RLENGTH); n = split(s, p, " "); id = p[n] } END { print id }'
}

drain_running() {
  local said
  said="$(sh_ dumpsys activity services "$pkg")"
  grep -q 'ServiceRecord.*TimerDrainService' <<<"$said"
}

# Whether the APK declares a component: main has no timer notification yet.
# shellcheck disable=SC2012 # versioned dirs, no odd names
aapt2="$(ls -d "${ANDROID_HOME:-${ANDROID_SDK_ROOT:-/nonexistent}}"/build-tools/*/aapt2 2>/dev/null | sort -V | tail -n 1 || true)"
[ -n "$aapt2" ] || fail "setup: no aapt2 under \$ANDROID_HOME/build-tools"
manifest="$("$aapt2" dump xmltree --file AndroidManifest.xml "$apk")"
has() { grep -q "$1" <<<"$manifest"; }

# Waits for the drain service to come and go; prints the seconds it ran and
# whether it was ever seen running.
await_drain_end() {
  local t0 seen=0 now
  t0="$(date +%s)"
  while :; do
    now=$(($(date +%s) - t0))
    if drain_running; then
      seen=1
    elif [ "$seen" = 1 ] || [ "$now" -ge 5 ]; then
      break
    fi
    [ "$now" -lt "$drain_limit" ] || fail "$1: the drain service still runs after ${drain_limit} s (a short service has 3 min, then onTimeout)"
    sleep 1
  done
  echo "$now $seen"
}

# A drain that could not run: the system refused its foreground service, or
# no engine could be had.
drain_refused() {
  local found
  found="$(since "$2" | grep -E 'TimerDrainService: (Drain service not started|No engine for the drain)' || true)"
  if [ -n "$found" ]; then
    echo "$found"
    fail "$1: the drain did not run (above)"
  fi
}

# --- setup -------------------------------------------------------------------

adb wait-for-device
adb root >/dev/null 2>&1 || true
# adbd restarts as root; the old connection can answer once before it drops.
rooted=0
for _ in 1 2 3 4 5 6 7 8 9 10; do
  sleep 1
  adb wait-for-device
  if [ "$(sh_ id -u)" = 0 ]; then
    rooted=1
    break
  fi
done
sh_ svc power stayon true >/dev/null
sh_ input keyevent KEYCODE_WAKEUP >/dev/null
sh_ wm dismiss-keyguard >/dev/null || true
sh_ settings put system accelerometer_rotation 0 >/dev/null
sh_ settings put system user_rotation 0 >/dev/null
api="$(sh_ getprop ro.build.version.sdk)"

adb logcat -c || true
adb logcat -b main -b system -b crash -b events -v threadtime >"$log" 2>&1 &
logcat_pid=$!

adb install -r -g "$apk" >/dev/null || fail "setup: install failed"
ok "installed $(basename "$apk") on API $api$([ "$rooted" = 1 ] || echo ', no root')"

# --- 1. cold launch ----------------------------------------------------------

sh_ am force-stop "$pkg" >/dev/null
timing="$(launch 'cold launch')"
sleep "$settle"
pid="$(alive 'cold launch')"
crashes 'cold launch'
drew 'cold launch' 01-cold-launch
ok "cold launch: alive after ${settle} s, pid $pid ($timing)"

# --- 2. configuration changes, background and back ---------------------------

sh_ settings put system user_rotation 1 >/dev/null
sleep 6
same_pid 'rotation' "$pid"
crashes 'rotation'
drew 'rotation' 02-landscape
sh_ settings put system user_rotation 0 >/dev/null
sleep 4
same_pid 'rotation back' "$pid"
crashes 'rotation back'
ok "rotated to landscape and back in the same process (MainActivity handles orientation itself)"

# fontWeightAdjust is not in MainActivity's configChanges, so bold text
# recreates the activity: the new one must adopt the engine, not lose it.
if [ "$api" -ge 31 ]; then
  before="$(activity_id)"
  mark="$(lines)"
  sh_ settings put secure font_weight_adjustment 300 >/dev/null
  sleep 8
  same_pid 'recreation (bold text)' "$pid"
  crashes 'recreation (bold text)'
  drew 'recreation (bold text)' 03-recreated
  after="$(activity_id)"
  if logged_since "$mark" "$engine_gone"; then
    fail "recreation (bold text): the engine was destroyed by a configuration change"
  fi
  sh_ settings put secure font_weight_adjustment 0 >/dev/null
  sleep 6
  same_pid 'recreation back' "$pid"
  crashes 'recreation back'
  if [ -n "$before" ] && [ -n "$after" ] && [ "$before" != "$after" ]; then
    ok "recreated by a configuration change (activity $before -> $after) and back, same process, engine kept"
  else
    warn "bold text did not visibly recreate the activity (ids '$before' / '$after'); no crash, but the adopt-on-recreate path may not have run"
  fi
fi

sh_ input keyevent KEYCODE_HOME >/dev/null
sleep 5
same_pid 'background' "$pid"
crashes 'background'
launch 'foreground' >/dev/null
sleep 6
same_pid 'foreground' "$pid"
crashes 'foreground'
drew 'foreground' 04-foreground
ok "to the background and back, same process"

# --- 3. the timer notification's Stop, into a cold process -------------------

drain_ran=0
if ! has TimerActionReceiver; then
  note "skipped the Stop broadcast and the drain: this build has no timer notification"
elif [ "$rooted" != 1 ]; then
  warn "skipped the Stop broadcast and the drain: no adb root, and they are not exported"
else
  stop_cold "the Stop broadcast"

  # The Stop button's own broadcast (TimerActionReceiver.stop), for no timer:
  # nothing is queued, so it starts no drain. -f 32 reaches a stopped package.
  mark="$(lines)"
  said="$(sh_ "am broadcast -f 32 -n $receiver -a $pkg.timer.STOP --es timers '[]'")"
  grep -q 'Broadcast completed' <<<"$said" || fail "Stop broadcast: am said: $said"
  sleep 5
  crashes 'Stop broadcast'
  if logged_since "$mark" "Start proc [0-9]+:$pkg_re/.*broadcast"; then
    ok "the notification's Stop ran in a cold process with nothing queued"
  else
    warn "no process start seen for the Stop broadcast (it may have run in a live one)"
  fi

  # What the receiver starts when a Stop is queued for the active company:
  # the short service, which boots Dart with --timer-drain and no UI, asks it
  # to drain (signed out here, so it answers at once) and gives the engine back.
  if has TimerDrainService; then
    sh_ am force-stop "$pkg" >/dev/null
    sleep 1
    mark="$(lines)"
    said="$(sh_ am start-foreground-service -n "$drain")"
    if grep -qiE 'error|exception' <<<"$said"; then fail "drain: am said: $said"; fi
    # Not inside the here-string, where a failed wait would not stop the script.
    waited="$(await_drain_end 'drain')"
    read -r ran seen <<<"$waited"
    crashes 'drain'
    drain_refused 'drain' "$mark"
    [ "$seen" = 1 ] || fail "drain: the service was never seen running"
    if logged_since "$mark" "cmp=$pkg_re/\.MainActivity|Displayed $pkg_re/"; then
      fail "drain: a launch for the drain opened the app's UI"
    fi
    [ "$ran" -lt "$boot_budget" ] ||
      fail "drain: it ran ${ran} s, its boot budget: Dart never answered drainCommands"
    if logged_since "$mark" "$engine_gone"; then
      ok "the drain launch booted Dart with no UI, ended in ${ran} s and gave the engine back"
    else
      warn "drain ended in ${ran} s with no crash, but AppEngine's release line was not logged"
    fi
    drain_ran=1
  fi
fi

# --- 3b. the reminders' boot receiver, into a cold process -------------------

# flutter_local_notifications' ScheduledNotificationBootReceiver runs after
# every reboot and every update (BOOT_COMPLETED, MY_PACKAGE_REPLACED): it reads
# the scheduled reminders back from its SharedPreferences with GSON, which R8
# can break, and sets their alarms again (docs/tracking-reminders.md). It must
# start the process cold with no UI and no Flutter engine. Run with nothing
# scheduled, then with one reminder planted as the plugin saves it: its alarm
# must come back. Not exported, and the planting needs root.
boot_receiver="$pkg/com.dexterous.flutterlocalnotifications.ScheduledNotificationBootReceiver"
prefs_dir="/data/data/$pkg/shared_prefs"
scheduled_prefs="$prefs_dir/scheduled_notifications.xml"
if ! has ScheduledNotificationBootReceiver; then
  note "skipped the reminders' boot receiver: this build has no reminders"
elif [ "$rooted" != 1 ]; then
  warn "skipped the reminders' boot receiver: no adb root, and it is not exported"
else
  # Sends the update broadcast to a stopped app; fails on a crash, on UI, or on
  # an engine.
  boot_reschedule() {
    stop_cold "$1"
    local mark said
    mark="$(lines)"
    said="$(sh_ "am broadcast -f 32 -n $boot_receiver -a android.intent.action.MY_PACKAGE_REPLACED")"
    grep -q 'Broadcast completed' <<<"$said" || fail "$1: am said: $said"
    sleep 5
    crashes "$1"
    if logged_since "$mark" "cmp=$pkg_re/\.MainActivity|Displayed $pkg_re/"; then
      fail "$1: the boot receiver opened the app's UI"
    fi
    if since "$mark" | grep -E -- "$dart_tag|AppEngine: " >/dev/null; then
      fail "$1: the boot receiver started a Flutter engine"
    fi
    if logged_since "$mark" "Start proc [0-9]+:$pkg_re/.*broadcast"; then
      ok "$1: ran in a cold process with no UI and no engine"
    else
      warn "$1: no process start seen for the broadcast (it may have run in a live one)"
    fi
  }

  sh_ rm -f "$scheduled_prefs" >/dev/null
  boot_reschedule "reminders' boot receiver, nothing scheduled"

  # One "Start tracking?" as LocalNotifications.schedule leaves it: zoned
  # (UTC), inexact, with its three buttons; far ahead, so it never shows here.
  # The force-stop above cleared every alarm, so one now is the receiver's.
  json='[{"id":7101,"title":"Start tracking?","body":"No timer is running.","icon":"ic_stat_ninja","channelId":"time_tracking","channelName":"Reminders","channelDescription":"Notifications on this device.","payload":"start","scheduledDateTime":"2099-01-05T09:15:00","timeZoneName":"UTC","scheduleMode":"inexactAllowWhileIdle","actions":[{"id":"start_timer","title":"Start timer","showsUserInterface":true},{"id":"later","title":"Later","showsUserInterface":true},{"id":"not_today","title":"Not today","showsUserInterface":true}]}]'
  xml_json="$(sed -e 's/&/\&amp;/g' -e 's/"/\&quot;/g' <<<"$json")"
  tmp_prefs="$(mktemp)"
  printf '%s\n' \
    "<?xml version='1.0' encoding='utf-8' standalone='yes' ?>" \
    '<map>' \
    "    <string name=\"scheduled_notifications\">$xml_json</string>" \
    '</map>' >"$tmp_prefs"
  adb push "$tmp_prefs" /data/local/tmp/scheduled_notifications.xml >/dev/null
  rm -f "$tmp_prefs"
  owner="$(sh_ stat -c %u:%g "/data/data/$pkg")"
  sh_ "mkdir -p $prefs_dir && cp /data/local/tmp/scheduled_notifications.xml $scheduled_prefs && chown $owner $prefs_dir $scheduled_prefs && chmod 660 $scheduled_prefs && restorecon -R $prefs_dir" >/dev/null
  boot_reschedule "reminders' boot receiver, a reminder scheduled"
  if sh_ dumpsys alarm | grep -E -- "$pkg_re" >/dev/null; then
    ok "the scheduled reminder's alarm was set again (GSON read it back after R8)"
  else
    fail "reminders' boot receiver: the scheduled reminder's alarm was not set again (GSON under R8?)"
  fi
  sh_ am force-stop "$pkg" >/dev/null
  sh_ rm -f "$scheduled_prefs" >/dev/null
fi

# --- 3c. the Wear OS relay, into a cold process ------------------------------
#
# docs/watch-apps.md. Two new ways the app starts with no UI: the store
# build's Data Layer listener (Play services binds it for a watch's message)
# and the app's WatchCommandReceiver it hands each message to. No paired watch
# here, so: the listener started cold (exported, as Play services requires;
# its onCreate and the Wearable classes under R8), and the receiver given a
# junk command and a well-formed one for a signed-out phone, both refused,
# each reply sent to the plugin's receiver (a MessageClient send to a node
# that isn't there). The listener is started with the app in front: Android
# refuses a background service start from the shell, and Play services, which
# binds it for real, is exempt. The expedited drain job a queued command schedules needs
# a signed-in projection, so it can't be reached here; its JVM tests and the
# notification's drain above cover the engine it borrows.

if has WatchCommandReceiver && [ "$rooted" = 1 ]; then
  sh_ am force-stop "$pkg" >/dev/null
  sleep 1
  watch_receiver="$pkg/.homewidgets.WatchCommandReceiver"
  for case in 'malformed|not json' 'wrongUser|{"v":1,"id":"smoke-1","kind":"stop","userId":"u1","companyId":"c","taskId":"t","runningSince":1,"at":1}'; do
    expected="${case%%|*}"
    payload="${case#*|}"
    mark="$(lines)"
    said="$(sh_ "am broadcast -f 32 -n $watch_receiver -a $pkg.watch.COMMAND --es payload '$payload' --es node smoke-node")"
    grep -q 'Broadcast completed' <<<"$said" || fail "watch command: am said: $said"
    sleep 4
    crashes 'watch command'
    if logged_since "$mark" "cmp=$pkg_re/\.MainActivity|Displayed $pkg_re/"; then
      fail "watch command: a command from the watch opened the app's UI"
    fi
    # The relay's own line: the receiver ran and the check answered.
    logged_since "$mark" "WatchRelay: Watch command $expected" ||
      fail "watch command: no 'Watch command $expected' line (the receiver never ran?)"
  done
  ok "the watch relay's receiver refused a junk and a signed-out command in a cold process, no UI"
elif has WatchCommandReceiver && [ -n "${CI:-}" ]; then
  # CI's emulator is a google_apis image, where root works: a run without it
  # would pass with the receiver never started.
  fail "watch command: no adb root on CI, and the receiver is not exported"
elif has WatchCommandReceiver; then
  warn "skipped the watch relay's receiver: no adb root, and it is not exported"
fi

if has 'store_services.WearListener'; then
  launch 'Wear listener' >/dev/null
  sleep 6
  mark="$(lines)"
  said="$(sh_ am start-service -n "$pkg/com.invoiceninja.store_services.WearListener")"
  if grep -qiE '^Error|exception' <<<"$said"; then fail "Wear listener: am said: $said"; fi
  sleep 5
  crashes 'Wear listener'
  ok "the Wear OS Data Layer listener started (its onCreate and the Wearable classes, after R8)"
else
  note "skipped the Wear OS listener: this build has none (F-Droid, or before the watch apps)"
fi

# --- 3d. a reminder's buttons, cold and warm ---------------------------------
#
# flutter_local_notifications launches MainActivity for a tap with the action
# SELECT_NOTIFICATION and for a button with SELECT_FOREGROUND_NOTIFICATION, its
# fields as extras. MainActivity.sanitize strips every extra but those, and logs
# what it kept (ids only). Cold: from a stopped process (onCreate, the plugin's
# launch details). Warm: into the running activity (singleTop, onNewIntent, the
# plugin's response). Exported, so no root. What Dart does with the response is
# its unit tests' (reminder_host_test); here, that Android delivers it intact.
if ! has ScheduledNotificationBootReceiver; then
  note "skipped the reminders' buttons: this build has no reminders"
else
  reminder_tag='ReminderIntent: kept '
  # $1 label, $2 action, $3 payload, $4 button ('' for a tap)
  remind() {
    local button=()
    [ -n "$4" ] && button=(--es actionId "$4" --ez cancelNotification true)
    sh_ am start -n "$activity" -a "$2" --ei notificationId 7101 \
      --es payload "$3" ${button[@]+"${button[@]}"} --es notificationTag none \
      --es forged x >/dev/null
  }
  for case_ in 'SELECT_NOTIFICATION start ' 'SELECT_NOTIFICATION log ' \
    'SELECT_FOREGROUND_NOTIFICATION start start_timer' \
    'SELECT_FOREGROUND_NOTIFICATION start later' \
    'SELECT_FOREGROUND_NOTIFICATION start not_today' \
    'SELECT_FOREGROUND_NOTIFICATION log log_time' \
    'SELECT_FOREGROUND_NOTIFICATION log later'; do
    read -r action payload button <<<"$case_"
    want="${reminder_tag}payload=$payload actionId=${button:-}\$"
    for temp in cold warm; do
      label="reminder $payload ${button:-tap}, $temp"
      if [ "$temp" = cold ]; then
        stop_cold "$label"
      else
        [ -n "$(pid_now)" ] || { launch "$label" >/dev/null; sleep 6; }
      fi
      before="$(pid_now)"
      mark="$(lines)"
      remind "$label" "$action" "$payload" "${button:-}"
      sleep 4
      crashes "$label"
      alive "$label" >/dev/null
      logged_since "$mark" "$want" ||
        fail "$label: the activity did not keep the plugin's fields (no '$want')"
      if [ "$temp" = warm ] && [ -n "$before" ]; then
        same_pid "$label" "$before"
      fi
    done
  done
  drew 'reminder buttons' 03d-reminder-buttons
  ok "a reminder's tap and every button reached the activity cold and warm, fields kept"

  mark="$(lines)"
  sh_ am start -n "$activity" -a SELECT_FOREGROUND_NOTIFICATION \
    --es payload forged --es actionId later >/dev/null
  sleep 3
  crashes 'forged reminder'
  if logged_since "$mark" "$reminder_tag"; then
    fail "forged reminder: an unknown payload's fields were kept"
  fi
  ok "a forged reminder intent kept nothing"
fi

# --- 4. relaunch: after a drain, and during one ------------------------------

# With no drain run, a second cold launch; after one, into the process it left.
[ "$drain_ran" = 1 ] || sh_ am force-stop "$pkg" >/dev/null
sleep 1
was="$(pid_now)"
timing="$(launch 'relaunch')"
sleep "$settle"
pid="$(alive 'relaunch')"
crashes 'relaunch'
drew 'relaunch' 05-relaunch
if [ -n "$was" ] && [ "$was" = "$pid" ]; then
  ok "relaunched into the process the drain left, with a new engine ($timing)"
else
  ok "relaunched cold ($timing)"
fi

if [ "$drain_ran" = 1 ]; then
  sh_ am force-stop "$pkg" >/dev/null
  sleep 1
  mark="$(lines)"
  sh_ am start-foreground-service -n "$drain" >/dev/null
  sleep 2
  drain_pid="$(alive 'adopt (drain started)')"
  opened="$(lines)"
  launch 'adopt' >/dev/null
  sleep "$settle"
  same_pid 'adopt' "$drain_pid"
  await_drain_end 'adopt' >/dev/null
  crashes 'adopt'
  drain_refused 'adopt' "$mark"
  if logged_since "$opened" "$engine_gone"; then
    fail "adopt: the engine was destroyed while the activity held it"
  fi
  drew 'adopt' 06-adopted
  ok "opened during a drain: the activity adopted the drain's engine and drew, same process"
fi

# --- 4b. the home-screen widgets and the timer notification, from the files --

# docs/native-tests.md. Robolectric draws every widget and notification on the
# JVM; this runs their release code under R8 on a real Android: each widget
# provider's update and the rollover into a cold process, then the running
# timer notification posted from a snapshot written where the app writes it,
# and its Stop. Needs root (none of it is exported, and the files are the
# app's own); a build without the components skips it.
if ! has SnapshotWidgetProvider; then
  note "skipped the widgets: this build has none"
elif [ "$rooted" != 1 ]; then
  warn "skipped the widgets and the notification: no adb root, and they are not exported"
else
  for provider in SnapshotWidgetProvider AttentionWidgetProvider TimerWidgetProvider; do
    sh_ am force-stop "$pkg" >/dev/null
    sleep 1
    said="$(sh_ "am broadcast -f 32 -n $pkg/.homewidgets.$provider -a android.appwidget.action.APPWIDGET_UPDATE --eia appWidgetIds 1")"
    grep -q 'Broadcast completed' <<<"$said" || fail "$provider update: am said: $said"
    sleep 3
    crashes "$provider update"
  done
  said="$(sh_ "am broadcast -f 32 -n $pkg/.homewidgets.WidgetRolloverReceiver -a $pkg.homewidgets.ROLLOVER")"
  grep -q 'Broadcast completed' <<<"$said" || fail "rollover: am said: $said"
  # The widget's Stop with nothing to name: dropped, never a crash.
  said="$(sh_ "am broadcast -f 32 -n $pkg/.homewidgets.WidgetCommandReceiver -a $pkg.homewidgets.STOP")"
  grep -q 'Broadcast completed' <<<"$said" || fail "widget Stop: am said: $said"
  sleep 3
  crashes 'widget updates'
  ok "each widget provider, the rollover and the widget's Stop ran under R8 with no crash"

  if has TimerActionReceiver && command -v python3 >/dev/null; then
    # A signed-in snapshot with one timer running for ten minutes, from the
    # golden fixture, written where WidgetStore reads it, as the app's own.
    sh_ am force-stop "$pkg" >/dev/null
    data="/data/data/$pkg/no_backup/home_widgets"
    now_ms="$(($(date +%s) * 1000))"
    python3 - "$fixtures/v1_timer.json" "$now_ms" >"$out/snapshot.json" <<'PY'
import json, sys, time
snapshot = json.load(open(sys.argv[1]))
now = int(sys.argv[2])
snapshot["writtenAt"] = now - 60_000
block = snapshot["timer"]
block["day"] = block["lastStartDay"] = time.strftime("%Y-%m-%d")
block["todayStart"] = now - 600_000
block["timers"] = block["timers"][:1]
block["runningCount"] = 1
timer = block["timers"][0]
timer["runningSince"] = now - 600_000
timer["stillOnItAt"] = now + 6 * 3_600_000
snapshot["activeCompanyId"] = timer["companyId"]
print(json.dumps(snapshot))
PY
    owner="$(sh_ stat -c %u "/data/data/$pkg")"
    if adb push "$out/snapshot.json" /data/local/tmp/ninja-snapshot.json >/dev/null 2>&1 &&
      [ -n "$owner" ] &&
      sh_ "mkdir -p $data && cp /data/local/tmp/ninja-snapshot.json $data/snapshot.json && chown -R $owner:$owner /data/data/$pkg/no_backup && chmod -R u+rwX /data/data/$pkg/no_backup && restorecon -R /data/data/$pkg/no_backup && echo written" | grep written >/dev/null; then
      mark="$(lines)"
      said="$(sh_ "am broadcast -f 32 -n $receiver -a $pkg.timer.TICK")"
      grep -q 'Broadcast completed' <<<"$said" || fail "notification tick: am said: $said"
      sleep 4
      crashes 'notification from the snapshot'
      sh_ dumpsys notification --noredact >"$out/notifications.txt"
      grep -qE "pkg=$pkg_re .*id=7301|id=7301 .*pkg=$pkg_re|$pkg_re\|7301\|" "$out/notifications.txt" ||
        fail "the running timer notification was not posted from the snapshot (notifications.txt)"
      ok "the running timer notification was posted from the snapshot alone"

      # Its Stop, for that timer, as a bare broadcast. A real tap sends the
      # notification's PendingIntent, which lets the drain's foreground service
      # start from the background; a shell broadcast doesn't, so Android 12+
      # refuses it, and this checks the fallback (TimerDrainService.start): the
      # Stop stays queued for the app's next run, the stopped card shows, and
      # nothing crashes.
      # Only what names the session: no space or quote to survive the shell.
      timers="$(python3 -c 'import json,sys; t=json.load(open(sys.argv[1]))["timer"]["timers"][0]; print(json.dumps([{k: t[k] for k in ("companyId","taskId","runningSince")}], separators=(",",":")))' "$out/snapshot.json")"
      stop="am broadcast -f 32 -n $receiver -a $pkg.timer.STOP --es timers '$timers'"
      mark="$(lines)"
      said="$(sh_ "$stop")"
      grep -q 'Broadcast completed' <<<"$said" || fail "notification Stop: am said: $said"
      sleep 4
      crashes 'notification Stop'
      sh_ dumpsys notification --noredact >"$out/notifications-stopped.txt"
      grep -qE "pkg=$pkg_re .*id=7302|id=7302 .*pkg=$pkg_re|$pkg_re\|7302\|" "$out/notifications-stopped.txt" ||
        fail "the stopped card was not posted after the notification's Stop (notifications-stopped.txt)"
      sh_ "ls $data/commands" | grep -E '\.json$' >/dev/null ||
        fail "notification Stop: no command was queued"
      if logged_since "$mark" 'TimerDrainService: Drain service not started'; then
        ok "a Stop whose drain Android refused stayed queued for the next run, under the stopped card"
      elif has TimerDrainService; then
        await_drain_end 'notification Stop' >/dev/null
        ok "the notification's Stop queued the session, posted the stopped card and drained"
      fi
      crashes 'notification Stop drain'

      # The drain such a Stop starts when Android allows it: with the app
      # exempt from battery optimization (one of Android's documented
      # exemptions, as a notification tap's PendingIntent is another) the same
      # broadcast must start the drain, which ends well inside its budget.
      # After a force-stop: a refused start leaves a service record behind.
      if has TimerDrainService; then
        sh_ am force-stop "$pkg" >/dev/null
        sh_ "rm -rf $data/commands $data/timer_notification.json" >/dev/null
        sh_ "am broadcast -f 32 -n $receiver -a $pkg.timer.TICK" >/dev/null
        sleep 3
        sh_ dumpsys deviceidle whitelist "+$pkg" >/dev/null
        mark="$(lines)"
        said="$(sh_ "$stop")"
        grep -q 'Broadcast completed' <<<"$said" || fail "exempt Stop: am said: $said"
        waited="$(await_drain_end 'exempt Stop')"
        read -r ran seen <<<"$waited"
        sh_ dumpsys deviceidle whitelist "-$pkg" >/dev/null
        crashes 'exempt Stop'
        drain_refused 'exempt Stop' "$mark"
        [ "$seen" = 1 ] || fail "exempt Stop: the drain service was never seen running"
        [ "$ran" -lt "$boot_budget" ] ||
          fail "exempt Stop: the drain ran ${ran} s, its boot budget: Dart never answered"
        ok "with the app exempt, the notification's Stop started the drain, which ended in ${ran} s"
      fi
    else
      warn "skipped the timer notification: the snapshot could not be written as the app's"
    fi
    # Gone again, so nothing after this step reads a snapshot it didn't write.
    sh_ am force-stop "$pkg" >/dev/null
    sh_ "rm -rf $data /data/local/tmp/ninja-snapshot.json" >/dev/null
    sh_ cmd notification cancel_all "$pkg" >/dev/null 2>&1 || true
  fi
fi

# --- 4c. the Quick Settings tile ----------------------------------------------

# docs/timer-everywhere.md § The Quick Settings tile. The system UI binds the
# tile's service (exported, but only with BIND_QUICK_SETTINGS_TILE), so the
# shell's `cmd statusbar` stands in for the user: add it, open the shade (its
# onStartListening draws from the files) and tap it, each into a cold process.
# The tap needs the shade open, as a user's does: the system drops a click on a
# tile that isn't listening ("Managed to get click on non-listening state").
# After a force-stop it binds the tile again by itself, at once or 5 s later, so
# both steps wait for the process rather than a fixed time, and never for its
# "Start proc" line, which can come before the step starts reading.
# With no snapshot (4b removed its own) the tile reads "Open Invoice Ninja" and
# a tap opens the app, which must draw. Removed again after.
tile="$pkg/.homewidgets.TimerQuickSettingsTile"
if ! has TimerQuickSettingsTile; then
  note "skipped the Quick Settings tile: this build has none"
elif grep -qiE 'unknown|usage' <<<"$(sh_ cmd statusbar add-tile "$tile")"; then
  warn "skipped the Quick Settings tile: this system's statusbar command can't add one"
else
  # Added into a cold process too: its onTileAdded records it.
  sh_ cmd statusbar remove-tile "$tile" >/dev/null
  stop_cold 'tile added'
  sh_ cmd statusbar add-tile "$tile" >/dev/null
  sleep 3
  crashes 'tile added'
  stop_cold 'tile'
  sh_ cmd statusbar expand-settings >/dev/null
  wait_running 20 ||
    fail "tile drawn: the open shade never bound the tile (logcat.txt)"
  sleep 3
  crashes 'tile drawn'
  sh_ cmd statusbar collapse >/dev/null
  sleep 2
  stop_cold 'tile tap'
  mark="$(lines)"
  sh_ cmd statusbar expand-settings >/dev/null
  wait_running 20 ||
    fail "tile tap: the open shade never bound the tile (logcat.txt)"
  # Three taps at most, and only while none has arrived: the process has
  # started, but the tile may not be listening yet on a slow emulator.
  tapped=
  for try in 1 2 3; do
    sleep 2
    sh_ cmd statusbar click-tile "$tile" >/dev/null
    if wait_logged "$mark" 'TimerQuickSettingsTile: Tile tapped: ' 8; then
      tapped=yes
      break
    fi
    warn "tile tap: try $try did not reach the tile"
  done
  [ -n "$tapped" ] || fail "tile tap: the tile never logged its tap (logcat.txt)"
  logged_since "$mark" 'TimerQuickSettingsTile: Tile tapped: OpenApp' ||
    fail "tile tap: with no snapshot the tap must open the app (logcat.txt)"
  sleep "$settle"
  crashes 'tile tap'
  alive 'tile tap' >/dev/null
  drew 'tile tap' 07-tile-opened
  sh_ cmd statusbar remove-tile "$tile" >/dev/null
  sleep 2
  crashes 'tile removed'
  ok "the Quick Settings tile was added, drawn and tapped under R8, and its tap opened the app"

  # Its long-press: QS_TILE_PREFERENCES into DeepLinkReceiverActivity, which
  # hands Device Settings' link to the app (exported, so no root).
  stop_cold 'tile long-press'
  said="$(sh_ am start -W -a android.service.quicksettings.action.QS_TILE_PREFERENCES -n "$pkg/.DeepLinkReceiverActivity")"
  if grep -qE '^Error' <<<"$said"; then fail "tile long-press: am start said: $said"; fi
  sleep "$settle"
  crashes 'tile long-press'
  alive 'tile long-press' >/dev/null
  drew 'tile long-press' 08-tile-settings
  ok "the tile's long-press opened the app through the deep-link receiver"
fi

# --- 5. the system's own record of how the process ended ---------------------

if [ "$api" -ge 30 ]; then
  sh_ dumpsys activity exit-info "$pkg" >"$out/exit-info.txt" || true
  bad="$(grep -E 'reason=[0-9]+ \((CRASH|CRASH_NATIVE|ANR|INITIALIZATION_FAILURE)\)' "$out/exit-info.txt" || true)"
  [ -z "$bad" ] || {
    echo "$bad"
    fail "exit info: the system recorded a crash (above, exit-info.txt)"
  }
  ok "no crash, native crash or ANR in the system's exit records"
fi

dart="$(app_lines | grep -E ' E flutter +: |Unhandled Exception|MissingPluginException' | unallowed | head -n 20 || true)"
if [ -n "$dart" ]; then
  echo "$dart"
  warn "Dart logged errors (above); not a crash, but worth a look"
fi
ok "Android launch smoke passed on API $api"
