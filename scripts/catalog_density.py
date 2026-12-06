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


def projection(p, out, half=2400.0, slab=150.0, size=800):
    tal = TAL_LY / LY_PER_PC
    u = tal / np.linalg.norm(tal)
    v = np.cross(u, (0, 0, 1.0))
    v /= np.linalg.norm(v)
    w = np.cross(u, v)
    a, b, c = p @ u, p @ v, p @ w
    keep = np.abs(c) < slab
    hist, _, _ = np.histogram2d(b[keep], a[keep], bins=size, range=[[-half, half], [-half, half]])
    img = np.log10(1 + hist) / max(np.log10(1 + hist).max(), 1e-9)
    img = (np.clip(img * 1.6, 0, 1) * 255).astype(np.uint8)[::-1]
    # Markers: Sun (centre) and Tal'Ashan as small bright crosses.
    for x_pc in (0.0, float(np.linalg.norm(tal))):
        cx = int((x_pc + half) / (2 * half) * size)
        cy = size // 2
        img[cy, max(cx - 6, 0):cx + 7] = 255
        img[max(cy - 6, 0):cy + 7, cx] = 255
    png(out, img)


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
    args = parser.parse_args()
    p, layers = load(args.catalog)
    projection(p, args.png)
    profiles(p, layers)
    print("layers", {k: int(v) for k, v in zip(*np.unique(layers, return_counts=True))}, "total", len(layers))


if __name__ == "__main__":
    main()
