#!/usr/bin/env python3
"""Spatial diagnostics of a v2 catalog: projection image and density profiles.

Projection: stars within +-SLAB pc of the plane through the Sun that contains the
Sun -> Tal'Ashan line (and the Galactic-ish 'up' of the ICRS z axis), log density,
written as a grayscale PNG (stdlib only). Profiles: stars per 1e6 pc^3 in a 45 deg
cone beyond Tal'Ashan by distance from Tal'Ashan, and in shells around the Sun.
Usage: catalog_density.py CATALOG.sqlite OUT.png [--label TEXT]
"""
from __future__ import annotations

import argparse
import math
import sqlite3
import struct
import zlib

import numpy as np

LY_PER_PC = 3.261563777
TAL_LY = np.array([452.19, -2691.21, -1901.73])


def load(path):
    rows = sqlite3.connect(path).execute("SELECT x_ly, y_ly, z_ly, layer FROM objects").fetchall()
    return np.array([r[:3] for r in rows], float) / LY_PER_PC, np.array([r[3] for r in rows])


def png(path, image):
    """Write an (h, w) uint8 array as an 8-bit grayscale PNG."""
    h, w = image.shape
    raw = b"".join(b"\x00" + image[y].tobytes() for y in range(h))

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 0, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


def projection(p, out, half=2400.0, slab=150.0, size=800, plane=None, centre=None):
    """plane: (u, v) orthonormal in-plane axes (pc frame); default = Sun-Tal'Ashan with ICRS z up."""
    tal = TAL_LY / LY_PER_PC
    if plane is None:
        u = tal / np.linalg.norm(tal)
        v = np.cross(u, (0, 0, 1.0))
        v /= np.linalg.norm(v)
    else:
        u, v = plane
    w = np.cross(u, v)
    o = np.zeros(3) if centre is None else centre
    a, b, c = (p - o) @ u, (p - o) @ v, (p - o) @ w
    keep = np.abs(c) < slab
    hist, _, _ = np.histogram2d(b[keep], a[keep], bins=size, range=[[-half, half], [-half, half]])
    img = np.log10(1 + hist) / max(np.log10(1 + hist).max(), 1e-9)
    img = (np.clip(img * 1.6, 0, 1) * 255).astype(np.uint8)[::-1]
    # Markers: homeworld hubs as small bright crosses.
    for hub in HUBS_LY.values():
        q = hub / LY_PER_PC - o
        cx = int((q @ u + half) / (2 * half) * size)
        cy = size - 1 - int((q @ v + half) / (2 * half) * size)
        if 0 <= cx < size and 0 <= cy < size:
            img[cy, max(cx - 6, 0):cx + 7] = 255
            img[max(cy - 6, 0):cy + 7, cx] = 255
    png(out, img)


HUBS_LY = {"sun": np.zeros(3), "niva": np.array([-68.59, -1091.80, -604.79]), "talashan": TAL_LY,
           "kargavagga": np.array([-7.92, -771.85, 282.51])}


def corridor_plane():
    """In-plane axes through Sun, Niva, Tal'Ashan: u along Sun->Niva, centre at the Sun-Tal'Ashan midpoint."""
    n, t = HUBS_LY["niva"] / LY_PER_PC, TAL_LY / LY_PER_PC
    u = n / np.linalg.norm(n)
    v = t - (t @ u) * u
    v /= np.linalg.norm(v)
    return (u, v), (n + t) / 4


def corridor_profiles(p, a_key, b_key, width_pc=150.0):
    """Density across (perpendicular, by capsule distance) and along a lane (inner 10-90 %)."""
    a, b = HUBS_LY[a_key] / LY_PER_PC, HUBS_LY[b_key] / LY_PER_PC
    ab = b - a
    length = np.linalg.norm(ab)
    f = np.clip(((p - a) @ ab) / length ** 2, 0, 1)
    d = np.linalg.norm(p - (a + f[:, None] * ab), axis=1)
    end = 400 / LY_PER_PC  # skip the hub bubbles/core: only the stretch > 400 ly from both hubs
    inner = (f * length > end) & ((1 - f) * length > end)
    print(f"lane {a_key}-{b_key} ({length * LY_PER_PC:.0f} ly): across (>400 ly from hubs), per 1e6 pc^3 by axis distance (ly)")
    seg = length - 2 * end
    for r in range(0, 400, 20):
        lo, hi = r / LY_PER_PC, (r + 20) / LY_PER_PC
        m = inner & (d >= lo) & (d < hi)
        print(f"  {r:4d}-{r + 20:<4d} {m.sum() / (math.pi * (hi ** 2 - lo ** 2) * seg / 1e6):9.2f}")
    print("  along, within 30 ly of the axis, per 1e6 pc^3 by fraction f")
    rad = 30 / LY_PER_PC
    for k in range(10):
        m = (f >= k / 10) & (f < (k + 1) / 10) & (d < rad)
        print(f"  {k / 10:.1f}-{(k + 1) / 10:.1f} {m.sum() / (math.pi * rad ** 2 * length / 10 / 1e6):9.2f}")


def radial(p, key, step=100, end=1800):
    c = HUBS_LY[key] / LY_PER_PC
    d = np.linalg.norm(p - c, axis=1)
    print(f"shells around {key}, per 1e6 pc^3")
    for a in range(0, end, step):
        m = (d >= a) & (d < a + step)
        print(f"  {a:5d}-{a + step:<5d} {m.sum() / (4 / 3 * math.pi * ((a + step) ** 3 - a ** 3) / 1e6):9.3f}")


def profiles(p, layers):
    tal = TAL_LY / LY_PER_PC
    u = tal / np.linalg.norm(tal)
    d = p - tal
    dt = np.linalg.norm(d, axis=1)
    cos = (d @ u) / np.maximum(dt, 1e-9)
    frac = (1 - math.cos(math.radians(45))) / 2
    print("cone 45 deg beyond Tal'Ashan, per 1e6 pc^3 by distance from Tal'Ashan (all | outer_luminous)")
    for a in range(100, 1300, 50):
        m = (dt >= a) & (dt < a + 50) & (cos > math.cos(math.radians(45)))
        vol = 4 / 3 * math.pi * ((a + 50) ** 3 - a ** 3) * frac / 1e6
        print(f"  {a:5d}-{a + 50:<5d} {m.sum() / vol:8.2f} | {np.sum(m & (layers == 'outer_luminous')) / vol:8.2f}")
    ds = np.linalg.norm(p, axis=1)
    print("shells around the Sun, per 1e6 pc^3")
    for a in range(500, 2200, 100):
        m = (ds >= a) & (ds < a + 100)
        print(f"  {a:5d}-{a + 100:<5d} {m.sum() / (4 / 3 * math.pi * ((a + 100) ** 3 - a ** 3) / 1e6):8.3f}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("catalog")
    parser.add_argument("png")
    parser.add_argument("--corridors", action="store_true",
                        help="Sun/Niva/Tal'Ashan plane (+-60 pc slab, 1200 pc half-width), lane and Niva profiles")
    parser.add_argument("--galactic", help="extra PNG: Galactic-plane slab (+-80 pc) centred between Sun and Niva")
    args = parser.parse_args()
    p, layers = load(args.catalog)
    if args.corridors:
        plane, centre = corridor_plane()
        projection(p, args.png, half=1200.0, slab=60.0, plane=plane, centre=centre)
        for lane in (("sun", "niva"), ("kargavagga", "niva"), ("talashan", "niva"), ("kargavagga", "sun")):
            corridor_profiles(p, *lane)
        radial(p, "niva")
    else:
        projection(p, args.png)
        profiles(p, layers)
    if args.galactic:
        # ICRS -> Galactic rows (Hipparcos): x to GC, y rotation, z NGP.
        g = np.array(((-0.0548755604162154, -0.8734370902348850, -0.4838350155487132),
                      (0.4941094278755837, -0.4448296299600112, 0.7469822444972189),
                      (-0.8676661490190047, -0.1980763734312015, 0.4559837761750669)))
        projection(p, args.galactic, half=1200.0, slab=80.0, plane=(g[0], g[1]),
                   centre=HUBS_LY["niva"] / LY_PER_PC / 2)
    print("layers", {k: int(v) for k, v in zip(*np.unique(layers, return_counts=True))}, "total", len(layers))


if __name__ == "__main__":
    main()
