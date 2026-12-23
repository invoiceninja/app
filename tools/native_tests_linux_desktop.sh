#!/usr/bin/env bash
# Runs automatic timesheets' Linux recorder for real: a virtual X server, two
# private message buses and made-up programs (docs/native-tests.md). Linux
# only; takes about a minute and a half.
#
# Needs: clang++, GTK 3's development files, Xvfb and dbus.
set -euo pipefail
cd "$(dirname "$0")/.."

work="$(mktemp -d)"
pids=()
cleanup() {
  for pid in "${pids[@]}"; do kill "$pid" 2>/dev/null || true; done
  rm -rf "$work"
}
trap cleanup EXIT

read -ra flags < <(pkg-config --cflags --libs gtk+-3.0 x11 xext gio-unix-2.0)
clang++ -std=c++17 -g -Wall -Wextra -Werror -fsanitize=address,undefined \
  -fno-sanitize-recover=undefined -Ilinux/runner \
  native_tests/linux_desktop/recorder_run.cc linux/runner/activity_recorder.cc \
  -o "$work/recorder_run" "${flags[@]}"

# The programs that are "installed": one that opens web links, two that don't.
apps="$work/data/applications"
mkdir -p "$apps"
program() {
  printf '[Desktop Entry]\nType=Application\nName=%s\nExec=true %%u\nStartupWMClass=%s\n%s\n' \
    "$2" "$3" "${4:-}" >"$apps/$1.desktop"
}
program writer 'Acme Writer' Acme-Writer
program kiosk Kiosk Kiosk
program surf Surf SurfClass 'MimeType=x-scheme-handler/https;'
printf '[MIME Cache]\nx-scheme-handler/https=surf.desktop;\n' >"$apps/mimeinfo.cache"

# A bus of our own each: a stand-in for logind can't take the real one's name.
bus() {
  dbus-daemon --session --fork --print-address=1 --print-pid=1
}
{ read -r session_address; read -r session_pid; } < <(bus)
{ read -r system_address; read -r system_pid; } < <(bus)
pids+=("$session_pid" "$system_pid")

Xvfb -displayfd 3 -screen 0 800x600x24 3>"$work/display" >/dev/null 2>&1 &
pids+=("$!")
for _ in $(seq 50); do
  [ -s "$work/display" ] && break
  sleep 0.1
done

# GTK's own leaks are not ours to find.
env -u WAYLAND_DISPLAY -u XDG_SESSION_ID -u SNAP -u FLATPAK_ID \
  DISPLAY=":$(cat "$work/display")" XDG_SESSION_TYPE=x11 \
  XDG_DATA_HOME="$work/home" XDG_DATA_DIRS="$work/data" \
  XDG_CONFIG_HOME="$work/config" \
  DBUS_SESSION_BUS_ADDRESS="$session_address" \
  DBUS_SYSTEM_BUS_ADDRESS="$system_address" SYSTEM_BUS_PID="$system_pid" \
  NO_AT_BRIDGE=1 GTK_A11Y=none ASAN_OPTIONS=detect_leaks=0 \
  timeout 240 "$work/recorder_run"
