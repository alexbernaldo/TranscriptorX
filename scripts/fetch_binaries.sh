#!/usr/bin/env bash
set -euo pipefail

REPO="alexbernaldo/TranscriptorX"
TAG="v5.0.0"
SHA256="6460f500a18601193e69c2463863144435e33c07972d79cf42a2118f5147caf2"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEST="$ROOT/TranscriptorNative/AudioEngine/lib"

command -v gh >/dev/null 2>&1 || {
  echo "ERROR: se requiere GitHub CLI (gh). Instala con: brew install gh" >&2
  exit 1
}

mkdir -p "$DEST"

echo "Descargando deep-filter desde $REPO ($TAG)..."
rm -f "$DEST/deep-filter"
gh release download "$TAG" --repo "$REPO" \
  --pattern "deep-filter" \
  --dir "$DEST" --clobber

echo "$SHA256  $DEST/deep-filter" | shasum -a 256 -c - || { rm -f "$DEST/deep-filter"; echo "ERROR: la descarga no es la esperada" >&2; exit 1; }
chmod +x "$DEST/deep-filter"

echo "Listo. Binario en $DEST:"
ls -lh "$DEST/deep-filter"
