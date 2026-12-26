"""Says how well a voice is recognised in another recording.

Prerequisites:
    pip install numpy

Run:
    python3 voices.py reference near=near.jsonl far=far.jsonl
"""
import argparse
import itertools
import json
import logging
from collections import Counter, defaultdict
from pathlib import Path

import numpy as np

# The ones of VoiceMatcher.swift.
THRESHOLD = 0.67
MARGIN = 0.1
# A detected speaker that is more than one person says nothing about the voices.
MINIMUM_PURITY = 0.5
# Its reference has the four people changed around: the pitch of «MIO091», a man, is 190 Hz, and the one of «FIO093», a woman, 114 Hz.
WRONG_REFERENCES = {"IB4002"}

logger = logging.getLogger("Voices")


def read_reference(path: Path) -> list[tuple[float, float, str]]:
    """Read who speaks and when from an RTTM file."""
    rows = [line.split() for line in path.read_text().splitlines()]
    return [(float(row[3]), float(row[3]) + float(row[4]), row[7]) for row in rows]


def find_person(turns: list[list[float]], reference: list[tuple[float, float, str]]) -> tuple[str, float]:
    """Return who a detected speaker is and which part of its turns is of that person."""
    shared: Counter[str] = Counter()
    for start, end in turns:
        for other_start, other_end, person in reference:
            shared[person] += max(0.0, min(end, other_end) - max(start, other_start))
    person, seconds = shared.most_common(1)[0]
    return person, seconds / sum(shared.values())


def load_voices(path: Path, microphone: str, references: Path) -> list[dict]:
    """Load the voices that the app has written, with the person that each one is."""
    voices = []
    for line in path.read_text().splitlines():
        voice = json.loads(line)
        if voice["file"] in WRONG_REFERENCES:
            continue
        person, purity = find_person(voice["turns"], read_reference(references / f"{voice['file']}.rttm"))
        if purity >= MINIMUM_PURITY:
            voices.append({**voice, "microphone": microphone, "person": person, "vector": np.array(voice["vector"])})
        else:
            logger.warning(f"Speaker {voice['speaker']} of '{voice['file']}' is several people, so it is left out.")
    return voices


def compare_pairs(voices: list[dict]) -> None:
    """Print how alike two recordings of a person and of two persons are."""
    same, other = [], []
    for one, two in itertools.combinations(voices, 2):
        if one["file"] != two["file"]:
            (same if one["person"] == two["person"] else other).append(float(one["vector"] @ two["vector"]))
    print(f"same person   {len(same):6d} pairs  lowest {min(same):.2f}  1% {np.percentile(same, 1):.2f}  median {np.median(same):.2f}")
    print(f"other person  {len(other):6d} pairs  median {np.median(other):.2f}  99.9% {np.percentile(other, 99.9):.2f}  highest {max(other):.2f}")


def propose(voices: list[dict], known: dict[str, list[np.ndarray]]) -> dict[int, str]:
    """Propose names for the speakers of a recording, as VoiceMatcher does."""
    candidates = []
    for voice in voices:
        scores = sorted(((max(float(print_ @ voice["vector"]) for print_ in prints), name) for name, prints in known.items()), reverse=True)
        if scores and scores[0][0] >= THRESHOLD and (len(scores) < 2 or scores[0][0] - scores[1][0] >= MARGIN):
            candidates.append((*scores[0], voice["speaker"]))
    names: dict[int, str] = {}
    for _, name, speaker in sorted(candidates, reverse=True):
        if name not in names.values():
            names[speaker] = name
    return names


def evaluate_names(voices: list[dict], learnt_with: str, heard_with: str) -> None:
    """Learn everyone in one recording each and look for them in all the other ones."""
    count: Counter[str] = Counter()
    recordings = defaultdict(list)
    for voice in voices:
        recordings[(voice["file"], voice["microphone"])].append(voice)
    first: dict[str, tuple[str, np.ndarray]] = {}
    for voice in sorted(voices, key=lambda v: (v["file"], -v["seconds"])):
        if voice["microphone"] == learnt_with:
            first.setdefault(voice["person"], (voice["file"], voice["vector"]))
    for (file, microphone), speakers in recordings.items():
        if microphone != heard_with:
            continue
        known = {person: [vector] for person, (origin, vector) in first.items() if origin != file}
        names = propose(speakers, known)
        for voice in speakers:
            name = names.get(voice["speaker"])
            count["wrong" if name and name != voice["person"] else "right" if name else "missed" if voice["person"] in known else "unknown"] += 1
    total = count["right"] + count["missed"]
    print(
        f"learnt {learnt_with:4s} heard {heard_with:4s}  {len(first)} people  right {count['right']} of {total}"
        f"  wrong {count['wrong']}  left without name because they are new {count['unknown']}"
    )


def main() -> None:
    parser = argparse.ArgumentParser(description="Print how well the app recognises a voice in another recording.")
    parser.add_argument("reference", type=Path, help="Folder with the RTTM files")
    parser.add_argument("voices", nargs="+", help="<microphone>=<file written by VoiceBenchTests>")
    arguments = parser.parse_args()
    logging.basicConfig(level=logging.INFO, format="[%(levelname)s] [%(name)s]: %(message)s")

    voices = []
    for item in arguments.voices:
        microphone, path = item.split("=", 1)
        voices += load_voices(Path(path), microphone, arguments.reference)
    print(f"{len(voices)} voices of {len({voice['person'] for voice in voices})} people")
    compare_pairs(voices)
    microphones = sorted({voice["microphone"] for voice in voices})
    for learnt_with, heard_with in itertools.product(microphones, repeat=2):
        evaluate_names(voices, learnt_with, heard_with)


if __name__ == "__main__":
    main()
