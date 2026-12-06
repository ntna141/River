#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build/release"
ARCHIVE="$BUILD_DIR/River.xcarchive"
BUCKET="${RIVER_BUCKET:-river-downloads}"
CLOUD_ENVIRONMENT="${RIVER_CLOUD_ENVIRONMENT:-Production}"

cd "$ROOT_DIR"
TEAM="$(sed -nE 's/^DEVELOPMENT_TEAM *= *//p' Local.xcconfig | tr -d '[:space:]')"
VERSION="$(sed -nE 's/^ *MARKETING_VERSION: *"?([^"]+)"?$/\1/p' project.yml)"
if [[ -z "$TEAM" || -z "$VERSION" ]]; then
  echo "Set DEVELOPMENT_TEAM in Local.xcconfig and MARKETING_VERSION in project.yml." >&2
  exit 1
fi
DMG="$BUILD_DIR/River-$VERSION.dmg"

rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR"

xcodegen generate --quiet
xcodebuild -project River.xcodeproj -scheme RiverMac -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$BUILD_DIR/derived" \
  -archivePath "$ARCHIVE" ARCHS=arm64 ONLY_ACTIVE_ARCH=NO -quiet archive

cat > "$BUILD_DIR/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>developer-id</string>
	<key>destination</key>
	<string>upload</string>
	<key>signingStyle</key>
	<string>automatic</string>
	<key>teamID</key>
	<string>$TEAM</string>
	<key>iCloudContainerEnvironment</key>
	<string>$CLOUD_ENVIRONMENT</string>
</dict>
</plist>
PLIST

xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$BUILD_DIR/ExportOptions.plist" \
  -exportPath "$BUILD_DIR/upload" -allowProvisioningUpdates

echo "Waiting for Apple to notarize River $VERSION"
TRIES=0
until xcodebuild -exportNotarizedApp -archivePath "$ARCHIVE" -exportPath "$BUILD_DIR/notarized" >"$BUILD_DIR/notarized.log" 2>&1; do
  TRIES=$((TRIES + 1))
  if [[ "$TRIES" -ge 120 ]]; then
    cat "$BUILD_DIR/notarized.log" >&2
    exit 1
  fi
  sleep 15
done

APP="$BUILD_DIR/notarized/River.app"
xcrun stapler validate "$APP"
spctl --assess --type execute "$APP"

STAGE="$BUILD_DIR/dmg"
mkdir -p "$STAGE"
/usr/bin/ditto "$APP" "$STAGE/River.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname River -srcfolder "$STAGE" -ov -format UDZO -quiet "$DMG"
codesign --sign "Developer ID Application" --timestamp "$DMG"
echo "$DMG"

if [[ "${1:-}" == "--upload" ]]; then
  if [[ -z "${CLOUDFLARE_ACCOUNT_ID:-}" ]]; then
    echo "Set CLOUDFLARE_ACCOUNT_ID to the account that owns the $BUCKET bucket." >&2
    exit 1
  fi
  npx --yes wrangler r2 object put "$BUCKET/River-$VERSION.dmg" --file "$DMG" --content-type application/x-apple-diskimage --remote
  npx --yes wrangler r2 object put "$BUCKET/River.dmg" --file "$DMG" --content-type application/x-apple-diskimage --remote
fi
