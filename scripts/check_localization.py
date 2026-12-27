#!/usr/bin/env python3
"""
Localization audit for Transcriptor X UI.

Checks:
1) Every `localizationManager.text("key", ...)` and `TXL.t/f("key", ...)` key exists in
   Localizable.xcstrings with en/es; `TXL.n("key", ...)` needs `key.one` and `key.other`.
2) Every hardcoded UI literal used in SwiftUI constructors exists in Localizable.xcstrings with en/es.
3) Every text of the catalogs has both languages, translated.
4) No Spanish text is written in the code outside the calls that have both languages.
5) The app writes no emoji.

Usage:
  python3 scripts/check_localization.py
"""

from __future__ import annotations

import json
import re
import sys
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
SRC_ROOTS = [ROOT / "TranscriptorNative"]
RESOURCES = ROOT / "TranscriptorNative" / "Resources"
CATALOG = RESOURCES / "Localizable.xcstrings"
CATALOGS = [CATALOG, RESOURCES / "InfoPlist.xcstrings"]
CLI_SOURCES = ROOT / "CLI"
IGNORE_PATH_FRAGMENTS = ("demucs_env", "site-packages")

LOCALIZATION_KEY_PATTERN = re.compile(r'(?:localizationManager\.text|TXL\.t|TXL\.f)\(\s*"([^"]+)"')
PLURAL_KEY_PATTERN = re.compile(r'TXL\.n\(\s*"([^"]+)"')
UI_LITERAL_PATTERNS = [
    re.compile(r'Text\("([^"\\]*(?:\\.[^"\\]*)*)"\)'),
    re.compile(r'Button\("([^"\\]*(?:\\.[^"\\]*)*)"\)'),
    re.compile(r'Label\("([^"\\]*(?:\\.[^"\\]*)*)"\)'),
    re.compile(r'TextField\("([^"\\]*(?:\\.[^"\\]*)*)"\)'),
    re.compile(r'\.help\("([^"\\]*(?:\\.[^"\\]*)*)"\)'),
    re.compile(r'\.accessibilityLabel\("([^"\\]*(?:\\.[^"\\]*)*)"\)'),
    re.compile(r'\.accessibilityHint\("([^"\\]*(?:\\.[^"\\]*)*)"\)'),
    re.compile(r'confirmationDialog\("([^"\\]*(?:\\.[^"\\]*)*)"\)'),
]
UI_LITERAL_EXCLUDES = {"", "•", "·", "%"}

EMOJI_PATTERN = re.compile("[\U0001F000-\U0001FAFF\u2600-\u26FF\u2705\u270A-\u270D\u2728\u274C\u274E\u2753-\u2757\u2795-\u2797\u2B50\u2B55\u231A\u231B\u23E9-\u23F3\u23F8-\u23FA\uFE0F]")
STRING_PATTERN = re.compile(r'"((?:[^"\\]|\\.)*)"')
SPANISH_PATTERN = re.compile(r"[áéíóúñ¿¡]|\b(?:el|la|los|las|del|para|una|archivos?|modelos?|descargado|error de|copiar|cancelar|procesando)\b", re.IGNORECASE)
# The calls whose arguments are the text in each language, and what is written only for the logs.
BILINGUAL_PATTERN = re.compile(r"TXL\.|localized\w*\(|\btext\(|isSpanish|whisper\(|Default: \"|AppLogger|logError|print\(|language == \"es\"|en \? |\bes \? ")
# Files with data in Spanish: what the user says, what the models invent, the sample voices and the names of the languages.
SPANISH_FILES = {"SpokenPunctuation.swift", "TextCleanupPreferences.swift", "ContextTerms.swift", "SampleAudio.swift", "AppLanguage.swift", "SentenceBoundary.swift", "WordSentenceGrouping.swift"}
# The same in other files: the names that earlier versions saved, the start of the name of a recording, what the tools answer, and words that are not looked for.
SPANISH_DATA = {"Ultra Rápido", "Rápido", "Máxima Calidad", "Solo inglés", "Grabación ", "admón", "este vídeo es privado", "no se encontró", "para"}
# What people say in each language, to be found in the text.
SPANISH_DATA_FILES = {"SpokenNames.swift"}
# Notes that the models write for music: they are removed from the text.
SYMBOL_DATA = {'"♪",', '"♪♪",'}


def iter_swift_files() -> list[Path]:
    files: list[Path] = []
    for src_root in SRC_ROOTS:
        for path in src_root.rglob("*.swift"):
            if any(fragment in str(path) for fragment in IGNORE_PATH_FRAGMENTS):
                continue
            files.append(path)
    return files


def load_catalog() -> dict:
    return json.loads(CATALOG.read_text(encoding="utf-8"))


def has_en_es(entry: dict) -> bool:
    localizations = entry.get("localizations", {})
    return "en" in localizations and "es" in localizations


def incomplete_entries() -> list[str]:
    """The texts of the catalogs that lack a language."""
    missing = []
    for path in CATALOGS:
        for key, entry in json.loads(path.read_text(encoding="utf-8"))["strings"].items():
            if entry.get("shouldTranslate") is False:
                continue
            units = [entry.get("localizations", {}).get(language, {}).get("stringUnit", {}) for language in ("en", "es")]
            if not all(unit.get("state") == "translated" and unit.get("value") for unit in units):
                missing.append(f"{path.name}: {key}")
    return missing


def written_in_one_language(path: Path) -> list[str]:
    """Spanish literals outside the calls that have both languages. The start of a call can be some lines above."""
    found, depth_lines = [], []
    if path.name in SPANISH_DATA_FILES:
        return found
    in_block = False
    for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        code = re.sub(r"(^|\s)//.*$", "", line)
        depth_lines = (depth_lines + [code])[-4:]
        if code.count('"""') % 2 == 1:
            in_block = not in_block
        if BILINGUAL_PATTERN.search("\n".join(depth_lines)):
            continue
        for literal in STRING_PATTERN.findall(code):
            if literal not in SPANISH_DATA and len(literal) > 3 and SPANISH_PATTERN.search(literal):
                found.append(f"{path.name}:{number}: {literal}")
    return found


def main() -> int:
    files = iter_swift_files()
    catalog = load_catalog()
    strings = catalog.get("strings", {})

    manager_keys: set[str] = set()
    ui_literals: set[str] = set()

    for path in files:
        text = path.read_text(encoding="utf-8", errors="ignore")

        for match in LOCALIZATION_KEY_PATTERN.finditer(text):
            manager_keys.add(match.group(1))
        for match in PLURAL_KEY_PATTERN.finditer(text):
            manager_keys.add(match.group(1) + ".one")
            manager_keys.add(match.group(1) + ".other")

        for pattern in UI_LITERAL_PATTERNS:
            for match in pattern.finditer(text):
                literal = match.group(1)
                if "\\(" in literal:
                    continue
                if literal.strip() in UI_LITERAL_EXCLUDES:
                    continue
                ui_literals.add(literal)

    missing_manager_keys = sorted(k for k in manager_keys if k not in strings)
    missing_literals = sorted(l for l in ui_literals if l not in strings)
    missing_locales = sorted(
        k for k in (manager_keys | ui_literals) if k in strings and not has_en_es(strings[k])
    )

    incomplete = incomplete_entries()
    sources = files + sorted(CLI_SOURCES.rglob("*.swift"))
    one_language = [text for path in sources if path.name not in SPANISH_FILES for text in written_in_one_language(path)]
    emoji = [
        f"{path.name}:{number}: {line.strip()}"
        for path in sources + CATALOGS
        for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1)
        if EMOJI_PATTERN.search(line) and line.strip() not in SYMBOL_DATA
    ]

    if not any([missing_manager_keys, missing_literals, missing_locales, incomplete, one_language, emoji]):
        print("Localization audit passed.")
        print(f"- manager keys: {len(manager_keys)}")
        print(f"- ui literals: {len(ui_literals)}")
        return 0

    print("Localization audit failed.")
    if missing_manager_keys:
        print(f"\nMissing localization keys ({len(missing_manager_keys)}):")
        for key in missing_manager_keys:
            print(f"  - {key}")

    if missing_literals:
        print(f"\nMissing UI literals in catalog ({len(missing_literals)}):")
        for literal in missing_literals:
            print(f"  - {literal}")

    if missing_locales:
        print(f"\nCatalog entries missing en/es locales ({len(missing_locales)}):")
        for key in missing_locales:
            print(f"  - {key}")

    for title, texts in [("Texts without one of the languages", incomplete), ("Spanish written in the code", one_language), ("Emoji", emoji)]:
        if texts:
            print(f"\n{title} ({len(texts)}):")
            for text in texts:
                print(f"  - {text}")

    return 1


if __name__ == "__main__":
    sys.exit(main())
