#!/usr/bin/env bash
set -euo pipefail

case "$*" in
  --upload) destination=upload ;;
  --verify) destination=export ;;
  *) echo "Usage: $0 --upload|--verify" >&2; exit 2 ;;
esac

cd "$(dirname "$0")/.."
source script/release-version.sh
team="${APPLE_TEAM_ID:-}"
if [[ -z "$team" && -f Local.xcconfig ]]; then
  team="$(awk -F= '/^DEVELOPMENT_TEAM *=/ {gsub(/[[:space:]]/, "", $2); print $2}' Local.xcconfig)"
fi
if [[ ! "$team" =~ ^[A-Z0-9]{10}$ ]]; then
  echo "Set DEVELOPMENT_TEAM in Local.xcconfig or APPLE_TEAM_ID in the environment." >&2
  exit 1
fi

mkdir -p build
output="$(mktemp -d "$PWD/build/testflight.XXXXXXXX")"
archive_args=(-archivePath "$output/River.xcarchive")
if [[ -z "${IOS_PROFILE_UUID:-}" || "$destination" == upload ]]; then
  archive_args+=(-allowProvisioningUpdates)
fi
if [[ -n "${ASC_KEY_PATH:-}" ]]; then
  archive_args+=(
    -authenticationKeyPath "$ASC_KEY_PATH"
    -authenticationKeyID "${ASC_KEY_ID:?Missing ASC_KEY_ID}"
    -authenticationKeyIssuerID "${ASC_ISSUER_ID:?Missing ASC_ISSUER_ID}"
  )
fi

options="$output/ExportOptions.plist"
plutil -create xml1 "$options"
plutil -insert method -string app-store-connect "$options"
plutil -insert destination -string "$destination" "$options"
archive_signing=("DEVELOPMENT_TEAM=$team")
if [[ -n "${IOS_PROFILE_UUID:-}" ]]; then
  archive_signing+=(CODE_SIGN_STYLE=Manual "CODE_SIGN_IDENTITY=Apple Distribution" "RIVER_IOS_PROFILE_UUID=$IOS_PROFILE_UUID")
  archive_signing+=("RIVER_SHARE_PROFILE_UUID=${IOS_SHARE_PROFILE_UUID:?Missing IOS_SHARE_PROFILE_UUID}")
  plutil -insert signingStyle -string manual "$options"
  plutil -insert signingCertificate -string "Apple Distribution" "$options"
  plutil -insert provisioningProfiles -dictionary "$options"
  plutil -insert 'provisioningProfiles.app\.syncedvector\.river' -string "$IOS_PROFILE_UUID" "$options"
  plutil -insert 'provisioningProfiles.app\.syncedvector\.river\.share' -string "$IOS_SHARE_PROFILE_UUID" "$options"
else
  plutil -insert signingStyle -string automatic "$options"
fi
plutil -insert teamID -string "$team" "$options"
plutil -insert iCloudContainerEnvironment -string Production "$options"
plutil -insert manageAppVersionAndBuildNumber -bool YES "$options"
plutil -insert testFlightInternalTestingOnly -bool NO "$options"

xcodegen generate --quiet
xcodebuild -project River.xcodeproj -scheme River -configuration Release \
  -destination 'generic/platform=iOS' \
  "${archive_args[@]}" "${VERSION_SETTINGS[@]}" "${archive_signing[@]}" archive

upload_started=""
pre_builds="$output/pre_builds.txt"
if [[ "$destination" == upload && -n "${ASC_KEY_PATH:-}" ]]; then
  upload_started="$(date -u +%s)"
  swift script/testflight_distribute.swift --snapshot > "$pre_builds" || rm -f "$pre_builds"
fi

xcodebuild -exportArchive \
  -exportOptionsPlist "$options" -exportPath "$output/export" "${archive_args[@]}"

if [[ "$destination" == upload && -n "${ASC_KEY_PATH:-}" ]]; then
  distribute_args=(--distribute --upload-started "$upload_started")
  if [[ -f "$pre_builds" ]]; then
    distribute_args+=(--pre-builds "$pre_builds")
  fi
  swift script/testflight_distribute.swift "${distribute_args[@]}"
fi

if [[ "$destination" == export ]]; then
  ditto -x -k "$output"/export/*.ipa "$output/verified"
  app="$output/verified/Payload/River.app"
  codesign --verify --deep --strict "$app"
  codesign -d --entitlements - --xml "$app" > "$output/entitlements.plist"
  test "$(plutil -extract application-identifier raw "$output/entitlements.plist")" = "$team.app.syncedvector.river"
  test "$(plutil -extract beta-reports-active raw "$output/entitlements.plist")" = true
  test "$(plutil -extract aps-environment raw "$output/entitlements.plist")" = production
  test "$(plutil -extract 'com\.apple\.security\.application-groups.0' raw "$output/entitlements.plist")" = group.app.syncedvector.river
  test "$(plutil -extract 'com\.apple\.developer\.icloud-container-environment' raw "$output/entitlements.plist")" = Production
  share="$app/PlugIns/RiverShare.appex"
  codesign --verify --strict "$share"
  codesign -d --entitlements - --xml "$share" > "$output/share-entitlements.plist"
  test "$(plutil -extract application-identifier raw "$output/share-entitlements.plist")" = "$team.app.syncedvector.river.share"
  test "$(plutil -extract 'com\.apple\.security\.application-groups.0' raw "$output/share-entitlements.plist")" = group.app.syncedvector.river
  echo "Verified TestFlight signatures and entitlements for River and RiverShare."
fi
