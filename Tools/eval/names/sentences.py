"""
Join the words of the AMI meetings into sentences with their speaker

Run:
    python3 sentences.py <words folder> <output.json>
"""
import json
import sys
import xml.etree.ElementTree as ET
from collections import defaultdict
from pathlib import Path

LONGEST_PAUSE = 1.0


def read_sentences(path: Path, speaker: int) -> list[list]:
    """Return the [start, end, text, speaker] of each sentence of one person."""
    sentences: list[list] = []
    current: list | None = None
    for word in ET.parse(path).getroot():
        if word.tag != "w" or not word.text or "starttime" not in word.attrib:
            continue
        start = float(word.get("starttime"))
        is_mark = word.get("punc") == "true"
        if current and not is_mark and (start - current[1] > LONGEST_PAUSE or current[2][-1] in ".?!"):
            sentences.append(current)
            current = None
        if not current:
            current = [start, start, "", speaker]
        current[2] += word.text if is_mark or not current[2] else f" {word.text}"
        current[1] = float(word.get("endtime", start))
    return sentences + ([current] if current else [])


def main() -> None:
    """Write the sentences of every meeting, in order."""
    meetings: dict[str, list] = defaultdict(list)
    for path in sorted(Path(sys.argv[1]).glob("*.xml")):
        meeting, speaker = path.name.split(".")[:2]
        meetings[meeting] += read_sentences(path, ord(speaker) - ord("A"))
    Path(sys.argv[2]).write_text(json.dumps({name: sorted(rows) for name, rows in meetings.items()}))


if __name__ == "__main__":
    main()
