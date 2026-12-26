#!/usr/bin/env bash
# Compila deep-filter del código original de DeepFilterNet, para macOS 14 o posterior.
# Necesita Rust 1.75: rustup toolchain install 1.75.0
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

git clone --quiet --depth 1 --branch v0.5.6 https://github.com/Rikorose/DeepFilterNet.git "$WORK/src"
cd "$WORK/src"
export MACOSX_DEPLOYMENT_TARGET=14.0 RUSTFLAGS="--remap-path-prefix=$HOME=/build"
cargo +1.75.0 build --release --locked -p deep_filter --bin deep-filter --features "bin tract wav-utils transforms"
strip -x target/release/deep-filter
codesign --force --sign - target/release/deep-filter
mkdir -p "$ROOT/TranscriptorNative/AudioEngine/lib"
# Un archivo nuevo: macOS recuerda la firma del que se escribe encima y mata el proceso.
rm -f "$ROOT/TranscriptorNative/AudioEngine/lib/deep-filter"
cp target/release/deep-filter "$ROOT/TranscriptorNative/AudioEngine/lib/deep-filter"
