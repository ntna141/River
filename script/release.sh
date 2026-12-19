#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build/release"
ARCHIVE="$BUILD_DIR/River.xcarchive"
BUCKET="${RIVER_BUCKET:-river-downloads}"
DOWNLOAD_URL="${RIVER_DOWNLOAD_URL:-https://dl.abstractions.sh}"
DOWNLOAD_URL="${DOWNLOAD_URL%/}"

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
TEAM="${APPLE_TEAM_ID:-}"
if [[ -z "$TEAM" && -f Local.xcconfig ]]; then
  TEAM="$(sed -nE 's/^DEVELOPMENT_TEAM *= *//p' Local.xcconfig | tr -d '[:space:]')"
fi
source script/release-version.sh
if [[ -z "$TEAM" ]]; then
  echo "Set DEVELOPMENT_TEAM in Local.xcconfig or APPLE_TEAM_ID." >&2
  exit 1
fi

NOTARY=()
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  NOTARY=(--keychain-profile "$NOTARY_PROFILE")
elif [[ -n "${APPLE_ID:-}" && -n "${APPLE_APP_PASSWORD:-}" ]]; then
  NOTARY=(--apple-id "$APPLE_ID" --password "$APPLE_APP_PASSWORD" --team-id "$TEAM")
fi
if [[ "$RESUME" == 1 && "${#NOTARY[@]}" -gt 0 ]]; then
  echo "--resume only applies when Xcode's account does the notarizing." >&2
  exit 2
fi
STYLE=automatic
if [[ -n "${CI:-}" ]]; then
  STYLE=manual
fi
DESTINATION=upload
if [[ "${#NOTARY[@]}" -gt 0 ]]; then
  DESTINATION=export
fi
if [[ "$UPLOAD" == 1 && -z "${CLOUDFLARE_ACCOUNT_ID:-}" ]]; then
  echo "Set CLOUDFLARE_ACCOUNT_ID to the account that owns the $BUCKET bucket." >&2
  exit 1
fi
DMG="$BUILD_DIR/River-$VERSION.dmg"
if [[ ${GITHUB_REF:-} == refs/heads/* ]]; then
  DMG="$BUILD_DIR/River-$VERSION-$BUILD_NUMBER.dmg"
fi

if [[ "$RESUME" == 0 ]]; then
  rm -rf "$BUILD_DIR"
  mkdir -p "$BUILD_DIR"

  SIGNING=()
  CERTIFICATE_OPTION=""
  PROVISIONING=(-allowProvisioningUpdates)
  if [[ "$STYLE" == manual ]]; then
    SIGNING=(CODE_SIGN_STYLE=Manual "CODE_SIGN_IDENTITY=Developer ID Application" "DEVELOPMENT_TEAM=$TEAM")
    : "${RIVER_MAC_PROVISIONING_PROFILE:?Missing Developer ID provisioning profile}"
    SIGNING+=(CODE_SIGN_ENTITLEMENTS=)
    CERTIFICATE_OPTION="<key>signingCertificate</key><string>Developer ID Application</string>"
    PROVISIONING=()
  fi
  if [[ -n "${SPARKLE_PUBLIC_KEY:-}" ]]; then
    SIGNING+=("RIVER_SPARKLE_PUBLIC_KEY=$SPARKLE_PUBLIC_KEY")
  fi

  xcodegen generate --quiet
  xcodebuild -project River.xcodeproj -scheme RiverMac -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$BUILD_DIR/derived" \
    -archivePath "$ARCHIVE" ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
    "${VERSION_SETTINGS[@]}" ${SIGNING[@]+"${SIGNING[@]}"} -quiet archive

  cat > "$BUILD_DIR/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key><string>developer-id</string>
	<key>destination</key><string>$DESTINATION</string>
	<key>signingStyle</key><string>$STYLE</string>
	<key>teamID</key><string>$TEAM</string>
	$CERTIFICATE_OPTION
	<key>iCloudContainerEnvironment</key><string>Production</string>
</dict>
</plist>
PLIST

  xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$BUILD_DIR/ExportOptions.plist" \
    -exportPath "$BUILD_DIR/$DESTINATION" ${PROVISIONING[@]+"${PROVISIONING[@]}"}
fi

echo "Waiting for Apple to notarize River $VERSION"
if [[ "${#NOTARY[@]}" -gt 0 ]]; then
  rm -rf "$BUILD_DIR/notarized"
  mkdir -p "$BUILD_DIR/notarized"
  /usr/bin/ditto "$BUILD_DIR/export/River.app" "$BUILD_DIR/notarized/River.app"
  if [[ "$STYLE" == manual ]]; then
    APP="$BUILD_DIR/notarized/River.app"
    PROFILE="$APP/Contents/embedded.provisionprofile"
    printf '%s' "$RIVER_MAC_PROVISIONING_PROFILE" | base64 --decode > "$PROFILE"
    ENTITLEMENTS="$BUILD_DIR/production.plist"
    ID="$(plutil -extract CFBundleIdentifier raw "$APP/Contents/Info.plist")"
    test "$(plutil -extract RiverCloudContainer raw "$APP/Contents/Info.plist")" = iCloud.app.syncedvector.river
    security cms -D -i "$PROFILE" > "$BUILD_DIR/profile.plist"
    test "$(plutil -extract 'Entitlements.com\.apple\.application-identifier' raw "$BUILD_DIR/profile.plist")" = "$TEAM.$ID"
    cp macOS/RiverMac.entitlements "$ENTITLEMENTS"
    plutil -insert 'com\.apple\.application-identifier' -string "$TEAM.$ID" "$ENTITLEMENTS"
    plutil -insert 'com\.apple\.developer\.team-identifier' -string "$TEAM" "$ENTITLEMENTS"
    plutil -replace 'com\.apple\.developer\.aps-environment' -string production "$ENTITLEMENTS"
    plutil -replace 'com\.apple\.developer\.icloud-container-identifiers' -json '["iCloud.app.syncedvector.river"]' "$ENTITLEMENTS"
    codesign --force --options runtime --timestamp --sign "Developer ID Application" --entitlements "$ENTITLEMENTS" "$APP"
    codesign --verify --deep --strict "$APP"
  fi
  /usr/bin/ditto -c -k --keepParent "$BUILD_DIR/notarized/River.app" "$BUILD_DIR/River.zip"
  xcrun notarytool submit "$BUILD_DIR/River.zip" "${NOTARY[@]}" --wait
  xcrun stapler staple "$BUILD_DIR/notarized/River.app"
else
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
fi

APP="$BUILD_DIR/notarized/River.app"
ENTITLEMENTS="$BUILD_DIR/entitlements.plist"
codesign -d --entitlements - --xml "$APP" > "$ENTITLEMENTS"
test "$(plutil -extract 'com\.apple\.developer\.icloud-container-environment' raw "$ENTITLEMENTS")" = Production
test "$(plutil -extract 'com\.apple\.developer\.icloud-container-identifiers.0' raw "$ENTITLEMENTS")" = iCloud.app.syncedvector.river
test "$(plutil -extract 'com\.apple\.developer\.icloud-services.0' raw "$ENTITLEMENTS")" = CloudKit
xcrun stapler validate "$APP"
spctl --assess --type execute "$APP"

STAGE="$BUILD_DIR/dmg"
rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
/usr/bin/ditto "$APP" "$STAGE/River.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname River -srcfolder "$STAGE" -ov -format UDZO -quiet "$DMG"
codesign --sign "Developer ID Application" --timestamp "$DMG"
if [[ "${#NOTARY[@]}" -gt 0 ]]; then
  xcrun notarytool submit "$DMG" "${NOTARY[@]}" --wait
  xcrun stapler staple "$DMG"
  spctl --assess --type open --context context:primary-signature "$DMG"
fi
echo "$DMG"

GENERATE_APPCAST="$BUILD_DIR/derived/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast"
APPCAST=""
if [[ -x "$GENERATE_APPCAST" ]]; then
  APPCAST_DIR="$BUILD_DIR/appcast"
  rm -rf "$APPCAST_DIR"
  mkdir -p "$APPCAST_DIR"
  cp "$DMG" "$APPCAST_DIR/"
  if [[ -n "${SPARKLE_PRIVATE_KEY:-}" ]]; then
    printf '%s\n' "$SPARKLE_PRIVATE_KEY" | "$GENERATE_APPCAST" \
      --ed-key-file - \
      --download-url-prefix "$DOWNLOAD_URL/" \
      --link "https://abstractions.sh/river" \
      "$APPCAST_DIR"
    APPCAST="$APPCAST_DIR/appcast.xml"
  elif [[ -z "${CI:-}" ]]; then
    "$GENERATE_APPCAST" \
      --download-url-prefix "$DOWNLOAD_URL/" \
      --link "https://abstractions.sh/river" \
      "$APPCAST_DIR"
    APPCAST="$APPCAST_DIR/appcast.xml"
  elif [[ "$UPLOAD" == 1 ]]; then
    echo "Set SPARKLE_PRIVATE_KEY to sign appcast.xml." >&2
    exit 1
  fi
fi

upload_object() {
  local FILE="$1"
  local NAME="$2"
  local CONTENT_TYPE="$3"
  local CACHE_CONTROL="${4:-}"
  local EXTRA=()
  if [[ -n "$CACHE_CONTROL" ]]; then
    EXTRA+=(--cache-control "$CACHE_CONTROL")
  fi
  if [[ -n "${R2_ACCESS_KEY_ID:-}" && -n "${R2_SECRET_ACCESS_KEY:-}" ]]; then
    AWS_ACCESS_KEY_ID="$R2_ACCESS_KEY_ID" AWS_SECRET_ACCESS_KEY="$R2_SECRET_ACCESS_KEY" AWS_DEFAULT_REGION=auto \
      AWS_REQUEST_CHECKSUM_CALCULATION=when_required AWS_RESPONSE_CHECKSUM_VALIDATION=when_required \
      aws s3 cp "$FILE" "s3://$BUCKET/$NAME" --endpoint-url "https://$CLOUDFLARE_ACCOUNT_ID.r2.cloudflarestorage.com" \
      --content-type "$CONTENT_TYPE" ${EXTRA[@]+"${EXTRA[@]}"} --only-show-errors
  else
    npx --yes wrangler r2 object put "$BUCKET/$NAME" --file "$FILE" --content-type "$CONTENT_TYPE" ${EXTRA[@]+"${EXTRA[@]}"} --remote
  fi
}

if [[ "$UPLOAD" == 1 ]]; then
  CACHE="public, max-age=300"
  upload_object "$DMG" "${DMG##*/}" application/x-apple-diskimage "$CACHE"
  upload_object "$DMG" River.dmg application/x-apple-diskimage "$CACHE"
  if [[ -n "$APPCAST" ]]; then
    upload_object "$APPCAST" appcast.xml application/xml no-cache
  fi
fi
