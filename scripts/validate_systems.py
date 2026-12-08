#!/usr/bin/env python3
"""Validate star-system description files in data/systems/ (schema_version 1).

The files describe systems the way a passing survey ship would: orbital and
physical parameters plus a list of procedural surface features. No textures.
See docs/views-architecture.md.
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SYSTEMS = ROOT / "data" / "systems"
PLANET_TYPES = {"rocky", "gas_giant", "ice_giant", "dwarf"}
BIOMES = {"desert", "forest", "boreal", "tundra", "grassland", "ice"}


def _lat_lon(errors: list[str], where: str, lat: float, lon: float) -> None:
    if not -90 <= lat <= 90:
        errors.append(f"{where}: latitude {lat} out of range")
    if not -180 <= lon <= 360:
        errors.append(f"{where}: longitude {lon} out of range")


def _color(errors: list[str], where: str, value) -> None:
    if not (isinstance(value, list) and len(value) == 3 and all(0 <= c <= 1 for c in value)):
        errors.append(f"{where}: colour must be three values in 0...1")


def validate_surface(errors: list[str], where: str, surface: dict) -> None:
    if not isinstance(surface.get("seed"), int):
        errors.append(f"{where}: surface.seed must be an integer")
    for continent in surface.get("continents", []):
        name = f"{where}/{continent.get('name', '?')}"
        if not continent.get("note"):
            errors.append(f"{name}: missing survey note")
        if not continent.get("blobs"):
            errors.append(f"{name}: continent needs at least one blob")
        for blob in continent.get("blobs", []):
            if len(blob) != 3 or blob[2] <= 0:
                errors.append(f"{name}: blob must be [lat, lon, extent_deg > 0]")
            else:
                _lat_lon(errors, name, blob[0], blob[1])
    for ridge in surface.get("ranges", []):
        name = f"{where}/{ridge.get('name', '?')}"
        if len(ridge.get("points", [])) < 2:
            errors.append(f"{name}: range needs at least two points")
        for lat, lon in ridge.get("points", []):
            _lat_lon(errors, name, lat, lon)
        if ridge.get("width_deg", 0) <= 0:
            errors.append(f"{name}: width_deg must be positive")
    for region in surface.get("regions", []):
        name = f"{where}/{region.get('name', '?')}"
        if region.get("biome") not in BIOMES:
            errors.append(f"{name}: unknown biome {region.get('biome')}")
        _lat_lon(errors, name, region.get("lat", 0), region.get("lon", 0))


def validate_system(data: dict, source: str = "") -> list[str]:
    errors: list[str] = []
    if data.get("schema_version") != 1:
        errors.append(f"{source}: schema_version must be 1")
    for key in ("id", "name", "star", "planets"):
        if key not in data:
            errors.append(f"{source}: missing {key}")
    star = data.get("star", {})
    for key in ("name", "teff_k", "radius_solar", "luminosity_solar"):
        if key not in star:
            errors.append(f"{source}: star missing {key}")
    ids: set[str] = set()
    for planet in data.get("planets", []):
        where = f"{source}/{planet.get('id', '?')}"
        if planet.get("id") in ids:
            errors.append(f"{where}: duplicate planet id")
        ids.add(planet.get("id"))
        if planet.get("type") not in PLANET_TYPES:
            errors.append(f"{where}: unknown type {planet.get('type')}")
        for key in ("semi_major_axis_au", "period_days", "radius_earth"):
            if not isinstance(planet.get(key), (int, float)) or planet[key] <= 0:
                errors.append(f"{where}: {key} must be positive")
        if not 0 <= planet.get("eccentricity", 0) < 1:
            errors.append(f"{where}: eccentricity must be in [0, 1)")
        if "atmosphere" in planet:
            _color(errors, f"{where}/atmosphere", planet["atmosphere"].get("color"))
        if "surface" in planet:
            validate_surface(errors, where, planet["surface"])
        rings = planet.get("rings")
        if rings and not 1 < rings["inner_radius"] < rings["outer_radius"]:
            errors.append(f"{where}: rings need 1 < inner_radius < outer_radius")
    axes = [p.get("semi_major_axis_au", 0) for p in data.get("planets", [])]
    if axes != sorted(axes):
        errors.append(f"{source}: planets must be ordered by semi-major axis")
    return errors


def main() -> int:
    errors: list[str] = []
    files = sorted(SYSTEMS.glob("*.json"))
    for path in files:
        errors += validate_system(json.loads(path.read_text(encoding="utf-8")), path.name)
    for error in errors:
        print(error, file=sys.stderr)
    print(f"{len(files)} system files, {len(errors)} errors")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
