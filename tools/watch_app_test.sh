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

xcodebuild test \
  -project ios/Runner.xcodeproj \
  -scheme InvoiceNinjaWatch \
  -destination "id=$udid" \
  -derivedDataPath "$dd" \
  COMPILER_INDEX_STORE_ENABLE=NO \
  CODE_SIGNING_ALLOWED=NO
xcrun simctl shutdown "$udid" 2>/dev/null || true
