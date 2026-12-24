#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DERIVED_DATA="${DERIVED_DATA:-/tmp/RiverFuzzDD}"
VIDEO_OUT="${VIDEO_OUT:-/tmp/river_ios_editor_fuzz.mp4}"
FUZZ_SEED="${FUZZ_SEED:-42}"
FUZZ_STEPS="${FUZZ_STEPS:-12}"

UDID="${SIMULATOR_UDID:-}"
if [[ -z "$UDID" ]]; then
  UDID="$(xcrun simctl list devices booted -j | python3 -c '
import json, sys
data = json.load(sys.stdin)
for runtime, devs in data.get("devices", {}).items():
    if "iOS" not in runtime:
        continue
    for d in devs:
        if d.get("state") == "Booted" and "iPhone" in d.get("name", ""):
            print(d["udid"])
            sys.exit(0)
' || true)"
fi

if [[ -z "$UDID" ]]; then
  UDID="$(xcrun simctl list devices available -j | python3 -c '
import json, sys
data = json.load(sys.stdin)
for runtime, devs in sorted(data.get("devices", {}).items(), reverse=True):
    if "iOS" not in runtime:
        continue
    for d in devs:
        if d.get("isAvailable") and "iPhone" in d.get("name", ""):
            print(d["udid"])
            sys.exit(0)
' || true)"
  if [[ -z "$UDID" ]]; then
    echo "No available iPhone simulator found" >&2
    exit 1
  fi
  xcrun simctl boot "$UDID"
  xcrun simctl bootstatus "$UDID" -b
fi

xcrun simctl spawn "$UDID" defaults write com.apple.keyboard.preferences AutomaticMinimizationEnabled -bool false
xcrun simctl spawn "$UDID" defaults write com.apple.Preferences AutomaticMinimizationEnabled -bool false

cd "$ROOT_DIR"
xcodegen generate --quiet

xcodebuild test \
  -project River.xcodeproj \
  -scheme River \
  -destination "id=$UDID" \
  -derivedDataPath "$DERIVED_DATA" \
  CODE_SIGNING_ALLOWED=NO \
  -only-testing:RiverTests \
  -only-testing:RiverUITests/EditorBlocksUITests

xcrun simctl io "$UDID" recordVideo --codec=h264 --force "$VIDEO_OUT" &
REC_PID=$!
trap 'kill -INT "$REC_PID" 2>/dev/null || true; wait "$REC_PID" 2>/dev/null || true' EXIT
sleep 0.5

TEST_STATUS=0
TEST_RUNNER_FUZZ_SEED="$FUZZ_SEED" TEST_RUNNER_FUZZ_STEPS="$FUZZ_STEPS" \
xcodebuild test \
  -project River.xcodeproj \
  -scheme River \
  -destination "id=$UDID" \
  -derivedDataPath "$DERIVED_DATA" \
  CODE_SIGNING_ALLOWED=NO \
  -only-testing:RiverUITests/EditorFuzzUITests || TEST_STATUS=$?

kill -INT "$REC_PID" 2>/dev/null || true
wait "$REC_PID" 2>/dev/null || true
trap - EXIT

if [[ "$TEST_STATUS" -ne 0 ]]; then
  echo "RiverUITests failed (recording kept at $VIDEO_OUT)" >&2
  exit "$TEST_STATUS"
fi

python3 "$ROOT_DIR/script/check_editor_video.py" "$VIDEO_OUT"
