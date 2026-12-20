"""Writer and verifier for .gspack files (format version 1).

A pack is a single SQLite database:

    info(key TEXT PRIMARY KEY, value TEXT)   format, format_version, id, title, summary, ...
    stars(...)                               one row per star, see STAR_COLUMNS
    aliases(star_id, alias, priority)        extra searchable names

Star ids are global: Gaia stars use "gaia-dr4-<source_id>" (the same id as the app's base catalogue), so the
app can merge overlapping packs. Fictional or other stars use "<pack id>:<local id>".
"""
from __future__ import annotations

import json
import math
import re
import sqlite3
from datetime import datetime, timezone
from pathlib import Path

FORMAT = "gspack"
FORMAT_VERSION = 1
ID_RE = re.compile(r"^[a-z0-9][a-z0-9-]{1,62}$")

# name, SQL type, required
STAR_COLUMNS = [
    ("id", "TEXT PRIMARY KEY", True),
    ("name", "TEXT", False),            # common name, shown as label
    ("catalog_name", "TEXT", False),    # e.g. "Gaia DR4 123..."
    ("x_ly", "REAL", True), ("y_ly", "REAL", True), ("z_ly", "REAL", True),  # ICRS equatorial, light years
    ("distance_ly", "REAL", True),
    ("ra_deg", "REAL", False), ("dec_deg", "REAL", False),
    ("parallax_mas", "REAL", False), ("parallax_error_mas", "REAL", False),
    ("apparent_magnitude", "REAL", False),  # Gaia G (or V) seen from the Sun
    ("absolute_magnitude", "REAL", False),
    ("bp_rp", "REAL", False), ("temperature_k", "REAL", False),
    ("spectral_class", "TEXT", False), ("color_hex", "TEXT", True),
    ("mass_solar", "REAL", False), ("luminosity_solar", "REAL", False),
    ("extinction_ag_mag", "REAL", False),
    ("distance_reliable", "INTEGER", True),
    ("source", "TEXT", False),          # gaia_dr4, fictional, ...
    ("notes", "TEXT", False),
]
COLUMN_NAMES = [c[0] for c in STAR_COLUMNS]
# Optional world-building columns after the core ones (older packs lack them; readers must not require them).
# A pack may also annotate stars that another layer already has (same id): the app shows these fields on that star.
WORLD_COLUMNS = [
    ("affiliation", "TEXT"),            # faction or people the star belongs to
    ("colony_class", "TEXT"),           # e.g. "Core world", "I-planet"
    ("homeworld", "INTEGER"),           # 1 for a homeworld: labelled, listed and used as a thinning centre
    ("description", "TEXT"),            # one line for the inspector
]
ALL_COLUMNS = COLUMN_NAMES + [c[0] for c in WORLD_COLUMNS]
REQUIRED_INFO = ("id", "title", "summary", "version")
# Optional `nebulae` table (app 0.14.0+): one row per nebula, positions in the same ICRS light-year frame as stars.
# A pack may carry only nebulae (star_count 0). Ids are global (e.g. "m42", "pn-g036.1-57.1"), so packs merge.
NEBULA_TYPES = ("emission", "reflection", "dark", "planetary", "snr")
NEBULA_COLUMNS = [
    ("id", "TEXT PRIMARY KEY"), ("name", "TEXT NOT NULL"), ("type", "TEXT NOT NULL"),
    ("ra_deg", "REAL NOT NULL"), ("dec_deg", "REAL NOT NULL"),
    ("x_ly", "REAL NOT NULL"), ("y_ly", "REAL NOT NULL"), ("z_ly", "REAL NOT NULL"),
    ("distance_ly", "REAL NOT NULL"), ("distance_err_ly", "REAL NOT NULL"),
    ("distance_source", "TEXT NOT NULL"), ("distance_reliable", "INTEGER NOT NULL"),
    ("size_x_ly", "REAL NOT NULL"), ("size_y_ly", "REAL NOT NULL"), ("size_z_ly", "REAL NOT NULL"),  # full extents
    ("size_source", "TEXT NOT NULL"), ("shell", "INTEGER NOT NULL"),  # 1 for PN and SNR shells
    ("seed", "INTEGER NOT NULL"),       # orientation and noise seed (0..2^32-1)
    ("aliases", "TEXT NOT NULL"),       # JSON array of other names
]
NEBULA_NAMES = [c[0] for c in NEBULA_COLUMNS]


class PackWriter:
    """Streams stars into a new pack; `close()` writes the summary info and compacts the file."""

    def __init__(self, path: Path, info: dict):
        missing = [k for k in REQUIRED_INFO if not info.get(k)]
        if missing:
            raise ValueError(f"missing pack info: {', '.join(missing)}")
        if not ID_RE.match(info["id"]):
            raise ValueError("pack id must be 2-63 characters a-z, 0-9 and '-'")
        self.path, self.info = Path(path), dict(info)
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self.temporary = self.path.with_suffix(".gspack-partial")
        self.temporary.unlink(missing_ok=True)
        self.db = sqlite3.connect(self.temporary)
        self.db.execute("PRAGMA journal_mode = OFF")
        self.db.execute("PRAGMA synchronous = OFF")
        self.db.execute("PRAGMA application_id = 1196643403")  # 'GSPK'
        self.db.execute("PRAGMA user_version = %d" % FORMAT_VERSION)
        self.db.execute("CREATE TABLE info (key TEXT PRIMARY KEY, value TEXT NOT NULL)")
        self.db.execute("CREATE TABLE stars (" + ", ".join([f"{n} {t}" for n, t, _ in STAR_COLUMNS]
                                                          + [f"{n} {t}" for n, t in WORLD_COLUMNS]) + ")")
        self.db.execute("CREATE TABLE aliases (star_id TEXT NOT NULL, alias TEXT NOT NULL, priority INTEGER NOT NULL)")
        self.count, self.max_distance, self.seen = 0, 0.0, set()
        self.named = 0
        self.spectral: dict[str, int] = {}
        self.nebula_count, self.nebula_ids = 0, set()
        self.nebula_kinds: dict[str, int] = {}

    def annotate(self, star_id: str, fields: dict, aliases=(), render_flags: int = 0) -> None:
        """Preserves arbitrary source fields (including nulls) without adding a render row.

        Fields override inspector metadata of the same global ID in any earlier layer.
        Alias priorities and source render flags are retained independently of render ownership.
        """
        self.db.execute("CREATE TABLE IF NOT EXISTS star_metadata "
                        "(star_id TEXT PRIMARY KEY, fields_json TEXT NOT NULL, render_flags INTEGER NOT NULL)")
        self.db.execute("CREATE TABLE IF NOT EXISTS metadata_aliases "
                        "(star_id TEXT NOT NULL, alias TEXT NOT NULL, priority INTEGER NOT NULL)")
        self.db.execute("INSERT INTO star_metadata VALUES (?,?,?)",
                        (star_id, json.dumps(fields, ensure_ascii=False, allow_nan=False), render_flags))
        self.db.executemany("INSERT INTO metadata_aliases VALUES (?,?,?)", [(star_id, a, p) for a, p in aliases])

    def add_nebula(self, nebula: dict) -> bool:
        """Adds one nebula (keys as NEBULA_COLUMNS; `aliases` a list); duplicate ids are skipped and return False."""
        nid = nebula["id"]
        if nid in self.nebula_ids:
            return False
        if nebula["type"] not in NEBULA_TYPES:
            raise ValueError(f"nebula {nid}: unknown type {nebula['type']!r}")
        for key in ("x_ly", "y_ly", "z_ly", "distance_ly", "size_x_ly", "size_y_ly", "size_z_ly"):
            if not math.isfinite(nebula[key]):
                raise ValueError(f"nebula {nid}: {key} is not finite")
        if min(nebula["size_x_ly"], nebula["size_y_ly"], nebula["size_z_ly"]) <= 0:
            raise ValueError(f"nebula {nid}: sizes must be positive")
        if not self.nebula_ids:
            self.db.execute("CREATE TABLE nebulae (" + ", ".join(f"{n} {t}" for n, t in NEBULA_COLUMNS) + ")")
        self.nebula_ids.add(nid)
        row = {**nebula, "aliases": json.dumps(list(nebula.get("aliases") or []), ensure_ascii=False),
               "distance_reliable": int(bool(nebula["distance_reliable"])), "shell": int(bool(nebula["shell"]))}
        self.db.execute(f"INSERT INTO nebulae VALUES ({','.join('?' * len(NEBULA_NAMES))})", [row[n] for n in NEBULA_NAMES])
        self.nebula_count += 1
        self.max_distance = max(self.max_distance, nebula["distance_ly"])
        self.nebula_kinds[nebula["type"]] = self.nebula_kinds.get(nebula["type"], 0) + 1
        return True

    def add(self, star: dict, aliases: list[tuple[str, int]] = ()) -> bool:
        """Adds one star; duplicates (same id) are skipped and return False."""
        sid = star["id"]
        if sid in self.seen:
            return False
        for name, _, required in STAR_COLUMNS:
            if required and star.get(name) is None:
                raise ValueError(f"star {sid}: missing {name}")
        for key in ("x_ly", "y_ly", "z_ly", "distance_ly"):
            if not math.isfinite(star[key]):
                raise ValueError(f"star {sid}: {key} is not finite")
        if not re.match(r"^#[0-9a-fA-F]{6}$", star["color_hex"]):
            raise ValueError(f"star {sid}: color_hex must look like #rrggbb")
        self.seen.add(sid)
        self.db.execute(f"INSERT INTO stars VALUES ({','.join('?' * len(ALL_COLUMNS))})",
                        [star.get(n) for n in ALL_COLUMNS])
        if aliases:
            self.db.executemany("INSERT INTO aliases VALUES (?,?,?)", [(sid, a, p) for a, p in aliases if a])
        self.count += 1
        self.named += bool(star.get("name"))
        self.max_distance = max(self.max_distance, star["distance_ly"])
        letter = (star.get("spectral_class") or "?")[:1]
        self.spectral[letter] = self.spectral.get(letter, 0) + 1
        return True

    def close(self) -> dict:
        if self.count == 0 and self.nebula_count == 0:
            raise ValueError("a pack needs at least one star or nebula")
        if self.db.execute("SELECT 1 FROM sqlite_master WHERE name = 'star_metadata'").fetchone():
            self.db.execute("CREATE INDEX metadata_aliases_star ON metadata_aliases(star_id, priority)")
            self.db.execute("CREATE INDEX metadata_aliases_alias ON metadata_aliases(alias COLLATE NOCASE)")
        self.db.execute("CREATE INDEX aliases_alias ON aliases(alias COLLATE NOCASE)")
        self.db.execute("CREATE INDEX aliases_star ON aliases(star_id)")
        self.db.execute("CREATE INDEX stars_name ON stars(name COLLATE NOCASE)")
        self.db.execute("CREATE INDEX stars_catalog_name ON stars(catalog_name COLLATE NOCASE)")
        info = {**self.info, "format": FORMAT, "format_version": str(FORMAT_VERSION),
                "star_count": str(self.count), "named_count": str(self.named),
                "max_distance_ly": f"{self.max_distance:.1f}",
                "spectral_counts": json.dumps(dict(sorted(self.spectral.items()))),
                "created": self.info.get("created") or datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")}
        if self.nebula_count:
            info["nebula_count"] = str(self.nebula_count)
            info["nebula_counts"] = json.dumps({k: self.nebula_kinds[k] for k in NEBULA_TYPES if k in self.nebula_kinds})
        self.db.executemany("INSERT INTO info VALUES (?, ?)", [(k, str(v)) for k, v in info.items()])
        self.db.commit()
        self.db.execute("VACUUM")
        self.db.close()
        self.temporary.replace(self.path)
        return info


def read_info(path: Path) -> dict:
    with sqlite3.connect(f"{Path(path).resolve().as_uri()}?mode=ro", uri=True) as db:
        return dict(db.execute("SELECT key, value FROM info"))


def verify(path: Path) -> dict:
    """Checks structure and contents; raises ValueError on the first problem, returns the info."""
    with sqlite3.connect(f"{Path(path).resolve().as_uri()}?mode=ro", uri=True) as db:
        if db.execute("PRAGMA quick_check").fetchone()[0] != "ok":
            raise ValueError("database is damaged")
        info = dict(db.execute("SELECT key, value FROM info"))
        if info.get("format") != FORMAT or info.get("format_version") != str(FORMAT_VERSION):
            raise ValueError("not a version 1 .gspack file")
        columns = [r[1] for r in db.execute("PRAGMA table_info(stars)")]
        if columns[:len(COLUMN_NAMES)] != COLUMN_NAMES or columns[len(COLUMN_NAMES):] not in ([], ALL_COLUMNS[len(COLUMN_NAMES):]):
            raise ValueError("unexpected star columns")
        count = db.execute("SELECT COUNT(*) FROM stars").fetchone()[0]
        if str(count) != info.get("star_count"):
            raise ValueError("star_count does not match the stars table")
        bad = db.execute("SELECT COUNT(*) FROM stars WHERE x_ly IS NULL OR y_ly IS NULL OR z_ly IS NULL "
                         "OR distance_ly IS NULL OR distance_ly < 0 OR color_hex IS NULL").fetchone()[0]
        if bad:
            raise ValueError(f"{bad} stars lack position, distance or colour")
        tables = {r[0] for r in db.execute("SELECT name FROM sqlite_master WHERE type = 'table'")}
        nebulae = db.execute("SELECT COUNT(*) FROM nebulae").fetchone()[0] if "nebulae" in tables else 0
        if str(nebulae) != info.get("nebula_count", "0"):
            raise ValueError("nebula_count does not match the nebulae table")
        if nebulae:
            if [r[1] for r in db.execute("PRAGMA table_info(nebulae)")] != NEBULA_NAMES:
                raise ValueError("unexpected nebula columns")
            kinds = ",".join(f"'{k}'" for k in NEBULA_TYPES)
            if db.execute(f"SELECT COUNT(*) FROM nebulae WHERE type NOT IN ({kinds}) OR size_x_ly <= 0 "
                          "OR size_y_ly <= 0 OR size_z_ly <= 0").fetchone()[0]:
                raise ValueError("nebulae with unknown type or non-positive size")
        if "star_metadata" in tables:
            if "metadata_aliases" not in tables:
                raise ValueError("metadata annotations lack aliases table")
            annotation_count = db.execute("SELECT COUNT(*) FROM star_metadata").fetchone()[0]
            if "metadata_count" in info and str(annotation_count) != info["metadata_count"]:
                raise ValueError("metadata_count does not match annotations")
            for sid, fields_json, flags in db.execute("SELECT star_id, fields_json, render_flags FROM star_metadata"):
                fields = json.loads(fields_json)
                if not isinstance(fields, dict) or fields.get("id", sid) != sid or not 0 <= flags <= 31:
                    raise ValueError(f"invalid metadata annotation: {sid}")
            if db.execute("SELECT COUNT(*) FROM metadata_aliases WHERE star_id NOT IN "
                          "(SELECT star_id FROM star_metadata)").fetchone()[0]:
                raise ValueError("orphan metadata aliases")
        if count == 0 and nebulae == 0:
            raise ValueError("pack has neither stars nor nebulae")
    return info
