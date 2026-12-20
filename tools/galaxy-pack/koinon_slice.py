#!/usr/bin/env python3
"""Completes the private Koïnon slice and preserves the entire original catalogue.

The source catalogue is opened read-only. Existing slice render rows stay unchanged;
only IDs absent from slice, starter and companion packs become new render rows.
Every source star gets a typed, null-preserving metadata annotation, including stars
owned by the starter/companions. No source field list is hard-coded.
"""
from __future__ import annotations

import argparse
from collections import defaultdict
import hashlib
import json
from pathlib import Path
import sqlite3
import struct

from gspack import PackWriter, verify

ROOT = Path(__file__).resolve().parents[2]
RECORD = struct.Struct("<dddffIIIf")
HEADER = struct.Struct("<8sIIQ")


def connect(path):
    db = sqlite3.connect(Path(path).resolve().as_uri() + "?mode=ro", uri=True)
    db.row_factory = sqlite3.Row
    return db


def ids(path):
    with connect(path) as db:
        return {row[0] for row in db.execute("SELECT id FROM stars")}


def rebuild(source, original, starter, companions, output, version):
    source, original, output = Path(source), Path(original), Path(output)
    if output.resolve() == original.resolve() or output.resolve().is_relative_to(source.resolve()):
        raise ValueError("output must not replace the original pack or source catalogue")
    with connect(source / "metadata.sqlite") as db:
        rows = [dict(row) for row in db.execute("SELECT * FROM stars ORDER BY render_index")]
        aliases = defaultdict(list)
        for row in db.execute("SELECT render_index, alias, priority FROM aliases ORDER BY render_index, priority, alias"):
            aliases[row[0]].append((row[1], row[2]))
    with (source / "stars.bin").open("rb") as stream:
        magic, schema, size, count = HEADER.unpack(stream.read(HEADER.size))
        if (magic, schema, size, count) != (b"GALAXY01", 1, RECORD.size, len(rows)):
            raise ValueError("source render header does not match metadata")
        flags = []
        for index, row in enumerate(rows):
            record = RECORD.unpack(stream.read(RECORD.size))
            if row["render_index"] != index or record[7] != index:
                raise ValueError("source render indices do not match")
            flags.append(record[6])
        if stream.read(1):
            raise ValueError("unexpected source render data")
    with connect(original) as db:
        info = dict(db.execute("SELECT key, value FROM info"))
        old_rows = [dict(row) for row in db.execute("SELECT * FROM stars")]
        old_aliases = defaultdict(list)
        for row in db.execute("SELECT star_id, alias, priority FROM aliases"):
            old_aliases[row[0]].append((row[1], row[2]))
    source_ids = {row["id"] for row in rows}
    old_ids = {row["id"] for row in old_rows}
    covered = old_ids | ids(starter)
    for path in companions:
        covered |= ids(path)
    missing = source_ids - covered
    info.update(version=version, metadata_schema="1", metadata_count=str(len(rows)),
                metadata_source_sha256=hashlib.sha256((source / "metadata.sqlite").read_bytes()).hexdigest(),
                summary="Koïnons handelsstråk och hemvärldar, med hela ursprungskatalogens metadata.",
                description="Det kompletterande Koïnon-utsnittet med handelsstråk, hemvärldarnas omgivningar och himlar. "
                            "Kompletterar grundkatalogen och Solgrannskapet – allt inom 100 pc. "
                            "Alla ursprungliga stjärnuppgifter och alternativa namn är bevarade.")
    writer = PackWriter(output, info)
    for row in old_rows:
        assert writer.add(row, old_aliases[row["id"]])
    for row, render_flags in zip(rows, flags):
        sid = row["id"]
        if sid in missing:
            star = dict(row, name=row["common_name"] or row.get("constellation_name"), source=row["source_type"])
            assert writer.add(star, aliases[row["render_index"]])
        writer.annotate(sid, row, aliases[row["render_index"]], render_flags)
    writer.close()
    verify(output)
    with connect(output) as db:
        result_ids = {row[0] for row in db.execute("SELECT id FROM stars")}
        assert result_ids == old_ids | missing
        assert source_ids <= result_ids | covered
        annotations = {row[0]: (json.loads(row[1]), row[2]) for row in db.execute("SELECT * FROM star_metadata")}
        result_aliases = defaultdict(list)
        for row in db.execute("SELECT star_id, alias, priority FROM metadata_aliases ORDER BY star_id, priority, alias"):
            result_aliases[row[0]].append((row[1], row[2]))
        for row, render_flags in zip(rows, flags):
            assert annotations[row["id"]] == (row, render_flags), row["id"]
            assert result_aliases[row["id"]] == aliases[row["render_index"]], row["id"]
        preserved_aliases = defaultdict(list)
        for row in db.execute("SELECT star_id, alias, priority FROM aliases ORDER BY star_id, priority, alias"):
            preserved_aliases[row[0]].append((row[1], row[2]))
        for old in old_rows:
            assert preserved_aliases[old["id"]] == sorted(old_aliases[old["id"]], key=lambda a: (a[1], a[0]))
            new = dict(db.execute("SELECT * FROM stars WHERE id = ?", (old["id"],)).fetchone())
            assert all(new[key] == value for key, value in old.items()), old["id"]
    report = dict(source_count=len(rows), original_slice_count=len(old_rows), added_render_rows=len(missing),
                  target_render_count=len(result_ids), metadata_annotations=len(rows),
                  metadata_only_annotations=len(source_ids - result_ids),
                  source_fields=len(rows[0]), aliases=sum(map(len, aliases.values())),
                  missing_before=len(missing), missing_after=0, preserved_old_ids=len(old_ids),
                  preserved_render_flags=len(flags), output=str(output))
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("version")
    parser.add_argument("--source", type=Path, default=ROOT.parent / "Koinon-data/catalog")
    parser.add_argument("--original", type=Path, default=ROOT / "builds/Library/private/koinon-slice.gspack")
    parser.add_argument("--starter", type=Path, default=ROOT / "mac/Catalog/metadata.sqlite")
    parser.add_argument("--companion", type=Path, action="append")
    parser.add_argument("-o", "--output", type=Path, default=ROOT / "builds/Library/private/updated/koinon-slice.gspack")
    args = parser.parse_args()
    companions = args.companion or [ROOT / "builds/Library/packs/local-100pc.gspack"]
    print(json.dumps(rebuild(args.source, args.original, args.starter, companions, args.output, args.version), indent=2))


if __name__ == "__main__":
    main()
