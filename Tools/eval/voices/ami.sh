#!/bin/sh
# Downloads the meetings of the test and development sets of AMI (CC-BY-4.0), one at a time: the server refuses more.
set -e
out="${1:-$HOME/Library/Caches/txvoz}"
rttm=https://raw.githubusercontent.com/BUTSpeechFIT/AMI-diarization-setup/main/only_words/rttms
audio=https://groups.inf.ed.ac.uk/ami/AMICorpusMirror/amicorpus
mkdir -p "$out/near" "$out/far" "$out/reference"
get() { [ -s "$2" ] || curl -sfL --retry 5 --retry-delay 10 -o "$2" "$1" || echo "Missing: $1" >&2; }
meetings="test/EN2002a test/EN2002b test/EN2002c test/EN2002d test/ES2004a test/ES2004b test/ES2004c test/ES2004d
test/IS1009a test/IS1009b test/IS1009c test/IS1009d test/TS3003a test/TS3003b test/TS3003c test/TS3003d
dev/ES2011a dev/ES2011b dev/ES2011c dev/ES2011d dev/IB4001 dev/IB4002 dev/IB4003 dev/IB4004 dev/IB4010 dev/IB4011
dev/IS1008a dev/IS1008b dev/IS1008c dev/IS1008d dev/TS3004a dev/TS3004b dev/TS3004c dev/TS3004d"
for item in $meetings; do
    m="${item#*/}"
    get "$rttm/$item.rttm" "$out/reference/$m.rttm"
    get "$audio/$m/audio/$m.Mix-Headset.wav" "$out/near/$m.wav"
    get "$audio/$m/audio/$m.Array1-01.wav" "$out/far/$m.wav"
done
