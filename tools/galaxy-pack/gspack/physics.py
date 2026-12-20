"""Pack stars from Gaia rows or hand-written definitions: positions, colours, classes and rough physics."""
from __future__ import annotations

import math

LY_PER_PC = 3.261563777
SUN_ABS_G = 4.67
COLORS = {"O": "#9bb7ff", "B": "#aabfff", "A": "#cad7ff", "F": "#f8f7ff", "G": "#fff4d6", "K": "#ffd2a1",
          "M": "#ffad7a", "L": "#e8765a", "T": "#b85a6a", "Y": "#8a4a6a", "D": "#e8eeff"}
DEFAULT_COLOR = "#d7e7ff"


def _float(value):
    if value is None or value == "":
        return None
    number = float(value)
    return number if math.isfinite(number) else None


def temperature_from_bp_rp(bp_rp: float) -> float:
    """Ballesteros-style colour-temperature approximation (good enough for a colour hint)."""
    return 4600 * ((1 / (0.92 * bp_rp + 1.7)) + (1 / (0.92 * bp_rp + 0.62)))


def spectral_letter(temperature: float | None) -> str | None:
    if temperature is None:
        return None
    for limit, letter in ((30000, "O"), (10000, "B"), (7500, "A"), (6000, "F"), (5200, "G"), (3700, "K"),
                          (2400, "M"), (1300, "L"), (550, "T")):
        if temperature >= limit:
            return letter
    return "Y"


def color_for(spectral: str | None) -> str:
    return COLORS.get((spectral or "?").strip().upper()[:1], DEFAULT_COLOR)


def luminosity_from_absolute(absolute: float | None) -> float | None:
    return None if absolute is None else 10 ** ((SUN_ABS_G - absolute) / 2.5)


def mass_from_luminosity(luminosity: float | None) -> float | None:
    """Main-sequence mass-luminosity relation; None for extremes where it is meaningless."""
    if luminosity is None or not 1e-4 <= luminosity <= 1e5:
        return None
    return (luminosity / 0.23) ** (1 / 2.3) if luminosity < 0.033 else luminosity ** (1 / 3.5)


def cartesian(ra_deg: float, dec_deg: float, distance_ly: float) -> tuple[float, float, float]:
    ra, dec = math.radians(ra_deg), math.radians(dec_deg)
    return (distance_ly * math.cos(dec) * math.cos(ra), distance_ly * math.cos(dec) * math.sin(ra),
            distance_ly * math.sin(dec))


def _complete(star: dict) -> dict:
    """Fills spectral class, colour, absolute magnitude, luminosity and mass where missing."""
    distance_pc = star["distance_ly"] / LY_PER_PC
    if star.get("absolute_magnitude") is None and star.get("apparent_magnitude") is not None and distance_pc > 0:
        extinction = star.get("extinction_ag_mag") or 0
        star["absolute_magnitude"] = star["apparent_magnitude"] - extinction - 5 * math.log10(distance_pc / 10)
    if star.get("temperature_k") is None and star.get("bp_rp") is not None:
        star["temperature_k"] = temperature_from_bp_rp(star["bp_rp"])
    if not star.get("spectral_class"):
        letter = spectral_letter(star.get("temperature_k"))
        # White dwarfs: hot colour but far below the main sequence.
        absolute, bp_rp = star.get("absolute_magnitude"), star.get("bp_rp")
        if absolute is not None and bp_rp is not None and bp_rp < 0.8 and absolute > 10 + 2.5 * bp_rp:
            letter = "D"
        star["spectral_class"] = letter
    if not star.get("color_hex"):
        star["color_hex"] = color_for(star.get("spectral_class"))
    if star.get("luminosity_solar") is None:
        star["luminosity_solar"] = luminosity_from_absolute(star.get("absolute_magnitude"))
    if star.get("mass_solar") is None and (star.get("spectral_class") or "")[:1] not in ("D", "L", "T", "Y"):
        star["mass_solar"] = mass_from_luminosity(star.get("luminosity_solar"))
    return star


def sun_star() -> dict:
    """The Sun as a pack star, with the base catalogue's id `sun` so it merges with (and annotates) that star.
    Gaia cannot observe the Sun, so every pack whose selection covers it (within 100 pc, naked eye, the Milky Way
    sample …) adds this row explicitly."""
    return {
        "id": "sun", "name": "Solen", "catalog_name": "Sol",
        "x_ly": 0.0, "y_ly": 0.0, "z_ly": 0.0, "distance_ly": 0.0, "ra_deg": None, "dec_deg": None,
        "parallax_mas": None, "parallax_error_mas": None, "apparent_magnitude": -26.74, "absolute_magnitude": 4.83,
        "bp_rp": 0.82, "temperature_k": 5772.0, "spectral_class": "G2V", "color_hex": "#fff4d6",
        "mass_solar": 1.0, "luminosity_solar": 1.0, "extinction_ag_mag": None, "distance_reliable": 1,
        "source": "solar_reference", "notes": "IAU 2015 nominal solar values.",
    }


SUN_ALIASES = [("Sol", 0), ("Sun", 0)]


def star_from_gaia(row: dict, min_snr: float = 5) -> dict | None:
    """A pack star from a Gaia DR4 gaia_source row (CSV strings or numbers); None without usable parallax."""
    parallax, error = _float(row.get("parallax")), _float(row.get("parallax_error"))
    ra, dec = _float(row.get("ra")), _float(row.get("dec"))
    if parallax is None or parallax <= 0 or ra is None or dec is None:
        return None
    snr = parallax / error if error else None
    distance_ly = 1000 / parallax * LY_PER_PC
    x, y, z = cartesian(ra, dec, distance_ly)
    source_id = str(row["source_id"]).strip()
    teff = _float(row.get("teff"))
    return _complete({
        "id": f"gaia-dr4-{source_id}",  # the app derives "Gaia DR4 <id>" from the id
        "x_ly": x, "y_ly": y, "z_ly": z, "distance_ly": distance_ly, "ra_deg": ra, "dec_deg": dec,
        "parallax_mas": parallax, "parallax_error_mas": error,
        "apparent_magnitude": _float(row.get("phot_g_mean_mag")), "bp_rp": _float(row.get("bp_rp")),
        "temperature_k": teff if teff and teff > 0 else None, "extinction_ag_mag": _float(row.get("ag")),
        "distance_reliable": int(snr is not None and snr >= min_snr), "source": "gaia_dr4",
    })


def star_from_custom(entry: dict, pack_id: str) -> dict:
    """A star from a hand-written definition (JSON/CSV). Position is either x/y/z (ly, ICRS equatorial) or
    ra/dec plus distance_ly or distance_pc. Magnitude: apparent_magnitude, or absolute_magnitude to derive it."""
    def number(*keys):
        for key in keys:
            if entry.get(key) not in (None, ""):
                return float(entry[key])
        return None

    local = str(entry.get("id") or entry.get("name") or "").strip()
    if not local:
        raise ValueError("every star needs an id or a name")
    gaia = str(entry.get("gaia_dr4_id") or "").strip()
    # catalog_id names a star of the app's catalogue (e.g. "sun"), so the pack's fields land on that star.
    catalog_id = str(entry.get("catalog_id") or "").strip()
    star_id = catalog_id or (f"gaia-dr4-{gaia}" if gaia else (local if ":" in local else f"{pack_id}:{local}"))
    distance = number("distance_ly")
    if distance is None and number("distance_pc") is not None:
        distance = number("distance_pc") * LY_PER_PC
    x, y, z = number("x_ly", "x"), number("y_ly", "y"), number("z_ly", "z")
    ra, dec = number("ra_deg", "ra"), number("dec_deg", "dec")
    if x is not None and y is not None and z is not None:
        distance = math.sqrt(x * x + y * y + z * z)
        if ra is None and distance > 0:
            ra = math.degrees(math.atan2(y, x)) % 360
            dec = math.degrees(math.asin(max(-1, min(1, z / distance))))
    elif ra is not None and dec is not None and distance is not None:
        x, y, z = cartesian(ra, dec, distance)
    else:
        raise ValueError(f"star {local}: give x/y/z in light years, or ra/dec with distance_ly or distance_pc")
    apparent, absolute = number("apparent_magnitude", "mag"), number("absolute_magnitude", "abs_mag")
    if apparent is None and absolute is not None and distance > 0:
        apparent = absolute + 5 * math.log10(distance / LY_PER_PC / 10)
    return _complete({
        "id": star_id, "name": entry.get("name") or None, "catalog_name": entry.get("catalog_name") or (None if gaia else local),
        "x_ly": x, "y_ly": y, "z_ly": z, "distance_ly": distance, "ra_deg": ra, "dec_deg": dec,
        "apparent_magnitude": apparent, "absolute_magnitude": absolute,
        "bp_rp": number("bp_rp"), "temperature_k": number("temperature_k", "teff"),
        "spectral_class": entry.get("spectral_class") or None, "color_hex": entry.get("color_hex") or None,
        "mass_solar": number("mass_solar"), "luminosity_solar": number("luminosity_solar"),
        "distance_reliable": int(entry.get("distance_reliable", 1) not in (0, "0", False, "false")),
        "source": entry.get("source") or "custom", "notes": entry.get("notes") or None,
        # Optional world-building fields (see WORLD_COLUMNS); a real catalogue star is tagged through its id.
        "affiliation": entry.get("affiliation") or None, "colony_class": entry.get("colony_class") or None,
        "homeworld": 1 if entry.get("homeworld") in (1, "1", True, "true") else None,
        "description": entry.get("description") or None,
    })
