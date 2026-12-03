#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-run}"
APP_NAME="River"
SCHEME="RiverMac"
BUNDLE_ID="app.syncedvector.river.mac"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/Build/Products/Debug/$APP_NAME.app"

SIGNING=()
if [[ "${SIGN:-1}" == "0" ]]; then
  SIGNING=(CODE_SIGNING_ALLOWED=NO)
fi

pkill -x "$APP_NAME" >/dev/null 2>&1 || true

cd "$ROOT_DIR"
xcodegen generate --quiet
xcodebuild -project River.xcodeproj -scheme "$SCHEME" -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$BUILD_DIR" -quiet ${SIGNING[@]+"${SIGNING[@]}"} build

open_app() {
  /usr/bin/open -n "$APP_BUNDLE"
}

case "$MODE" in
  run)
    open_app
    ;;
  --debug|debug)
    lldb -- "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
    ;;
  --logs|logs)
    open_app
    /usr/bin/log stream --info --style compact --predicate "process == \"$APP_NAME\""
    ;;
  --telemetry|telemetry)
    open_app
    /usr/bin/log stream --info --style compact --predicate "subsystem == \"$BUNDLE_ID\""
    ;;
  --verify|verify)
    open_app
    sleep 2
    pgrep -x "$APP_NAME" >/dev/null
    ;;
  *)
    echo "usage: $0 [run|--debug|--logs|--telemetry|--verify]" >&2
    exit 2
    ;;
esac
