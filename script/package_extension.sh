#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STAGE="$ROOT_DIR/build/chrome-extension"

cd "$ROOT_DIR/extractor"
npm ci --no-audit --no-fund --silent
npm run build --silent

cd "$ROOT_DIR/chrome"
mkdir -p dist
cp ../RiverKit/Sources/RiverWebKit/Resources/extractor.js dist/
VERSION="$(node -p "require('./manifest.json').version")"
ZIP="$ROOT_DIR/build/river-chrome-$VERSION.zip"

rm -rf "$STAGE" "$ZIP"
mkdir -p "$STAGE/src" "$STAGE/dist"
node -e '
  const manifest = require("./manifest.json");
  delete manifest.key;
  require("fs").writeFileSync(process.argv[1] + "/manifest.json", JSON.stringify(manifest, null, 2) + "\n");
' "$STAGE"
cp src/background.js "$STAGE/src/"
cp dist/extractor.js "$STAGE/dist/"
cp -R icons "$STAGE/"
(cd "$STAGE" && zip -qrX "$ZIP" .)
echo "$ZIP"
