"""Write the list of spoken languages of the app: python3 make_table.py <output.tsv> [measures.json]"""
import csv, json, re, sys
from pathlib import Path

rows = list(csv.DictReader(open("iso-639-3.tab", encoding="utf-8"), delimiter="\t"))
short = {r["Id"]: r["Part1"] for r in rows if r["Part1"]}
names = {r["Id"]: r["Ref_Name"] for r in rows}
# The standard variety stands for the whole language.
short |= {"cmn": "zh", "arb": "ar", "zsm": "ms", "swh": "sw", "ekk": "et", "als": "sq", "ydd": "yi", "nob": "no", "ory": "or"}
DEFAULT = {"az": "Latn", "ur": "Arab", "uz": "Latn", "yue": "Hant", "kmr": "Latn", "tk": "Latn", "ug": "Arab", "rif": "Latn",
           "zh": "Hans", "rmc": "Latn", "rmy": "Latn", "gag": "Latn", "bcc": "Arab", "oj": "Latn", "ojb": "Latn", "cmo": "Latn",
           "wal": "Latn", "crk": "Latn", "cr": "Latn"}
WHISPER = "en zh de es ru ko fr ja pt tr pl ca nl ar sv it id hi fi vi he uk el ms cs ro da hu ta no th ur hr bg lt la mi ml cy sk te fa lv bn sr az sl kn et mk br eu is hy ne mn bs kk sq sw gl mr pa si km sn yo so af oc ka be tg sd gu am yi lo uz fo ht ps tk nn mt sa lb my bo tl mg as tt haw ln ha ba jw su yue".split()
SCRIPT = {"nn": "Latn", "sa": "Deva"}
whisper = {{"jw": "jv"}.get(w, w): w for w in WHISPER}

omni = re.findall(r'"([a-z]{3})_([A-Z][a-z]{3})(?:_\w+)?"', Path("lang_ids.py").read_text())
scripts: dict[str, list[str]] = {}
iso = {}
for lang, script in omni:
    code = short.get(lang, lang)
    iso[code] = lang
    if script not in scripts.setdefault(code, []): scripts[code].append(script)
scripts["zh"], scripts["yue"] = ["Hans"], ["Hant"]
table = []
for code, written in scripts.items():
    main = written[0] if len(written) == 1 else DEFAULT[code]
    for script in sorted(written, key=lambda s: s != main):
        table.append([code if script == main else f"{code}-{script}", script, "1", whisper.get(code, "") if script == main else "", names[iso[code]]])
known = {r[0] for r in table}
for r in table:
    if r[0] == "fil": r[3] = "tl"
for code, w in whisper.items():
    if code not in known: table.append([code, SCRIPT[code], "0", w, {"nn": "Norwegian Nynorsk", "sa": "Sanskrit"}[code]])
measures = json.load(open(sys.argv[2])) if len(sys.argv) > 2 else {}
table.sort()
with open(sys.argv[1], "w", encoding="utf-8") as out:
    out.write("code\tscript\tomnilingual\twhisper\tuniversal_errors\tomnilingual_errors\tname\n")
    for code, script, o, w, name in table:
        u, m = measures.get(code, ["", ""])
        out.write("\t".join([code, script, o, w, str(u), str(m), name]) + "\n")
print(len(table), "entradas;", len({r[0].split("-")[0] for r in table}), "idiomas;", sum(r[3] != "" for r in table), "con Whisper")
labels = [l.split(":")[0] for l in json.load(open("VoxLingua107.labels.json"))] if Path("VoxLingua107.labels.json").exists() else []
known = {r[0] for r in table}
print("detector sin entrada:", [l for l in labels if {"iw": "he", "jw": "jv"}.get(l, l) not in known])
multi = [r[0] for r in table if "-" in r[0]]; print(multi)
