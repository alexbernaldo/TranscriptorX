#!/bin/bash
# Builds `tx` in Release and installs it in ~/.local/bin.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DERIVED="$ROOT/DerivedData-CLI"
DEST="$HOME/.local/bin"

xcodebuild -project "$ROOT/TranscriptorNative.xcodeproj" -scheme tx -configuration Release \
  -destination 'platform=macOS' -derivedDataPath "$DERIVED" -quiet build
mkdir -p "$DEST"
rm -f "$DEST/tx"
install -m 755 "$DERIVED/Build/Products/Release/tx" "$DEST/tx"
echo "Installed: $DEST/tx"
