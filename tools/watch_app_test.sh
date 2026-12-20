#!/usr/bin/env bash
# The Apple Watch app's tests (docs/watch-apps.md § Apple Watch app): the
# core's on the Mac (`swift test`), then the whole test bundle — the core's
# again, the store, and every screen and complication rendered — on a
# watchOS Simulator, and then the app itself, launched and kept up for 20 s.
# macOS only; CI's apple-ios job.
#
#   tools/watch_app_test.sh [derived-data-path]
#
# Needs Flutter's generated xcconfig (`flutter pub get`) for the version the
# watch targets read. Downloads the watchOS Simulator runtime if the Mac has
# none of watchOS 11 or later (several GB; CI's image may not carry it), and
# creates a watch device when the runtime has none.
set -euo pipefail
cd "$(dirname "$0")/.."
dd="${1:-build/watch_derived_data}"

swift test --package-path ios/WatchCore --scratch-path "$dd/spm"

# The newest watchOS (11 or later) runtime's identifier, compared as version
# numbers (10 < 9 as text).
runtime_id() {
  xcrun simctl list runtimes available -j | python3 -c '
import json, sys
best = None
for r in json.load(sys.stdin)["runtimes"]:
    if r.get("platform") != "watchOS" or not r.get("isAvailable", True):
        continue
    version = tuple(int(p) for p in r["version"].split(".") if p.isdigit())
    if version >= (11,) and (best is None or version > best[0]):
        best = (version, r["identifier"])
if best:
    print(best[1])
'
}

# A watch device on [runtime], created if there is none.
device_id() {
  local runtime="$1"
  local udid
  udid="$(xcrun simctl list devices available -j | python3 -c '
import json, sys
for d in json.load(sys.stdin)["devices"].get(sys.argv[1], []):
    if d.get("isAvailable", True):
        print(d["udid"])
        break
' "$runtime")"
  if [ -z "$udid" ]; then
    local type
    type="$(xcrun simctl list devicetypes -j | python3 -c '
import json, sys
types = [t for t in json.load(sys.stdin)["devicetypes"] if t.get("productFamily") == "Apple Watch"]
print(types[-1]["identifier"] if types else "")
')"
    [ -n "$type" ] || return 0
    udid="$(xcrun simctl create "Invoice Ninja watch tests" "$type" "$runtime")"
  fi
  echo "$udid"
}

runtime="$(runtime_id || true)"
if [ -z "$runtime" ]; then
  echo "No watchOS 11+ Simulator runtime: downloading it."
  xcodebuild -downloadPlatform watchOS
  runtime="$(runtime_id || true)"
fi
if [ -z "$runtime" ]; then
  echo "::error::No watchOS 11 or later Simulator runtime available." >&2
  exit 1
fi
udid="$(device_id "$runtime" || true)"
if [ -z "$udid" ]; then
  echo "::error::No watchOS Simulator device for $runtime, and none could be created." >&2
  exit 1
fi
echo "watchOS Simulator: $udid ($runtime)"

# Booted and settled first: xcodebuild boots a shut-down device itself and
# then asks it to launch the test host at once, which watchOS can refuse
# while it is still starting ("Busy: Application has termination
# assertions"), or the test runner can hang without ever connecting ("The
# test runner hung before establishing connection"; both on CI, 2026-12-14,
# with the code of a green run), or the host is killed while it bootstraps
# ("Early unexpected exit, operation never finished bootstrapping ... Test
# crashed with signal kill before establishing connection"; CI run
# 50617338114, 2026-12-20, the watch app's code unchanged since a green run
# whose first try had hung). Those Simulator failures, where no test ran,
# and only those, get one more try on a freshly rebooted device; a failing
# test still fails at once. Only this device is ever shut down.
boot_ready() {
  xcrun simctl boot "$udid" 2>/dev/null || true
  xcrun simctl bootstatus "$udid" -b >/dev/null
}
test_log="$(mktemp)"
run_tests() {
  xcodebuild test \
    -project ios/Runner.xcodeproj \
    -scheme InvoiceNinjaWatch \
    -destination "id=$udid" \
    -derivedDataPath "$dd" \
    COMPILER_INDEX_STORE_ENABLE=NO \
    CODE_SIGNING_ALLOWED=NO 2>&1 | tee "$test_log"
}
boot_ready
if ! run_tests; then
  if grep -Eq 'termination assertions|test runner hung before establishing connection|Failed to install or launch the test runner|Test runner never began executing tests|operation never finished bootstrapping|crashed with signal kill before establishing connection' "$test_log"; then
    echo "::warning::The watch Simulator never ran the tests (the test host was refused or its runner hung); rebooting it and trying once more."
    xcrun simctl shutdown "$udid" 2>/dev/null || true
    boot_ready
    run_tests
  else
    exit 1
  fi
fi

# The whole app, launched as a user would: RootView's NavigationStack, sheet
# and TimelineView run in a real window, which the render tests' ImageRenderer
# cannot draw. With no iPhone it waits on Looking; it must still be alive
# 20 s later and leave no crash report.
app="$dd/Build/Products/Debug-watchsimulator/InvoiceNinjaWatch.app"
reports="$HOME/Library/Logs/DiagnosticReports"
marker="$(mktemp)"
xcrun simctl boot "$udid" 2>/dev/null || true
xcrun simctl bootstatus "$udid" -b >/dev/null
# The test run's own copy is uninstalled by the Simulator after xcodebuild
# returns (appconduitd), and an install racing that uninstall fails with
# IXErrorDomain 24 "Uninstall requested" (CI, 2026-12-15, after every test
# passed). Up to three tries, a few seconds apart; any other failure, or a
# third, still fails the step.
installed=no
for attempt in 1 2 3; do
  if xcrun simctl install "$udid" "$app"; then installed=yes; break; fi
  echo "::warning::Installing the watch app for the launch check failed (try $attempt); waiting for the Simulator's uninstall to finish."
  sleep 5
done
[ "$installed" = yes ] || { echo "::error::The watch app could not be installed for the launch check." >&2; exit 1; }
pid="$(xcrun simctl launch "$udid" com.invoiceninja.admin.watchkitapp | awk '{print $NF}')"
sleep 20
crashes="$(find "$reports" -name 'InvoiceNinjaWatch*' -newer "$marker" 2>/dev/null || true)"
alive=yes
kill -0 "$pid" 2>/dev/null || alive=no
xcrun simctl terminate "$udid" com.invoiceninja.admin.watchkitapp 2>/dev/null || true
xcrun simctl shutdown "$udid" 2>/dev/null || true
rm -f "$marker"
if [ "$alive" != yes ] || [ -n "$crashes" ]; then
  echo "::error::The watch app did not stay up for 20 s after launch (pid $pid, alive: $alive)." >&2
  for f in $crashes; do head -c 6000 "$f" >&2; echo >&2; done
  exit 1
fi
echo "The watch app launched and stayed up (pid $pid)."
