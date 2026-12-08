#!/usr/bin/env python3
"""Star map data for the sky of Rilani (planet of Niva), written into a canvas.

Rilani frame (agreed worldbuilding, galactic coordinates l, b):
  north celestial pole  l = 120 deg, b = +55 deg
  orbit (ecliptic) pole l = 120 deg, b = +57.5 deg
  RA = 0 at l = 210 deg, b = 0 deg (node of galactic plane and Rilani equator), RA grows the usual way.
Apparent magnitudes from Niva: m = M_G + 5 log10(d_pc / 10), Gaia A_G capped as in homeworld_sky_ranking.
The Milky Way is a line-of-sight integral of a simple disk + bulge model with a dust layer, seen from Niva.
"""
from __future__ import annotations

import base64
import json
import math
import sqlite3
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parent.parent
CANVAS = Path.home() / ".cursor/projects/Users-henrik-dev-Galaxy-simulator/canvases/rilani-star-map.canvas.tsx"
TEMPLATE = ROOT / "scripts/templates/rilani_star_map.canvas.tsx.tmpl"
LY_PER_PC = 3.261563777
MAG_LIMIT = 6.5
# ICRS -> Galactic rotation matrix (Hipparcos convention).
ICRS_TO_GAL = np.array([[-0.0548755604, -0.8734370902, -0.4838350155],
                        [0.4941094279, -0.4448296300, 0.7469822445],
                        [-0.8676661490, -0.1980763734, 0.4559837762]])
SUN_GC_PC = 8178.0
SUN_Z_PC = 20.8


def gal_vec(l_deg: float, b_deg: float) -> np.ndarray:
    l, b = math.radians(l_deg), math.radians(b_deg)
    return np.array([math.cos(b) * math.cos(l), math.cos(b) * math.sin(l), math.sin(b)])


POLE = gal_vec(120.0, 55.0)
ORBIT_POLE = gal_vec(120.0, 57.5)
X0 = gal_vec(210.0, 0.0)
Y0 = np.cross(POLE, X0)
GAL_TO_RIL = np.vstack([X0, Y0, POLE])  # rows: equatorial basis in galactic coordinates


def radec(vec_gal: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
    """Rilani RA/Dec (deg) of galactic direction vectors (N x 3)."""
    u = vec_gal @ GAL_TO_RIL.T
    u = u / np.linalg.norm(u, axis=-1, keepdims=True)
    return np.degrees(np.arctan2(u[..., 1], u[..., 0])) % 360, np.degrees(np.arcsin(np.clip(u[..., 2], -1, 1)))


def plausible_extinction(ag: np.ndarray, d_sun_ly: np.ndarray) -> np.ndarray:
    return np.minimum(ag, 0.5 + 2.0 * d_sun_ly / LY_PER_PC / 1000.0)


def load_niva():
    koinon = json.loads((ROOT / "mac/Catalog/koinon.json").read_text())["stars"]
    niva = next(s for s in koinon if s["name"] == "Niva")
    return koinon, np.array(niva["position_ly"])


def real_stars(niva_ly: np.ndarray):
    db = sqlite3.connect(ROOT / "mac/Catalog/metadata.sqlite")
    rows = db.execute("select render_index, common_name, x_ly, y_ly, z_ly, absolute_magnitude, extinction_ag_mag,"
                      " temperature_k, bp_rp, spectral_class from stars where absolute_magnitude is not null").fetchall()
    names = {}
    for ri, alias in db.execute("select render_index, alias from aliases where priority <= 20 order by priority"):
        names.setdefault(ri, alias)
    pos = np.array([r[2:5] for r in rows], dtype=float)
    ag = np.array([r[6] or 0.0 for r in rows])
    absm = np.array([r[5] for r in rows]) + ag - plausible_extinction(ag, np.linalg.norm(pos, axis=1))
    rel = pos - niva_ly
    d = np.linalg.norm(rel, axis=1)
    mag = absm + 5 * np.log10(np.maximum(d, 1e-6) / LY_PER_PC / 10)
    keep = np.where((mag <= MAG_LIMIT) & (d > 0.05))[0]
    keep = keep[np.argsort(mag[keep])]
    gal = (ICRS_TO_GAL @ rel[keep].T).T
    ra, dec = radec(gal)
    stars = []
    for j, i in enumerate(keep):
        r = rows[i]
        teff = r[7] or bp_rp_teff(r[8]) or 5800
        name = r[1] or (names.get(r[0]) if mag[i] < 3.5 else None)
        stars.append((int(r[0]), round(float(ra[j]), 3), round(float(dec[j]), 3), round(float(mag[i]), 2),
                      int(round(teff, -1)), round(float(d[i]), 1), name, r[9] if r[9] and len(r[9]) > 1 else None))
    return stars


def bp_rp_teff(bp_rp):
    if bp_rp is None:
        return None
    return float(np.clip(4600 * (1 / (0.92 * bp_rp + 1.7 + 0.62) + 1 / (0.92 * bp_rp + 0.62)), 2500, 40000))


def koinon_stars(koinon, niva_ly):
    out = []
    for s in koinon:
        if s["name"] == "Niva":
            continue
        rel = np.array(s["position_ly"]) - niva_ly
        d = float(np.linalg.norm(rel))
        m = s["abs_mag_v"] + 5 * math.log10(d / LY_PER_PC / 10)
        ra, dec = radec((ICRS_TO_GAL @ rel)[None, :])
        out.append((s["name"], round(float(ra[0]), 3), round(float(dec[0]), 3), round(m, 2), int(s["teff_k"]),
                    round(d, 1), bool(s.get("homeworld")), s.get("spectral_class")))
    return out


def milky_way(niva_ly: np.ndarray, nra: int = 180, ndec: int = 90) -> str:
    """Surface brightness of a disk + bulge model with dust, on an RA/Dec grid, as base64 bytes (0-255)."""
    niva_gal_pc = ICRS_TO_GAL @ niva_ly / LY_PER_PC
    obs = np.array([-SUN_GC_PC + niva_gal_pc[0], niva_gal_pc[1], SUN_Z_PC + niva_gal_pc[2]])
    ra = (np.arange(nra) + 0.5) * 360 / nra
    dec = (np.arange(ndec) + 0.5) * 180 / ndec - 90
    RA, DEC = np.meshgrid(np.radians(ra), np.radians(dec))
    u_ril = np.stack([np.cos(DEC) * np.cos(RA), np.cos(DEC) * np.sin(RA), np.sin(DEC)], axis=-1)
    u_gal = u_ril @ GAL_TO_RIL  # back to galactic directions
    steps = np.concatenate([np.linspace(5, 2000, 120), np.linspace(2050, 25000, 220)])
    ds = np.diff(np.concatenate([[0.0], steps]))
    light = np.zeros(RA.shape)
    tau = np.zeros(RA.shape)
    for s, w in zip(steps, ds):
        p = obs + u_gal * s
        R = np.hypot(p[..., 0], p[..., 1])
        z = p[..., 2]
        disk = np.exp(-R / 2600) * (np.exp(-np.abs(z) / 300) + 0.12 * np.exp(-np.abs(z) / 900))
        rb = np.sqrt(R ** 2 + (z / 0.5) ** 2)
        bulge = 1.8 * np.exp(-(rb / 700) ** 1.6)
        dust = np.exp(-R / 3200) * np.exp(-np.abs(z) / 100) * (R < 16000)
        light += (disk + bulge) * np.exp(-tau) * w
        tau += 2.3e-3 * dust * w * 1.0
    img = np.log1p(light / np.percentile(light, 50))
    img = (img - img.min()) / (np.percentile(img, 99.7) - img.min())
    data = (np.clip(img, 0, 1) * 255).astype(np.uint8)
    return base64.b64encode(data.tobytes()).decode()


def main():
    koinon, niva = load_niva()
    stars = real_stars(niva)
    kstars = koinon_stars(koinon, niva)
    mw = milky_way(niva)
    gc_ra, gc_dec = radec((np.array([SUN_GC_PC, 0, -SUN_Z_PC]) - ICRS_TO_GAL @ niva / LY_PER_PC)[None, :])
    payload = {
        "stars": stars, "koinon": kstars, "mw": {"nra": 180, "ndec": 90, "b64": mw},
        "gc": [round(float(gc_ra[0]), 2), round(float(gc_dec[0]), 2)],
        "eclipticPole": [round(float(x), 3) for x in np.concatenate(radec(ORBIT_POLE[None, :]))],
        "galPole": [round(float(x), 3) for x in np.concatenate(radec(gal_vec(0, 90)[None, :]))],
        "magLimit": MAG_LIMIT,
    }
    text = json.dumps(payload, ensure_ascii=False, separators=(",", ":"))
    CANVAS.write_text(TEMPLATE.read_text().replace("/*__DATA__*/null", text))
    print(len(stars), "stars,", len(kstars), "Koinon,", f"{len(text) / 1e6:.2f} MB", "GC", payload["gc"])


if __name__ == "__main__":
    main()
