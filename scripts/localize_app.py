#!/usr/bin/env python3
"""Collect compiler-extracted strings and translate missing English entries on device.

Run after building with SWIFT_EMIT_LOC_STRINGS=YES. Translations are checked for
placeholder parity; failed batches stop without losing completed translations.
"""
import argparse
import json
from pathlib import Path
import re
import subprocess
import sqlite3

ROOT = Path(__file__).resolve().parents[1]
CATALOG = ROOT / "mac/App/Localizable.xcstrings"
PLACEHOLDER = re.compile(r"(?<!%)%(?!%)(?:\d+\$)?(?:\d+)?(?:\.\d+)?(?:ll|l|h|z)?[@diufFeEgGosxXc]")


def save(catalog):
    for key, item in catalog["strings"].items():
        english = item.get("localizations", {}).get("en", {}).get("stringUnit")
        if english:
            if not any(character.isalnum() for character in key):
                english["value"] = key
            leading = key[:len(key) - len(key.lstrip())]
            trailing = key[len(key.rstrip()):] if key != key.rstrip() else ""
            english["value"] = leading + english["value"].strip() + trailing if key.strip() else key
        item.setdefault("localizations", {})["sv"] = {"stringUnit": {"state": "translated", "value": key}}
    catalog["strings"] = dict(sorted(catalog["strings"].items()))
    CATALOG.write_text(json.dumps(catalog, ensure_ascii=False, indent=2) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--collect", action="store_true")
    parser.add_argument("--translate", action="store_true")
    parser.add_argument("--batch-size", type=int, default=12)
    parser.add_argument("--validate", action="store_true")
    parser.add_argument("--library-index", type=Path, help="Collect public pack prose from a downloaded library.json")
    parser.add_argument("--public-pack", type=Path, action="append", default=[],
                        help="Collect descriptions from an explicitly selected public .gspack (read-only)")
    args = parser.parse_args()
    catalog = json.loads(CATALOG.read_text()) if CATALOG.exists() else {
        "sourceLanguage": "sv", "strings": {}, "version": "1.0"}
    if args.collect:
        directory = ROOT / "builds/DerivedData/Build/Intermediates.noindex/GalaxySimulator.build/Debug/GalaxySimulator.build/Objects-normal/arm64"
        package_directory = ROOT / "builds/DerivedData/Build/Intermediates.noindex/GalaxyCatalog.build/Debug/GalaxyCatalog.build/Objects-normal/arm64"
        release_directory = Path(str(directory).replace("/Debug/", "/Release/"))
        release_package_directory = Path(str(package_directory).replace("/Debug/", "/Release/"))
        for path in sorted(directory.glob("*.stringsdata")) + sorted(package_directory.glob("*.stringsdata")) + sorted(release_directory.glob("*.stringsdata")) + sorted(release_package_directory.glob("*.stringsdata")):
            data = json.loads(path.read_text())
            for item in data.get("tables", {}).get("Localizable", []):
                key = item["key"]
                if key:
                    catalog["strings"].setdefault(key, {})
        # Help uses custom views whose string parameters are not compiler-extracted.
        # Collect plain literals only; image ids and symbols are not translatable.
        for path in sorted((ROOT / "mac/App/Help").glob("*.swift")) + [ROOT / "mac/App/GalaxySimulatorApp.swift", ROOT / "mac/App/WorldPanels.swift", ROOT / "mac/App/NebulaNotes.swift", ROOT / "mac/App/ForgedLook.swift", ROOT / "mac/App/WorldOverlay.swift", ROOT / "mac/App/DataSourcesView.swift", ROOT / "mac/App/StarLibraryViews.swift", ROOT / "mac/App/WorldSkyOverlay.swift", ROOT / "mac/App/WorldTags.swift"]:
            source = path.read_text()
            for match in re.finditer(r'"(?:[^"\\]|\\.)*"', source):
                literal = match.group()
                try:
                    key = json.loads(literal)
                except json.JSONDecodeError:
                    continue
                if any(char in key for char in "åäöÅÄÖ") or " " in key:
                    if "\\(" not in key:
                        catalog["strings"].setdefault(key, {})
        for key in ("Mer", "Granulation", "Korona", "Alias", "Typ", "Massa", "Radie", "Polerna", "Ringar", "Tundra", "Is", "Hemvärld", "Beskrivning", "Ja", "Avståndskälla", "Massakälla", "Spektralkälla", "norr", "nordost", "öster", "sydost", "söder", "sydväst", "väster", "nordväst", "Egna paket", "Skenbar magnitud härifrån", "Skenbar storlek härifrån"):
            catalog["strings"].setdefault(key, {})
        notes = json.loads((ROOT / "data/nebula_notes.json").read_text())
        for key in notes.get("notes", {}).values():
            catalog["strings"].setdefault(key, {})
        for path in sorted((ROOT / "tools/galaxy-pack/recipes").glob("*.json")):
            recipe = json.loads(path.read_text())
            for field in ("title", "summary", "description", "category"):
                if isinstance(recipe.get(field), str):
                    catalog["strings"].setdefault(recipe[field], {})
        if args.library_index:
            index = json.loads(args.library_index.read_text())
            for pack in index["packs"]:
                for field in ("title", "summary", "description", "category"):
                    if isinstance(pack.get(field), str):
                        catalog["strings"].setdefault(pack[field], {})
        for path in args.public_pack:
            with sqlite3.connect(path.resolve().as_uri() + "?mode=ro", uri=True) as database:
                for (description,) in database.execute("SELECT DISTINCT description FROM stars WHERE description IS NOT NULL"):
                    if description:
                        catalog["strings"].setdefault(description, {})
        save(catalog)
    if args.translate:
        keys = [key for key, item in catalog["strings"].items()
                if "en" not in item.get("localizations", {})]
        for start in range(0, len(keys), args.batch_size):
            batch = keys[start:start + args.batch_size]
            placeholders = [PLACEHOLDER.findall(key) for key in batch]
            masked = []
            for key in batch:
                index = iter(range(len(PLACEHOLDER.findall(key))))
                masked.append(PLACEHOLDER.sub(lambda match: f"__PH{next(index)}__", key))
            result = subprocess.run([
                "fm", "respond", "--no-stream", "--greedy", "--instructions",
                "Translate Swedish astronomy application UI text to natural English. Return ONLY a JSON array of strings in input order. Preserve every __PH0__ style token exactly, Markdown, line breaks and keyboard shortcuts. Do not translate proper names or invent facts.",
                json.dumps(masked, ensure_ascii=False)], capture_output=True, text=True)
            if result.returncode:
                raise SystemExit(f"On-device translation failed: {result.stderr or result.stdout}")
            text = result.stdout.strip()
            if text.startswith("```"):
                text = re.sub(r"^```(?:json)?\s*|\s*```$", "", text)
            # The on-device model may emit literal line breaks inside JSON strings.
            translated = json.loads(text, strict=False)
            if isinstance(translated, str) and len(batch) == 1:
                translated = [translated]
            if not isinstance(translated, list) or len(translated) != len(batch):
                raise SystemExit(f"Translation count mismatch at batch {start}: {translated!r}")
            for key, value, original_placeholders in zip(batch, translated, placeholders):
                if isinstance(value, str):
                    for index, placeholder in enumerate(original_placeholders):
                        value = value.replace(f"__PH{index}__", placeholder)
                if not isinstance(value, str) or sorted(PLACEHOLDER.findall(key)) != sorted(PLACEHOLDER.findall(value)):
                    raise SystemExit(f"Placeholder mismatch: {key!r} → {value!r}")
                # Preserve separators on sentence fragments used in concatenation.
                leading = key[:len(key) - len(key.lstrip())]
                trailing = key[len(key.rstrip()):] if key != key.rstrip() else ""
                value = leading + value.strip() + trailing
                catalog["strings"][key].setdefault("localizations", {})["en"] = {
                    "stringUnit": {"state": "translated", "value": value}}
            save(catalog)
            print(f"Translated {min(start + len(batch), len(keys))}/{len(keys)} missing strings", flush=True)
    if args.validate:
        missing = [key for key, item in catalog["strings"].items() if "en" not in item.get("localizations", {})]
        if missing:
            raise SystemExit(f"Missing English translations: {len(missing)}")
        for key, item in catalog["strings"].items():
            value = item["localizations"]["en"]["stringUnit"]["value"]
            if sorted(PLACEHOLDER.findall(key)) != sorted(PLACEHOLDER.findall(value)):
                raise SystemExit(f"Placeholder mismatch: {key!r}")
    print(f"{len(catalog['strings'])} catalogue entries")


if __name__ == "__main__":
    main()
