#!/usr/bin/env python3
"""Koinon trade corridors: diffuse lanes of extra stars between homeworld hubs (docs section 17).

Data-driven: add or adjust a lane in LANES (hub keys of homeworlds.OBSERVERS, width factor).
A star near a lane is selected with a soft cross profile, no flat core and no hard edge:
  u = perpendicular (capsule) distance to the lane segment / local width w(f),
  w(f) = SIGMA_LY * factor * (1 + sum_k a_k sin(2 pi n_k f + phase_k)) with f in [0, 1] along the lane,
  s = 1 - exp(-u^2 / 2)  (gaussian-like: 0 on the axis, -> 1 far out),
  keep when M_G0 <= FAINT + (EDGE - FAINT) * s  AND  hash(source_id) >= s^2 (ragged edge),
  S/N >= SNR_AXIS + (SNR_EDGE - SNR_AXIS) * s. At s -> 1 this is the outer field rule.
"""
from __future__ import annotations

import math

# (hub a, hub b, width factor). Karga Vagga - Sun is younger and narrower.
LANES = (
    ("sun", "niva", 1.0),
    ("kargavagga", "niva", 1.0),
    ("talashan", "niva", 1.0),
    ("kargavagga", "sun", 0.5),
)
SIGMA_LY = 60.0  # gaussian width of a full lane (s = 0.5 at 1.18 sigma, ~0.99 at 3 sigma)
REACH_SIGMA = 3.0  # beyond this many local widths the lane adds nothing (s = 0.989 there)
FAINT_LIMIT = 16.0
EDGE_LIMIT = 0.5
SNR_AXIS = 5.0
SNR_EDGE = 10.0
# Width modulation along the lane: (amplitude, cycles per lane); phases come from the lane name.
WAVES = ((0.20, 1.0), (0.12, 2.3), (0.06, 4.1))


def lane_key(lane) -> str:
    return f"{lane[0]}-{lane[1]}"


def _phase(key: str, k: int) -> float:
    h = 2166136261
    for ch in f"{key}/{k}":
        h = ((h ^ ord(ch)) * 16777619) & 0xFFFFFFFF
    return h / 2 ** 32 * 2 * math.pi


def width(lane, f: float) -> float:
    """Local gaussian width (ly) at fraction f along the lane (clamped to [0, 1])."""
    f = min(max(f, 0.0), 1.0)
    key = lane_key(lane)
    wave = sum(a * math.sin(2 * math.pi * n * f + _phase(key, k)) for k, (a, n) in enumerate(WAVES))
    return SIGMA_LY * lane[2] * (1 + wave)


def segment_distance(p, a, b):
    """(perpendicular capsule distance, fraction f along a->b clamped to [0, 1])."""
    ab = [bi - ai for ai, bi in zip(a, b)]
    length2 = sum(v * v for v in ab)
    f = 0.0 if length2 == 0 else sum((pi - ai) * v for pi, ai, v in zip(p, a, ab)) / length2
    f = min(max(f, 0.0), 1.0)
    closest = [ai + f * v for ai, v in zip(a, ab)]
    return math.dist(p, closest), f


def lane_fraction(p, lanes, positions):
    """Smallest s over all lanes (0 = on an axis), with its lane key; (None, None) when out of reach."""
    best, best_key = None, None
    for lane in lanes:
        d, f = segment_distance(p, positions[lane[0]], positions[lane[1]])
        w = width(lane, f)
        if d > REACH_SIGMA * w:
            continue
        u = d / w
        s = 1 - math.exp(-u * u / 2)
        if best is None or s < best:
            best, best_key = s, lane_key(lane)
    return best, best_key


def limits(s: float):
    """(M_G0 limit, minimum S/N) at cross-profile value s."""
    return FAINT_LIMIT + (EDGE_LIMIT - FAINT_LIMIT) * s, SNR_AXIS + (SNR_EDGE - SNR_AXIS) * s


def keeps(source_id, abs_mag, snr, s) -> bool:
    """Exact corridor rule for one star at cross-profile value s (see module docstring)."""
    import build_catalog_v2_full as full
    if s is None or abs_mag is None or snr is None:
        return False
    mag_limit, snr_min = limits(s)
    return abs_mag <= mag_limit and snr >= snr_min and full.keep_hash(source_id) >= s * s
