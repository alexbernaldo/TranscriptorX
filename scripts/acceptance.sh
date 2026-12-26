#!/bin/bash
# Measures the running app without any manual labelling and saves the results in docs/bench/<label>/.
#
#   scripts/acceptance.sh <label> [--models "auto large-v3"] [--fleurs]
#
# Needs: Transcriptor X open, `tx` installed (scripts/install_cli.sh) and, for the meeting,
# clip150.wav and meeting16k.wav in Tools/DiarizationBench/work (or in $TX_MEETING_DIR).
# --fleurs also downloads FluidAudio's tools, Parakeet Ultra and the Spanish FLEURS test set.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MEETING_DIR="${TX_MEETING_DIR:-$ROOT/Tools/DiarizationBench/work}"
SPANISH_DIR="$ROOT/Tools/eval/spanish"
CACHE="$ROOT/Tools/eval/.cache"
FLUIDAUDIO_TAG="v0.18.8"

usage() { sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'; exit 64; }

[ $# -ge 1 ] || usage
LABEL="$1"; shift
case "$LABEL" in -*) usage ;; esac
MODELS="auto"
FLEURS=false
while [ $# -gt 0 ]; do
  case "$1" in
    --models) [ $# -ge 2 ] || usage; MODELS="$2"; shift 2 ;;
    --fleurs) FLEURS=true; shift ;;
    *) usage ;;
  esac
done

OUT="$ROOT/docs/bench/$LABEL"
mkdir -p "$OUT" "$CACHE"
echo "Transcriptor X $(tx version)"

# bench <name> <audio> <model> <language> [extra flags]
bench() {
  local name="$1" audio="$2" model="$3" language="$4"
  shift 4
  echo "→ $name ($model)"
  tx bench "$audio" --model "$model" --language "$language" "$@" \
    --output "$CACHE/$name.$model.txt" --overwrite > "$CACHE/report.json"
  mv "$CACHE/report.json" "$OUT/$name.$model.json"
}

# Mónica reads naturally; any other Spanish voice is a fallback.
spanish_voice() {
  local voices
  voices="$(say -v '?' | sed -nE 's/^(.*[^ ]) +es_ES +#.*$/\1/p')"
  case "$voices" in
    *Mónica*) echo "Mónica" ;;
    *) sed -n '1p' <<< "$voices" ;;
  esac
}

swift build -c release --package-path "$ROOT/Tools/eval" --quiet
EVAL="$(swift build -c release --package-path "$ROOT/Tools/eval" --show-bin-path)/tx-eval"

VOICE="$(spanish_voice)"
[ -n "$VOICE" ] || { echo "Install a Spanish (Spain) voice in System Settings › Accessibility › Spoken Content." >&2; exit 1; }
echo "Spanish voice: $VOICE"

for model in $MODELS; do
  for reference in "$SPANISH_DIR"/*.txt; do
    name="spanish-$(basename "$reference" .txt)"
    say -v "$VOICE" -f "$reference" -o "$CACHE/$name.wav" --file-format=WAVE --data-format=LEI16@16000
    bench "$name" "$CACHE/$name.wav" "$model" es
    "$EVAL" "$reference" "$CACHE/$name.$model.txt" > "$OUT/$name.$model.wer.json"
  done
  for clip in clip150 meeting16k; do
    if [ -f "$MEETING_DIR/$clip.wav" ]; then
      bench "$clip" "$MEETING_DIR/$clip.wav" "$model" en --speakers
    else
      echo "Skipped: $MEETING_DIR/$clip.wav does not exist."
    fi
  done
done

if $FLEURS; then
  FLUIDAUDIO="$CACHE/FluidAudio-$FLUIDAUDIO_TAG"
  [ -d "$FLUIDAUDIO" ] || git clone --quiet --depth 1 --branch "$FLUIDAUDIO_TAG" \
    https://github.com/FluidInference/FluidAudio.git "$FLUIDAUDIO"
  swift run -c release --package-path "$FLUIDAUDIO" fluidaudiocli fleurs-benchmark \
    --model-version ultra --languages es_419 --samples all \
    --output "$OUT/fleurs-es.parakeet-ultra.json"
fi

echo "Saved in $OUT"
