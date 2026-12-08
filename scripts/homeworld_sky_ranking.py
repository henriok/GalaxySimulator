#!/usr/bin/env python3
"""Rank the brightest real stars seen from each Koinon homeworld and write one canvas per world.

Reads mac/Catalog/metadata.sqlite (positions in ly, extinction-corrected absolute G magnitude),
mac/Catalog/koinon.json (homeworld positions) and data/exoplanets/systems.json (planet hosts).
Apparent magnitude from a homeworld: m = M_G + 5 log10(d_pc / 10), no interstellar extinction
re-applied (same convention as apparent_mag_niva etc. in the catalog).

The "importance" score is a rule-based worldbuilding heuristic, not science:
  habitability (spectral type + luminosity class), reachability (distance from the homeworld),
  plus bonuses for known planets and for being a prominent navigation beacon.
"""
from __future__ import annotations

import json
import math
import re
import sqlite3
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parent.parent
CANVAS_DIR = Path.home() / ".cursor/projects/Users-henrik-dev-Galaxy-simulator/canvases"
TEMPLATE = ROOT / "scripts/templates/homeworld_sky.canvas.tsx.tmpl"
LY_PER_PC = 3.261563777
TOP_N = 120

# Approximate main-sequence absolute G magnitude by effective temperature (K), for giant detection.
MS_TABLE = ((40000, -4.5), (20000, -2.0), (10000, 0.8), (8000, 2.0), (7000, 2.8), (6000, 4.2),
            (5500, 5.0), (5000, 5.8), (4500, 6.7), (4000, 7.8), (3500, 9.5), (3000, 12.0), (2600, 14.5))


def ms_abs_mag(teff: float) -> float:
    for (t1, m1), (t2, m2) in zip(MS_TABLE, MS_TABLE[1:]):
        if t2 <= teff <= t1:
            return m1 + (m2 - m1) * (t1 - teff) / (t1 - t2)
    return MS_TABLE[0][1] if teff > MS_TABLE[0][0] else MS_TABLE[-1][1]


def lum_class(spec: str | None, teff: float | None, absmag: float) -> str:
    """'V', 'IV', 'III', 'II', 'I', 'WD' or '?' from the spectral string, else from M_G vs Teff."""
    if spec:
        if re.match(r"^D[ABOQZCX]", spec):
            return "WD"
        m = re.search(r"(Ia|Iab|Ib|III|II|IV|V)", spec.replace("VI", "V"))
        if m:
            tag = m.group(1)
            return "I" if tag.startswith("I") and tag not in ("II", "III", "IV") else tag
    if teff:
        excess = ms_abs_mag(teff) - absmag
        if excess > 8.0:
            return "I"
        if excess > 6.5:
            return "II"
        if excess > 2.5:
            return "III"
        if excess > 1.0:
            return "IV"
        if excess < -4:
            return "WD"
        return "V"
    return "?"


def type_letter(spec: str | None, teff: float | None) -> str:
    if spec and spec[0] in "OBAFGKM":
        return spec[0]
    if spec and spec.startswith("D"):
        return "D"
    if not teff:
        return "?"
    for limit, letter in ((30000, "O"), (10000, "B"), (7500, "A"), (6000, "F"), (5200, "G"), (3700, "K")):
        if teff >= limit:
            return letter
    return "M"


HAB = {  # (score 0-10, Swedish reason) for main-sequence stars
    "O": (0.3, "O-stjärna: lever bara några miljoner år, intensiv UV"),
    "B": (0.8, "B-stjärna: för kort liv (<300 Myr) för komplext liv"),
    "A": (2.5, "A-stjärna: kort liv (~1 Gyr) och stark UV, men möjlig utpost"),
    "F": (7.0, "F-stjärna: stabil, bred beboelig zon, något hårdare UV"),
    "G": (10.0, "G-stjärna: sollik, gynnsammast för jordlika världar"),
    "K": (9.0, "K-stjärna: lugn och långlivad, bra för beboeliga planeter"),
    "M": (5.0, "M-dvärg: långlivad men tidvattenlåsta planeter och flares"),
}


def habitability(letter: str, lc: str, spec: str | None) -> tuple[float, str]:
    if lc == "WD":
        return 0.5, "vit dvärg: stjärnrest, planeter troligen sterila"
    if lc == "I":
        return 0.2, "superjätte: kort liv, slutar som supernova"
    if lc in ("II", "III"):
        return 1.5, "jätte: utvecklad stjärna, beboelig zon har flyttat utåt"
    base, why = HAB.get(letter, (2.0, "okänd typ"))
    if letter == "F" and spec and len(spec) > 1 and spec[1].isdigit() and int(spec[1]) < 5:
        base, why = 5.5, "tidig F-stjärna: kortare liv, hårdare UV"
    if lc == "IV":
        return base * 0.6, why + "; underjätte på väg av huvudserien"
    return base, why


def reachability(d_ly: float) -> float:
    """10 next door, ~5 at 60 ly, ~1 at 200 ly."""
    return 10.0 * math.exp(-d_ly / 87.0)


def plausible_extinction(ag: float | None, d_ly: float | None) -> float:
    """Gaia GSP-Phot A_G is badly overestimated for some very red giants (A_G 5-7 at 400 ly).
    Cap it at 0.5 mag + 2 mag/kpc, a generous local dust column."""
    if not ag:
        return 0.0
    return min(ag, 0.5 + 2.0 * (d_ly or 0.0) / LY_PER_PC / 1000.0)


def importance(row: dict) -> tuple[float, list[str]]:
    hab, why = habitability(row["type"], row["lc"], row["spec"])
    reach = reachability(row["d_ly"])
    beacon = max(0.0, min(1.0, (2.0 - row["m"]) / 3.0))  # 1 at m <= -1, 0 at m >= 2
    score = 0.55 * hab + 0.35 * reach + 1.0 * beacon
    reasons = [why]
    if row["d_ly"] < 20:
        reasons.append(f"granne på {row['d_ly']:.1f} ly")
    elif row["d_ly"] < 60:
        reasons.append(f"nåbar på {row['d_ly']:.0f} ly")
    elif row["d_ly"] > 300:
        reasons.append(f"avlägsen ({row['d_ly']:.0f} ly), mest ett landmärke")
    if beacon > 0.3:
        reasons.append("en av himlens klaraste: navigationsfyr och kulturell symbol")
    if row["planets"]:
        score += 1.5
        reasons.append(f"kända planeter: {row['planets']}")
    if row["koinon"]:
        score += 0.5
        reasons.append(f"redan i Koïnon som {row['koinon']}")
    return round(min(score, 10.0), 1), reasons


def load():
    db = sqlite3.connect(ROOT / "mac/Catalog/metadata.sqlite")
    cols = ("render_index", "common_name", "catalog_name", "x_ly", "y_ly", "z_ly", "absolute_magnitude",
            "spectral_class", "temperature_k", "luminosity_solar", "mass_solar", "constellation_name", "layer",
            "extinction_ag_mag", "distance_ly")
    rows = db.execute(f"select {','.join(cols)} from stars where absolute_magnitude is not null").fetchall()
    best = {}
    for ri, alias in db.execute("select render_index, alias from aliases where priority <= 20 order by priority"):
        best.setdefault(ri, alias)
    koinon = json.loads((ROOT / "mac/Catalog/koinon.json").read_text())["stars"]
    systems = json.loads((ROOT / "data/exoplanets/systems.json").read_text())["systems"]
    planets = {s["render_index"]: len(s["planets"]) for s in systems}
    links = {s["catalog_link"]["render_index"]: s["name"] for s in koinon if s.get("catalog_link")}
    return cols, rows, best, koinon, planets, links


def rank(observer, cols, rows, best, planets, links):
    pos = np.array([[r[3], r[4], r[5]] for r in rows])
    absm = np.array([r[6] + (r[13] or 0.0) - plausible_extinction(r[13], r[14]) for r in rows])
    d_ly = np.linalg.norm(pos - np.array(observer["position_ly"]), axis=1)
    mag = absm + 5 * np.log10(np.maximum(d_ly, 1e-6) / LY_PER_PC / 10)
    order = [i for i in np.argsort(mag) if d_ly[i] > 0.05][:TOP_N]
    out = []
    for n, i in enumerate(order, 1):
        r = dict(zip(cols, rows[i]))
        ri = r["render_index"]
        name = r["common_name"] or best.get(ri) or (r["catalog_name"] or "").replace("SIMBAD ", "")
        spec = r["spectral_class"] if r["spectral_class"] and len(r["spectral_class"]) > 1 else None
        letter = type_letter(r["spectral_class"], r["temperature_k"])
        lc = lum_class(spec, r["temperature_k"], float(absm[i]))
        row = {"rank": n, "name": name, "ri": ri, "d_ly": round(float(d_ly[i]), 1), "m": round(float(mag[i]), 2),
               "M": round(float(absm[i]), 2), "spec": spec or (letter if letter != "?" else None),
               "type": letter, "lc": lc, "teff": r["temperature_k"] and round(r["temperature_k"]),
               "lum": r["luminosity_solar"] and round(r["luminosity_solar"], 2 if r["luminosity_solar"] < 10 else 0),
               "d_sun": round(float(np.linalg.norm(pos[i])), 1), "con": r["constellation_name"] if observer["name"] == "Solen" else None,
               "planets": planets.get(ri, 0), "koinon": links.get(ri)}
        row["score"], row["why"] = importance(row)
        out.append(row)
    return out


def main():
    cols, rows, best, koinon, planets, links = load()
    worlds = [s for s in koinon if s.get("homeworld")]
    tmpl = TEMPLATE.read_text()
    summary = {}
    for w in worlds:
        ranked = rank(w, cols, rows, best, planets, links)
        meta = {k: w.get(k) for k in ("name", "spectral_class", "affiliation", "description", "position_ly", "distance_ly")}
        slug = re.sub(r"[^a-z0-9]+", "-", w["name"].lower().replace("'", "")).strip("-")
        data = json.dumps({"world": meta, "stars": ranked}, ensure_ascii=False)
        (CANVAS_DIR / f"sky-{slug}.canvas.tsx").write_text(tmpl.replace("/*__DATA__*/null", data))
        summary[w["name"]] = [s["name"] for s in sorted(ranked, key=lambda s: -s["score"])[:5]]
    json.dump(summary, sys.stdout, ensure_ascii=False, indent=1)


if __name__ == "__main__":
    main()
