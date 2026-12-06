#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build/release"
ARCHIVE="$BUILD_DIR/River.xcarchive"
BUCKET="${RIVER_BUCKET:-river-downloads}"
CLOUD_ENVIRONMENT="${RIVER_CLOUD_ENVIRONMENT:-}"

RESUME=0
UPLOAD=0
for ARGUMENT in "$@"; do
  case "$ARGUMENT" in
    --resume) RESUME=1 ;;
    --upload) UPLOAD=1 ;;
    *)
      echo "usage: $0 [--resume] [--upload]" >&2
      exit 2
      ;;
  esac
done

cd "$ROOT_DIR"
TEAM="$(sed -nE 's/^DEVELOPMENT_TEAM *= *//p' Local.xcconfig | tr -d '[:space:]')"
VERSION="$(sed -nE 's/^ *MARKETING_VERSION: *"?([^"]+)"?$/\1/p' project.yml)"
if [[ -z "$TEAM" || -z "$VERSION" ]]; then
  echo "Set DEVELOPMENT_TEAM in Local.xcconfig and MARKETING_VERSION in project.yml." >&2
  exit 1
fi
if [[ "$UPLOAD" == 1 && -z "${CLOUDFLARE_ACCOUNT_ID:-}" ]]; then
  echo "Set CLOUDFLARE_ACCOUNT_ID to the account that owns the $BUCKET bucket." >&2
  exit 1
fi
DMG="$BUILD_DIR/River-$VERSION.dmg"

if [[ "$RESUME" == 0 ]]; then
  rm -rf "$BUILD_DIR"
  mkdir -p "$BUILD_DIR"

  SIGNING=()
  CLOUD_OPTION=""
  if [[ -z "$CLOUD_ENVIRONMENT" ]]; then
    SIGNING=(CODE_SIGN_ENTITLEMENTS=)
  else
    CLOUD_OPTION="<key>iCloudContainerEnvironment</key><string>$CLOUD_ENVIRONMENT</string>"
  fi

  xcodegen generate --quiet
  xcodebuild -project River.xcodeproj -scheme RiverMac -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$BUILD_DIR/derived" \
    -archivePath "$ARCHIVE" ARCHS=arm64 ONLY_ACTIVE_ARCH=NO ${SIGNING[@]+"${SIGNING[@]}"} -quiet archive

  cat > "$BUILD_DIR/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key><string>developer-id</string>
	<key>destination</key><string>upload</string>
	<key>signingStyle</key><string>automatic</string>
	<key>teamID</key><string>$TEAM</string>
	$CLOUD_OPTION
</dict>
</plist>
PLIST

  xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$BUILD_DIR/ExportOptions.plist" \
    -exportPath "$BUILD_DIR/upload" -allowProvisioningUpdates
fi

echo "Waiting for Apple to notarize River $VERSION"
TRIES=0
rm -rf "$BUILD_DIR/notarized"
until xcodebuild -exportNotarizedApp -archivePath "$ARCHIVE" -exportPath "$BUILD_DIR/notarized" >"$BUILD_DIR/notarized.log" 2>&1; do
  TRIES=$((TRIES + 1))
  if [[ "$TRIES" -ge 120 ]]; then
    cat "$BUILD_DIR/notarized.log" >&2
    echo "Not notarized yet. Run $0 --resume to keep waiting." >&2
    exit 1
  fi
  sleep 15
done

APP="$BUILD_DIR/notarized/River.app"
xcrun stapler validate "$APP"
spctl --assess --type execute "$APP"

STAGE="$BUILD_DIR/dmg"
rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
/usr/bin/ditto "$APP" "$STAGE/River.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname River -srcfolder "$STAGE" -ov -format UDZO -quiet "$DMG"
codesign --sign "Developer ID Application" --timestamp "$DMG"
echo "$DMG"

if [[ "$UPLOAD" == 1 ]]; then
  npx --yes wrangler r2 object put "$BUCKET/River-$VERSION.dmg" --file "$DMG" --content-type application/x-apple-diskimage --remote
  npx --yes wrangler r2 object put "$BUCKET/River.dmg" --file "$DMG" --content-type application/x-apple-diskimage --remote
fi
