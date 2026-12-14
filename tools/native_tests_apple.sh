#!/usr/bin/env bash
# Runs the Apple native unit tests in native_tests/apple (docs/native-tests.md).
#
#   tools/native_tests_apple.sh macos   # swift test: the widgets and the menu bar timer, on this Mac
#   tools/native_tests_apple.sh ios     # the widget tests and the Live Activity, on an iOS Simulator
#
# Neither builds the Flutter app or opens its window, so both run on a hosted
# runner with no Metal device. Any failing test, and any trap, exits non-zero.
set -euo pipefail
cd "$(dirname "$0")/../native_tests/apple"

case "${1:-macos}" in
  macos)
    swift test --parallel --num-workers 2
    ;;
  ios)
    # The newest iOS runtime's first iPhone: the image's own default moves.
    udid="$(xcrun simctl list devices available -j | python3 -c '
import json, sys
devices = json.load(sys.stdin)["devices"]
def version(runtime):
    tail = runtime.rsplit("iOS-", 1)[-1]
    return [int(p) for p in tail.split("-") if p.isdigit()]
ios = sorted((r for r in devices if ".iOS-" in r), key=version, reverse=True)
for runtime in ios:
    for d in devices[runtime]:
        if d["name"].startswith("iPhone"):
            print(d["udid"])
            sys.exit(0)
sys.exit("no available iPhone simulator")
')"
    echo "iOS Simulator: $udid"
    # Booted and settled first, and one more try on a rebooted device when the
    # Simulator never ran the tests ("The test runner hung before establishing
    # connection", CI 2026-12-14, with the code of a green run); a failing test
    # still fails at once. The same guard as tools/watch_app_test.sh.
    boot_ready() {
      xcrun simctl boot "$udid" 2>/dev/null || true
      xcrun simctl bootstatus "$udid" -b >/dev/null
    }
    test_log="$(mktemp)"
    run_tests() {
      xcodebuild test \
        -scheme HomeWidgetsTests \
        -destination "id=$udid" \
        -derivedDataPath .build/xcode \
        CODE_SIGNING_ALLOWED=NO 2>&1 | tee "$test_log"
    }
    boot_ready
    if ! run_tests; then
      if grep -Eq 'termination assertions|test runner hung before establishing connection|Failed to install or launch the test runner|Test runner never began executing tests' "$test_log"; then
        echo "::warning::The iOS Simulator never ran the tests (the test host was refused or its runner hung); rebooting it and trying once more."
        xcrun simctl shutdown "$udid" 2>/dev/null || true
        boot_ready
        run_tests
      else
        exit 1
      fi
    fi
    ;;
  *)
    echo "usage: $0 [macos|ios]" >&2
    exit 2
    ;;
esac
