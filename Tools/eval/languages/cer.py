"""Letters wrong per language: python3 cer.py a.json [b.json ...] [--measures output.json]"""
import json, re, sys, unicodedata
from pathlib import Path
F = Path.home() / "Library/Caches/txlang/fleurs"
MARKS = {"Cf"}

# Serbian is written with both alphabets, and so are its references.
SERBIAN = dict(zip("абвгдђежзијклљмнњопрстћуфхцчџш", "a b v g d đ e ž z i j k l lj m n nj o p r s t ć u f h c č dž š".split()))

def norm(text, lang=""):
    text = unicodedata.normalize("NFKC", text).lower()
    if lang == "sr": text = "".join(SERBIAN.get(c, c) for c in text)
    out = "".join(" " if unicodedata.category(c)[0] in "PSZ" else "" if unicodedata.category(c) in MARKS else c for c in text)
    return re.sub(r"\s+", " ", out).strip()

def distance(a, b):
    row = list(range(len(b) + 1))
    for i, x in enumerate(a, 1):
        last, row[0] = row[0], i
        for j, y in enumerate(b, 1):
            last, row[j] = row[j], min(row[j] + 1, row[j - 1] + 1, last + (x != y))
    return row[-1]

FILES = {json.load(open(p))["language"]: p for p in F.glob("*.json")}

def cer(lang, texts):
    clips = json.load(open(FILES.get(lang, F / f"{lang}.json")))["clips"]
    wrong = total = 0
    for clip, text in zip(clips, texts):
        a, b = norm(clip["text"] or clip["raw"], lang[:2]).replace(" ", ""), norm(text, lang[:2]).replace(" ", "")
        wrong += distance(a, b); total += len(a)
    return 100 * wrong / max(1, total)

if __name__ == "__main__":
    args = sys.argv[1:]
    output = args.pop() if "--measures" in args else None
    runs = [json.load(open(p)) for p in args if p != "--measures"]
    if output:
        # A language that only one model knows keeps the measure of that one.
        every = sorted(set().union(*runs))
        json.dump({l: [round(cer(l, r[l]), 1) if l in r else "" for r in runs] for l in every}, open(output, "w"), indent=1)
    langs = sorted(set.intersection(*(set(r) for r in runs)))
    table = {l: [cer(l, r[l]) for r in runs] for l in langs}
    for l in langs: print(l.ljust(12), "  ".join(f"{v:6.1f}" for v in table[l]))
    print("media".ljust(12), "  ".join(f"{sum(v[i] for v in table.values()) / len(langs):6.1f}" for i in range(len(runs))))
