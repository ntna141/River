#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 1 || "${1:-}" != --upload ]]; then
  echo "Usage: $0 --upload" >&2
  exit 2
fi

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

signing=(-allowProvisioningUpdates)
if [[ -n "${ASC_KEY_PATH:-}" ]]; then
  signing+=(
    -authenticationKeyPath "$ASC_KEY_PATH"
    -authenticationKeyID "${ASC_KEY_ID:?Missing ASC_KEY_ID}"
    -authenticationKeyIssuerID "${ASC_ISSUER_ID:?Missing ASC_ISSUER_ID}"
  )
fi

mkdir -p build
output="$(mktemp -d "$PWD/build/testflight.XXXXXXXX")"
options="$output/ExportOptions.plist"
plutil -create xml1 "$options"
plutil -insert method -string app-store-connect "$options"
plutil -insert destination -string upload "$options"
plutil -insert signingStyle -string automatic "$options"
plutil -insert teamID -string "$team" "$options"
plutil -insert iCloudContainerEnvironment -string Production "$options"
plutil -insert manageAppVersionAndBuildNumber -bool YES "$options"
plutil -insert testFlightInternalTestingOnly -bool NO "$options"

xcodegen generate --quiet
xcodebuild -project River.xcodeproj -scheme River -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$output/River.xcarchive" \
  "${signing[@]}" "${VERSION_SETTINGS[@]}" DEVELOPMENT_TEAM="$team" archive
xcodebuild -exportArchive -archivePath "$output/River.xcarchive" \
  -exportOptionsPlist "$options" -exportPath "$output/export" "${signing[@]}"
