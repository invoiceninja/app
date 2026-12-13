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
    xcodebuild test \
      -scheme HomeWidgetsTests \
      -destination "id=$udid" \
      -derivedDataPath .build/xcode \
      CODE_SIGNING_ALLOWED=NO
    ;;
  *)
    echo "usage: $0 [macos|ios]" >&2
    exit 2
    ;;
esac
