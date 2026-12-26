"""Take the first test clips of every FLEURS language and join them in one file per language."""
import csv
import io
import json
import subprocess
import sys
import tarfile
import urllib.request
import wave
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

OUTPUT = Path.home() / "Library/Caches/txlang/fleurs"
SOURCE = "https://huggingface.co/datasets/google/fleurs/resolve/main/data"
CLIPS = 20
SILENCE = b"\0\0" * 24000


def clip(data: bytes) -> bytes:
    """Return 16 kHz mono PCM samples."""
    return subprocess.run(["/opt/homebrew/bin/ffmpeg", "-v", "error", "-i", "pipe:0", "-ar", "16000", "-ac", "1", "-f", "s16le", "pipe:1"],
                          input=data, capture_output=True, check=True).stdout


def language(name: str) -> str:
    """Write <name>.wav and <name>.json."""
    done = OUTPUT / f"{name}.json"
    if done.exists():
        return f"{name} ok"
    try:
        with urllib.request.urlopen(f"{SOURCE}/{name}/test.tsv", timeout=60) as reply:
            rows = csv.reader(io.TextIOWrapper(reply, encoding="utf-8"), delimiter="\t", quoting=csv.QUOTE_NONE)
            texts = {r[1]: (r[2], r[3]) for r in rows if len(r) > 3}
        pcm, clips, seen = b"", [], set()
        with urllib.request.urlopen(f"{SOURCE}/{name}/audio/test.tar.gz", timeout=60) as reply, tarfile.open(fileobj=reply, mode="r|gz") as tar:
            for member in tar:
                key = Path(member.name).name
                if key not in texts or texts[key][0] in seen:
                    continue
                seen.add(texts[key][0])
                samples = clip(tar.extractfile(member).read())
                clips.append({"start": len(pcm) / 32000, "seconds": len(samples) / 32000, "raw": texts[key][0], "text": texts[key][1]})
                pcm += samples + SILENCE
                if len(clips) == CLIPS:
                    break
        with wave.open(str(OUTPUT / f"{name}.wav"), "wb") as audio:
            audio.setparams((1, 2, 16000, 0, "NONE", ""))
            audio.writeframes(pcm)
        code = {"cmn_hans_cn": "zh", "nb_no": "no"}.get(name, name.split("_")[0])
        done.write_text(json.dumps({"language": code, "seconds": len(pcm) / 32000, "clips": clips}, ensure_ascii=False), encoding="utf-8")
        return f"{name} {len(clips)} {len(pcm) / 32000:.0f}s"
    except Exception as error:
        return f"{name} FAILED {error}"


OUTPUT.mkdir(parents=True, exist_ok=True)
with urllib.request.urlopen("https://huggingface.co/api/datasets/google/fleurs/tree/main/data?limit=200") as reply:
    names = [e["path"].split("/")[1] for e in json.load(reply) if e["type"] == "directory"]
with ThreadPoolExecutor(5) as pool:
    for line in pool.map(language, names):
        print(line, flush=True)
sys.exit(0)
