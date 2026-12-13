#!/usr/bin/env bash
# The Apple Watch app's tests (docs/watch-apps.md § Apple Watch app): the
# core's on the Mac (`swift test`), then the whole test bundle — the core's
# again, the store, and every screen and complication rendered — on a
# watchOS Simulator. macOS only; CI's apple-ios job.
#
#   tools/watch_app_test.sh [derived-data-path]
#
# Needs Flutter's generated xcconfig (`flutter pub get`) for the version the
# watch targets read. Downloads the watchOS Simulator runtime if the Mac has
# none (several GB; CI's image may not carry it).
set -euo pipefail
cd "$(dirname "$0")/.."
dd="${1:-build/watch_derived_data}"

swift test --package-path ios/WatchCore --scratch-path "$dd/spm"

device_id() {
  xcrun simctl list devices available -j | python3 -c '
import json, sys
devices = json.load(sys.stdin)["devices"]
for runtime in sorted(devices, reverse=True):
    if "watchOS" in runtime:
        for d in devices[runtime]:
            if d.get("isAvailable", True):
                print(d["udid"])
                sys.exit(0)
'
}

udid="$(device_id || true)"
if [ -z "$udid" ]; then
  echo "No watchOS Simulator: downloading the runtime."
  xcodebuild -downloadPlatform watchOS
  udid="$(device_id || true)"
fi
if [ -z "$udid" ]; then
  echo "::error::No watchOS Simulator device available." >&2
  exit 1
fi

xcodebuild test \
  -project ios/Runner.xcodeproj \
  -scheme InvoiceNinjaWatch \
  -destination "id=$udid" \
  -derivedDataPath "$dd" \
  CODE_SIGNING_ALLOWED=NO
xcrun simctl shutdown "$udid" 2>/dev/null || true
