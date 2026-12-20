"""Galaxy Simulator star catalogue packs (.gspack): one SQLite file with pack info, stars and aliases.

See docs/gspack-format.md. `PackWriter` writes a pack; `star_from_gaia` and `star_from_custom` turn source
rows into pack stars with positions, colours and derived physics.
"""
from .format import FORMAT, FORMAT_VERSION, NEBULA_TYPES, PackWriter, read_info, verify  # noqa: F401
from .physics import SUN_ALIASES, star_from_custom, star_from_gaia, sun_star  # noqa: F401
