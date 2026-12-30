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

# The program that runs the AI that can be downloaded, as its authors publish it.
KAPITSA_VERSION="0.2.45"
KAPITSA_SHA256="ed5dc8906ec430cf79f9710ba1df143581aaa930082365c015ecd543bcfaa836"
KAPITSA_DEST="$ROOT/TranscriptorNative/Services/AI/lib"
KAPITSA_NAME="kapitsa-$KAPITSA_VERSION-darwin-arm64"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
echo "Descargando Kapitsa $KAPITSA_VERSION..."
curl -fsSL -o "$WORK/$KAPITSA_NAME.tar.gz" "https://github.com/nace-ai/kapitsa/releases/download/v$KAPITSA_VERSION/$KAPITSA_NAME.tar.gz"
echo "$KAPITSA_SHA256  $WORK/$KAPITSA_NAME.tar.gz" | shasum -a 256 -c - || { echo "ERROR: la descarga no es la esperada" >&2; exit 1; }
tar -xzf "$WORK/$KAPITSA_NAME.tar.gz" -C "$WORK" "$KAPITSA_NAME/kapitsa"
mkdir -p "$KAPITSA_DEST"
install -m 755 "$WORK/$KAPITSA_NAME/kapitsa" "$KAPITSA_DEST/kapitsa"

echo "Listo. Binarios en $DEST y $KAPITSA_DEST:"
ls -lh "$DEST/deep-filter" "$KAPITSA_DEST/kapitsa"
