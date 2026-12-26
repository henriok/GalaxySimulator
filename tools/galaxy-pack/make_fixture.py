#!/usr/bin/env python3
"""Writes the frozen .gspack v1 fixture (mac/Tests/Fixtures/format-v1.gspack).

Run once per format version; the file is committed and must never be regenerated for v1. Tests in
mac/Tests/GalaxyCatalogTests/FormatFixtureTests.swift read it, so every later app still opens v1 packs.
It exercises every part of the format: core and world-building star columns, aliases, nebulae and annotations.
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from gspack.format import PackWriter  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "mac/Tests/Fixtures/format-v1.gspack"


def main() -> None:
    OUT.unlink(missing_ok=True)
    writer = PackWriter(OUT, {"id": "format-fixture", "title": "Formatfixtur v1", "summary": "Fryst testfil för .gspack v1.",
                              "version": "1", "author": "Galaxy Simulator", "license": "CC0-1.0", "category": "Test",
                              "description": "Ändras aldrig. Nya appversioner måste läsa den.",
                              "created": "2026-12-26T00:00:00Z", "metadata_schema": "1", "metadata_count": "1"})
    writer.add({"id": "format-fixture:aurora", "name": "Aurora", "catalog_name": "FX 1", "x_ly": 10.0, "y_ly": 0.0,
                "z_ly": 0.0, "distance_ly": 10.0, "ra_deg": 0.0, "dec_deg": 0.0, "apparent_magnitude": 3.2,
                "absolute_magnitude": 4.8, "bp_rp": 0.82, "temperature_k": 5800.0, "spectral_class": "G2V",
                "color_hex": "#fff4e8", "mass_solar": 1.0, "luminosity_solar": 1.0, "extinction_ag_mag": 0.0,
                "distance_reliable": 1, "source": "fictional", "notes": "Fixtur",
                "affiliation": "Testförbundet", "colony_class": "Core world", "homeworld": 1,
                "description": "Hemvärld i fixturen."}, [("Aurora", 0), ("FX Aurora", 20)])
    writer.add({"id": "gaia-dr4-1", "x_ly": 0.0, "y_ly": 20.0, "z_ly": 0.0, "distance_ly": 20.0,
                "color_hex": "#ffcc99", "distance_reliable": 0})
    writer.add_nebula({"id": "fixture-nebula", "name": "Fixturnebulosan", "type": "planetary", "ra_deg": 90.0,
                       "dec_deg": 0.0, "x_ly": 0.0, "y_ly": 0.0, "z_ly": 100.0, "distance_ly": 100.0,
                       "distance_err_ly": 5.0, "distance_source": "fixture", "distance_reliable": True,
                       "size_x_ly": 1.0, "size_y_ly": 0.8, "size_z_ly": 0.6, "size_source": "fixture", "shell": True,
                       "seed": 42, "aliases": ["FX N1"]})
    writer.annotate("gaia-dr4-1", {"id": "gaia-dr4-1", "common_name": "Annoterad"}, [("Annoterad", 0)], render_flags=1)
    info = writer.close()
    print(f"Wrote {OUT} ({info['star_count']} stars, {info['nebula_count']} nebulae)")


if __name__ == "__main__":
    main()
