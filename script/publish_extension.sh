#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
API="https://chromewebstore.googleapis.com"
TOKENS="https://oauth2.googleapis.com/token"
SCOPE="https://www.googleapis.com/auth/chromewebstore"

MODE=publish
for ARGUMENT in "$@"; do
  case "$ARGUMENT" in
    --status) MODE=status ;;
    --upload-only) MODE=upload ;;
    *)
      echo "usage: $0 [--status | --upload-only]" >&2
      exit 2
      ;;
  esac
done

PUBLISHER="${CHROME_PUBLISHER_ID:-}"
ITEM="$(sed -nE 's/.*static let extensionID = "([a-p]{32})".*/\1/p' "$ROOT_DIR/RiverKit/Sources/RiverMacCapture/ChromeLink.swift")"
if [[ -z "$PUBLISHER" ]]; then
  echo "Set CHROME_PUBLISHER_ID to the publisher ID shown in the Web Store Developer Dashboard." >&2
  exit 1
fi
if [[ -z "$ITEM" ]]; then
  echo "ChromeLink.extensionID was not found in RiverKit/Sources/RiverMacCapture/ChromeLink.swift." >&2
  exit 1
fi
NAME="publishers/$PUBLISHER/items/$ITEM"

field() {
  node -e '
    let text = "";
    process.stdin.on("data", (part) => (text += part)).on("end", () => {
      let value;
      try {
        value = JSON.parse(text);
      } catch {
        value = undefined;
      }
      for (const key of process.argv[1].split(".")) value = value?.[key];
      console.log(value ?? "");
    });
  ' "$1"
}

checked() {
  local BODY
  if ! BODY="$("$@")"; then
    echo "$BODY" >&2
    return 1
  fi
  printf '%s\n' "$BODY"
}

newer() {
  node -e '
    const [ours, theirs] = process.argv.slice(1).map((version) => version.split(".").map(Number));
    for (let place = 0; place < 4; place += 1) {
      const gap = (ours[place] ?? 0) - (theirs[place] ?? 0);
      if (gap !== 0) process.exit(gap > 0 ? 0 : 1);
    }
    process.exit(1);
  ' "$1" "$2"
}

access_token() {
  if [[ -n "${CHROME_ACCESS_TOKEN:-}" ]]; then
    printf '%s\n' "$CHROME_ACCESS_TOKEN"
  elif [[ -n "${CHROME_SERVICE_ACCOUNT_KEY:-}" ]]; then
    SCOPE="$SCOPE" TOKENS="$TOKENS" node -e '
      const { createSign } = require("crypto");
      const key = JSON.parse(process.env.CHROME_SERVICE_ACCOUNT_KEY);
      const now = Math.floor(Date.now() / 1000);
      const part = (value) => Buffer.from(JSON.stringify(value)).toString("base64url");
      const claims = { iss: key.client_email, scope: process.env.SCOPE, aud: process.env.TOKENS, iat: now, exp: now + 600 };
      const unsigned = part({ alg: "RS256", typ: "JWT" }) + "." + part(claims);
      const assertion = unsigned + "." + createSign("RSA-SHA256").update(unsigned).sign(key.private_key, "base64url");
      process.stdout.write(new URLSearchParams({ grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer", assertion }).toString());
    ' | checked curl -sS --fail-with-body "$TOKENS" -d @- | field access_token
  elif [[ -n "${CHROME_SERVICE_ACCOUNT:-}" ]]; then
    gcloud auth print-access-token --impersonate-service-account="$CHROME_SERVICE_ACCOUNT" --scopes="$SCOPE"
  elif [[ -n "${CHROME_CLIENT_ID:-}" && -n "${CHROME_CLIENT_SECRET:-}" && -n "${CHROME_REFRESH_TOKEN:-}" ]]; then
    node -e '
      process.stdout.write(new URLSearchParams({
        grant_type: "refresh_token",
        client_id: process.env.CHROME_CLIENT_ID,
        client_secret: process.env.CHROME_CLIENT_SECRET,
        refresh_token: process.env.CHROME_REFRESH_TOKEN,
      }).toString());
    ' | checked curl -sS --fail-with-body "$TOKENS" -d @- | field access_token
  else
    echo "Set CHROME_ACCESS_TOKEN, CHROME_SERVICE_ACCOUNT_KEY, CHROME_SERVICE_ACCOUNT, or CHROME_CLIENT_ID with CHROME_CLIENT_SECRET and CHROME_REFRESH_TOKEN." >&2
    return 1
  fi
}

TOKEN="$(access_token)"
unset CHROME_ACCESS_TOKEN
if [[ -z "$TOKEN" ]]; then
  echo "Google did not return an access token." >&2
  exit 1
fi

call() {
  printf 'header = "Authorization: Bearer %s"\n' "$TOKEN" | checked curl -sS --fail-with-body -K - "$@"
}

STATUS="$(call "$API/v2/$NAME:fetchStatus")"
PUBLISHED="$(field publishedItemRevisionStatus.distributionChannels.0.crxVersion <<<"$STATUS")"
SUBMITTED="$(field submittedItemRevisionStatus.distributionChannels.0.crxVersion <<<"$STATUS")"
SUBMITTED_STATE="$(field submittedItemRevisionStatus.state <<<"$STATUS")"
VERSION="$(node -p "require('$ROOT_DIR/chrome/manifest.json').version")"

if [[ "$MODE" == status ]]; then
  echo "In the store: ${PUBLISHED:-nothing published}"
  echo "Submitted: ${SUBMITTED:-nothing} ${SUBMITTED_STATE}"
  echo "In chrome/manifest.json: $VERSION"
  if [[ "$(field takenDown <<<"$STATUS")" == true || "$(field warned <<<"$STATUS")" == true ]]; then
    echo "The store has flagged this item. Check the Developer Dashboard."
  fi
  exit 0
fi

if [[ "$SUBMITTED_STATE" == PENDING_REVIEW ]]; then
  echo "Version $SUBMITTED is still in review. Wait for it, or cancel it in the Developer Dashboard." >&2
  exit 1
fi
if [[ -n "$PUBLISHED" ]] && ! newer "$VERSION" "$PUBLISHED"; then
  echo "chrome/manifest.json is at $VERSION and the store has $PUBLISHED. Raise the version first." >&2
  exit 1
fi

ZIP="$("$ROOT_DIR/script/package_extension.sh" | tail -n 1)"
UPLOAD="$(call -X POST -H "Content-Type: application/zip" --data-binary "@$ZIP" "$API/upload/v2/$NAME:upload")"
STATE="$(field uploadState <<<"$UPLOAD")"
TRIES=0
while [[ "$STATE" == IN_PROGRESS ]]; do
  TRIES=$((TRIES + 1))
  if [[ "$TRIES" -ge 60 ]]; then
    echo "The store is still processing the upload. Run $0 --status later." >&2
    exit 1
  fi
  sleep 5
  STATE="$(call "$API/v2/$NAME:fetchStatus" | field lastAsyncUploadState)"
done
if [[ "$STATE" != SUCCEEDED ]]; then
  echo "$UPLOAD" >&2
  echo "The upload did not go through: ${STATE:-no state returned}" >&2
  exit 1
fi

if [[ "$MODE" == upload ]]; then
  echo "River $VERSION is uploaded as a draft."
  exit 0
fi

RESULT="$(call -X POST -H "Content-Type: application/json" -d '{}' "$API/v2/$NAME:publish")"
echo "River $VERSION: $(field state <<<"$RESULT")"
