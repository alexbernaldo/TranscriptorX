#!/bin/sh
# Names that SpokenNames.swift gives to the speakers of the AMI meetings.
set -e
here="$(cd "$(dirname "$0")" && pwd)"
work="${1:-$HOME/Library/Caches/txnombres}"
mkdir -p "$work"
cd "$work"
if [ ! -d words ]; then
    curl -sfL --retry 5 -o ami.zip https://groups.inf.ed.ac.uk/ami/AMICorpusAnnotations/ami_public_manual_1.6.2.zip
    unzip -q -o ami.zip "words/*"
fi
python3 "$here/sentences.py" words meetings.json
swiftc -O "$here/main.swift" "$here/app.swift" "$here/../../../TranscriptorNative/Services/Voices/SpokenNames.swift" -o names
./names meetings.json
