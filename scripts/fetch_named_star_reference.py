#!/usr/bin/env python3
"""Snapshot a bounded bright-star sample from the official WGSN name table."""
import argparse
import hashlib
import json
import math
import urllib.request
from datetime import datetime, timezone
from html.parser import HTMLParser
from pathlib import Path

SOURCE = "https://exopla.net/star-names/modern-iau-star-names/"
ROOT = Path(__file__).resolve().parents[1]


class NameTable(HTMLParser):
    def __init__(self):
        super().__init__()
        self.in_table = False
        self.in_cell = False
        self.cells = []
        self.rows = []
        self.text = []

    def handle_starttag(self, tag, attrs):
        if tag == "table" and dict(attrs).get("id") == "table_1":
            self.in_table = True
        if self.in_table and tag == "tr":
            self.cells = []
        if self.in_table and tag in ("td", "th"):
            self.in_cell = True
            self.text = []

    def handle_data(self, data):
        if self.in_cell:
            self.text.append(data)

    def handle_endtag(self, tag):
        if self.in_table and tag in ("td", "th"):
            self.cells.append(" ".join("".join(self.text).split()))
            self.in_cell = False
        if self.in_table and tag == "tr" and self.cells:
            self.rows.append(self.cells)
        if tag == "table":
            self.in_table = False


def parse_reference(html, limit=30):
    parser = NameTable()
    parser.feed(html)
    expected = ["proper names", "NEC+", "Designation", "HIP", "Bayer ID"]
    if not parser.rows or parser.rows[0][:5] != expected:
        raise ValueError("WGSN table schema changed")
    stars = []
    for row in parser.rows[1:]:
        if len(row) != 17:
            raise ValueError("Unexpected WGSN row length")
        name, hip = row[0], row[3]
        try:
            ra, dec, magnitude = map(float, (row[13], row[14], row[15]))
        except ValueError:
            continue
        # Keep component suffixes verbatim; do not coerce identifiers to numbers.
        if not hip or hip in ("-", "_") or not hip[0].isdigit():
            continue
        if not all(math.isfinite(v) for v in (ra, dec, magnitude)) or not (0 <= ra < 360 and -90 <= dec <= 90):
            continue
        stars.append({"name": name, "identifier": "HIP " + hip, "designation": row[2],
                      "bayer": row[4], "ra_deg": ra, "dec_deg": dec, "magnitude": magnitude,
                      "adopted": row[10]})
    stars.sort(key=lambda s: (s["magnitude"], s["name"]))
    selected = stars[:limit]
    if len(selected) != limit or len({s["identifier"] for s in selected}) != limit:
        raise ValueError("Incomplete or ambiguous bright-star reference")
    return selected


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--limit", type=int, default=30)
    args = parser.parse_args()
    if not 1 <= args.limit <= 100:
        parser.error("limit must be between 1 and 100")
    with urllib.request.urlopen(SOURCE, timeout=90) as response:
        payload = response.read()
    stars = parse_reference(payload.decode("utf-8"), args.limit)
    result = {"source": SOURCE, "retrieved_at": datetime.now(timezone.utc).isoformat(),
              "source_sha256": hashlib.sha256(payload).hexdigest(),
              "selection": f"{args.limit} brightest entries with HIP identities in the WGSN table; not a complete name catalog",
              "stars": stars}
    output = ROOT / "data/named_stars_reference.json"
    output.write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"Saved {len(stars)} WGSN names to {output}")


if __name__ == "__main__":
    main()
