#!/bin/bash
# Builds the app to publish: signed, without coverage counters and without the paths of this Mac.
# Usage: scripts/build_release.sh <new folder>
set -euo pipefail
cd "$(dirname "$0")/.."

IDENTITY="${TX_SIGNING_IDENTITY:-Transcriptor X Code Signing}"
DERIVED="${TX_DERIVED_DATA:-$HOME/Library/Caches/transcriptor-x-release}"
FOLDER="$1"
APP="$FOLDER/Transcriptor X.app"

[ ! -e "$APP" ] || { echo "'$APP' already exists" >&2; exit 1; }
mkdir -p "$FOLDER"

# The packages follow the coverage setting of the scheme unless the command says otherwise.
for scheme in tx TranscriptorNative; do
  xcodebuild -quiet -project TranscriptorNative.xcodeproj -scheme "$scheme" -configuration Release \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "$DERIVED" \
    ENABLE_CODE_COVERAGE=NO CLANG_COVERAGE_MAPPING=NO build
done

ditto "$DERIVED/Build/Products/Release/Transcriptor X.app" "$APP"
strip -S "$APP/Contents/MacOS/Transcriptor X" 2>/dev/null
codesign --force --sign "$IDENTITY" --preserve-metadata=identifier,entitlements,flags,requirements "$APP"
codesign --verify --deep --strict "$APP"

if grep -rqaF "$HOME/" "$APP"; then
  echo "'$APP' still holds paths of this Mac" >&2
  exit 1
fi
echo "Ready: '$APP'"
