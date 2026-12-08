# Catalog architecture: Gaia DR4 + GCNS + curated identities

Status: design accepted for proof of concept (2026-12-05). Replaces the raw
Gaia DR3 inversion pipeline (`fetch_gaia_dr3.py`) once the probe is validated.
The active app catalog (`mac/Catalog/`, `data/stars.sqlite`) is not touched
until a staged catalog passes all gates below.

## 1. Source responsibilities

| Source | Responsible for | Not used for |
|---|---|---|
| Gaia DR4 `gaia_source` (epoch J2017.5) | Primary identity (`source_id`), position, parallax, photometry, quality flags | Distance when parallax S/N is low |
| DR4 NSS tables (`nss_acceleration_astro`, `nss_two_body_orbit`, `nss_multiple_orbits`) | Astrometry of binaries; `gaia_source` leaves these fields **empty** (`astrometry_origin = nss_*`) | — |
| DR4 `nearest_stars_dynamics` (≤10 pc, 359 sources) | Best distance for nearest stars; HIP, SIMBAD, common-name and system/multiplicity links | Sources outside 10 pc |
| DR4 `bright_source_astrometry` (49 of 51 brightest) | Positions; parallax only where solved and S/N ≥ 10 | Identity (it has no HIP/HD IDs) |
| GCNS (EDR3, ≤100 pc) | Bayesian distance percentiles (`dist_16/50/84`), spurious-solution probability | Positions/photometry (DR4 is newer) |
| DR4 `dr3_neighbourhood` | DR3→DR4 identity bridge when `source_id` changed | Bridge when several probable matches exist |
| WGSN reference + SIMBAD supplements + reviews (`data/*.json`) | Proper names, Bayer/HIP/HD aliases, component disambiguation, literature distances for stars Gaia cannot measure | Positions when DR4 has them |

## 2. Identity rules (DR3/EDR3 → DR4)

Applied in order; the first match wins and the rule name is stored.

1. `same_source_id`: the DR3 id exists in DR4 `gaia_source`.
2. `unique_probable_neighbour`: exactly one `dr3_neighbourhood` row with `probable_match = true`.
3. Otherwise: **unresolved**, recorded for review. Never resolved by position alone.

Named stars still require a strong alias (`Gaia DR3/DR4`, `HIP`, `HD`, `GJ`,
`* <Bayer>`) as in `add_simbad_supplements.py`. Reviewed component decisions
(`named_star_component_reviews.json`) are authoritative and never merge objects.

Probe evidence (GCNS ≤10 pc, 310 stars): 268 rule 1 with probable neighbour,
31 rule 1 without neighbourhood row (all NSS binaries), 11 rule 2, **0 unresolved**.

## 3. Distance policy

Priority order, first applicable wins:

1. `dr4_nearest_dynamics`: `distance_pc ± distance_pc_error` from the
   model (`lin`/`acc`/`jrk`) with the lowest reduced `chi2`.
2. `dr4_parallax` / `dr4_nss_parallax`: inversion when parallax S/N ≥ 10.
3. `gcns_posterior`: `dist_50` (bounds `dist_16`/`dist_84`) when DR4 S/N < 10.
4. `dr4_parallax_low_snr`: inversion with S/N 5–10, flagged unreliable.
5. `literature`: curated SIMBAD/Hipparcos distance for bright stars without a
   usable DR4 parallax (Sirius, Arcturus, Rigel, Betelgeuse, Antares ...).
6. No distance → not rendered.

Each object stores `distance_pc`, `distance_lo_pc`, `distance_hi_pc`,
`distance_method` and `distance_quality` (`high`/`medium`/`low`).

**Parallax bias (applied from 2026-12-06).** Sources: DR4 datamodel
(`gaia_source.tentative_parallax_bias`: "to be subtracted from parallax to get
the corrected parallax"), ESA COSMOS "Gaia DR4 parallax bias correction"
("corrected parallax = parallax - tentative_parallax_bias (note the minus
sign!)", Lindegren et al. 2026, recipe A48_CY31, code
github.com/esa/gaia-dr4-parallax-bias-correction), and the DR4 known-issues
page. Rules:

- `parallax_used = parallax - tentative_parallax_bias` for `gaia_source`, NSS
  and resolved-pair parallaxes; the bias is taken from the source's
  `gaia_source` row (bias is typically −0.03 … −0.07 mas, so distances shrink
  slightly). Raw parallax, bias and used parallax are stored separately
  (`parallax_raw_mas`, `parallax_bias_mas`, `parallax_used_mas`) with
  `bias_correction` = `lindegren2026_subtracted`.
- `nearest_stars_dynamics.parallax` is documented as "Bias-corrected
  parallax" (verified: ≈ `gaia_source.parallax − bias`), so it is **not**
  corrected again (`already_in_nearest_stars_dynamics`).
- No bias available (sources only in NSS/pair lookups without a `gaia_source`
  row) → raw parallax, `none_bias_missing`.
- Documented restrictions: the only known issue concerns QSO/galaxy subsets
  (systematically negative corrected parallaxes); not relevant at ≤100 pc. The
  recipe clamps magnitude (knots G 11–21) and colour to its calibrated range
  rather than excluding sources; the bias is labelled "tentative" and its formal
  error excludes modelling errors. No solution type is excluded by the docs.
- GCNS posteriors are DR3/EDR3-based and are left unchanged.

## 4. Quality gates for `gaia_source` rows

Include: `unreliable_astrometry = false`, or `astrometry_origin` is an NSS
solution with a resolved NSS parallax, or the source has a
`nearest_stars_dynamics` solution (that dedicated fit overrides the flag;
e.g. Sirius B and GJ 22 A are flagged unreliable in `gaia_source`). Flag (`distance_quality = medium`):
RUWE ≥ 1.4. In probe data `unreliable_astrometry = true` removes ~99.9% of the
raw `parallax ≥ 100 mas` rows (217,517 → ~240), which are almost all spurious.

## 5. Staged schema (`builds/CatalogV2/<run>/catalog.sqlite`)

- `objects`: one row per rendered object; `object_id` = `gaia-dr4-<id>` or
  `lit-<simbad_oid>`; ids as TEXT; ICRS position at `epoch`; distance fields;
  photometry; `astrometry_origin`, `ruwe`.
- `identifiers(object_id, scheme, value, source)`: `gaia_dr4`, `gaia_dr3`,
  `hip`, `simbad`, `common_name`, `wgsn_name`, `bayer`.
- `crossmatch(dr3_id, dr4_id, rule, evidence_json)`: includes unresolved rows.
- `provenance(name, query, rows, sha256, retrieved_at)`.

The existing Mac export reads `stars`; a thin adapter view maps `objects` onto
the current columns, so the renderer and binary format stay unchanged in v2.

## 6. Scale and download strategy

The ESA TAP service currently aborts synchronous and asynchronous jobs at 60 s
and returns frequent HTTP 503s. Joins of `gaia_source` with
`dr3_neighbourhood` time out even for 300 rows. Rules:

- Never join large tables server-side; fetch id lists, then `IN (...)` lookups.
- Partition range scans by `source_id` (HEALPix-ordered) and split dense
  Galactic-plane partitions recursively until each job finishes in < 60 s.
- Every partition is a resumable, hashed file; a run is complete only when all
  partitions report `QUERY_STATUS=OK`.
- Inside 100 pc (DR4 S/N ≥ 10, parallax ≥ 10 mas): ~1.86 M rows before the
  reliability filter; ~0.28 M after `unreliable_astrometry = false`, close to
  GCNS's 331k. Beyond 100 pc, use the same partitioned scan, sorted by parallax.
- Consider ESA bulk CSV files on `cdn.gea.esac.esa.int` once DR4 listings are
  published there (not listable as of 2026-12-05).

## 8. Proof-of-concept result (≤10 pc, 2026-12-05)

`python3 scripts/build_catalog_v2_probe.py` → `builds/CatalogV2/probe/`:
355 objects; 351 with `dr4_nearest_dynamics` distances, 4 from DR4 parallax;
GCNS crossmatch 299 same id + 11 unique neighbour, 0 unresolved; 6 rejected as
unreliable without a dynamics solution. Spot checks: Proxima 4.246 ly,
Sirius B 8.568 ly. Missing: Sirius A, α Cen A/B, Procyon etc. are absent from
DR4 `gaia_source` (too bright) and stay curated literature objects (rule 5).
Coverage: all `source_id` partitions completed on 2026-12-06 after recursive
splitting (last dense partition yielded SCR J0740-4257, already present).
With names (section 9) the probe has 362 objects incl. 7 literature objects.

## 9. Name identity rule (adopted 2026-12-06)

Evidence: `builds/NamesProbe/report.md` (668 WGSN names; SIMBAD lacks every
name adopted after 2025-11-13; names exist as both `NAME x` and `NAME-IAU x`).

1. **Name authority** = exopla modern IAU table (WGSN), versioned by sha256.
   Rochester `IAU-CSN.txt` (frozen 2022) only for component/HD hints.
2. **Identity key** = HIP/HR (+ WGSN component). All keys must resolve to one
   SIMBAD object (or an explicit system/component pair). Never match by position.
3. **Gaia DR3 id** comes from SIMBAD via the designation; `NAME`/`NAME-IAU` is
   only a cross-check. A system-level object whose DR3 ids sit on components →
   take the WGSN component, otherwise review.
4. **DR4** only via same `source_id` or exactly one `probable_match`; otherwise
   review. Too-bright stars keep Hipparcos/reviewed supplement astrometry
   (`lit-<simbad_oid>` objects).
5. Name missing in SIMBAD but keys agree → link with status
   `name_not_in_simbad` (recheck on every refresh).
6. Disagreements (Anunitu, Zibbatu, the 28 component ambiguities, Siwarha,
   component-only Gaia ids, DR4 without probable match) → review queue
   `data/named_star_identity_review_queue.json`. No link without
   `status: approved` and a `decision {simbad_oid, gaia_dr3?, gaia_dr4?}`.
7. **Refresh** = diff per NEC+ id using a fingerprint of the WGSN fields; only
   new/changed entries re-run; a changed existing link becomes `review_required`
   (`wgsn_entry_changed`), and a stored decision is kept only while the
   fingerprint and reason are unchanged.

Implementation: `scripts/link_star_names.py` → `builds/CatalogV2/names/name_links.json`;
`build_catalog_v2_probe.py` attaches names via DR4 id or SIMBAD oid.

Result (2026-12-06): 424 `linked`, 75 `linked_no_gaia`, 122
`name_not_in_simbad`, 45 `linked_reviewed` and 2 `review_deferred`. The 47
originally queued entries (28 component ambiguity, 8 component-only Gaia id,
4 DR4 without row/probable match, 2 WGSN table errors, 2 keys disagree,
2 name on related object, 1 no SIMBAD object) were decided in
`data/named_star_identity_reviews.json`; Siwarha (no own SIMBAD object) and
Beehive Proplyd (not a star) remain deferred. 10 pc probe:
20 named objects, e.g. Proxima Centauri (DR4), Barnard's Star (DR4 via
neighbour), Ran, Sirius/Procyon/Altair/Rigil Kentaurus/Toliman as literature
objects.

## 7. Open questions

1. ~~Bias sign/applicability~~ — decided 2026-12-06, see section 3.
2. ~~Resolved pairs~~ — decided 2026-12-06: both components rendered
   separately, linked in `pairs`, see section 10.
3. How to identify `bright_source_astrometry` rows with WGSN stars without
   positional snapping (candidate: SIMBAD lookup by DR4 designation once
   SIMBAD ingests DR4).

## 10. ≤100 pc staging build (2026-12-06)

Fetch: `scripts/fetch_dr4_stage.py` → `builds/DR4Stage100/<dataset>/` with a
manifest (rows, sha256, query) per `source_id` partition; failed or timed-out
partitions are split recursively; reruns skip finished partitions. Datasets:
`gaia` (`parallax ≥ 9.9`, `unreliable_astrometry = false`), `nss_acc`,
`nss_orb`, `nss_mult`, `pairs` (`nss_resolved_pair`), `gcns`; plus id lookups
(`gaia_by_id` for NSS/pair ids missing from `gaia`, `neighbourhood` for GCNS
DR3 ids without the same DR4 id). No server-side joins.

Build: `scripts/build_catalog_v2_stage.py` → `builds/CatalogV2/stage100/`.
Astrometry per source: `nearest_stars_dynamics` → NSS table named by
`astrometry_origin` → reliable `gaia_source` → other NSS (orbit before
acceleration) → `nss_resolved_pair` component astrometry (S/N ≥ 10 only;
secondary = primary + `ra_diff`/`dec_diff` in plain degrees, verified against
`gaia_source`). Resolved pairs are never merged: each component is its own
object and the pair is a row in `pairs(primary_id, secondary_id, …)`.
A GCNS DR3 source that maps to an already-claimed DR4 source is dropped from
the crossmatch rather than merged. Names reuse section 9 and consume approved
decisions through `name_links.json`.

Result (2026-12-06, all partitions complete): **325,551 objects**.
Distance methods: 288,428 `dr4_parallax`, 23,258 `dr4_nss_parallax`, 7,423
`dr4_pair_parallax`, 359 `dr4_nearest_dynamics`, 6,042 `dr4_parallax_low_snr`,
15 `gcns_posterior`, 5 NSS low S/N, 21 literature. Quality 271,519 high /
47,964 medium / 6,047 low. Bias: 318,747 corrected, 359 already corrected
(dynamics), 6,424 without bias (6,046 SEAPipe `gaia_source_environment`,
flagged medium; 372 pair-only secondaries; 5 NSS multiple-orbit sources).
Rejected: 52,041 pair-only components with S/N < 10, 6,729 without usable
distance, 7,099 beyond 100 pc after correction (e.g. Tonatiuh at 100.06 pc).
Crossmatch GCNS→DR4: 292,151 same id, 38,161 unique neighbour, 1,000
unresolved, 10 dropped as duplicate DR4 targets. Pairs: 53,379, of which
20,816 have both components rendered. Duplicates: 0 DR4 ids, 0 WGSN names;
4 near-coincident (< 120 mas, < 1 % distance) pairs reported, not removed.
Names: 338 named objects (21 literature); 228 DR4-linked names lie beyond
100 pc. File: 265 MB SQLite (≈815 B/object incl. indexes and identifiers);
the current Mac binary format (~48 B/star) would give ≈16 MB.

## 11. Outer luminous layer and Mac export (2026-12-06)

Decision: the 100 pc core keeps every detected star (layer `core_100pc`,
selection `volume_100pc_all_detected`). Beyond it, a sparse layer
`outer_luminous` adds intrinsically bright stars with reliable distances,
selected by absolute, not apparent, magnitude. Target total ≈ 0.5 M.

Selection (`scripts/fetch_dr4_outer.py` → `builds/DR4Outer/`,
`scripts/build_catalog_v2_full.py` → `builds/CatalogV2/full/`):

- `gaiadr4.gaia_source`, `unreliable_astrometry = 'false'`;
- bias-corrected parallax `p = parallax − tentative_parallax_bias`,
  `p / parallax_error ≥ 10`, `100 pc < 1000/p ≤ 920.6 pc` (≈ 3000 ly);
- `M_G0 = G + 5 log10(p/100) − ag ≤ +0.5` (`ag` = DR4 G-band extinction).
  gaia_source rows without `ag` are not fetched: the `ag IS NULL` scan does
  not finish within the TAP limit, and they are ≈ 0.01 % of the selection
  (≈ 30 stars by the COUNT calibration). NSS-adopted sources use `ag` when
  present and 0 otherwise;
- sources whose adopted solution is NSS (`gaia_source.parallax` NULL) use the
  NSS parallax (`nss_two_body_orbit`, `nss_multiple_orbits`,
  `nss_acceleration_astro`) with the gaia_source photometry/extinction;
- the server cut is loose (raw parallax ≥ 1.0 mas, S/N ≥ 9.5, M_G0 < 1.0
  with raw parallax) and the builder applies the exact cut locally. TAP quirks: no
  COALESCE/POWER, `GROUP BY` needs the alias, and `LOG10` must be guarded with
  `ABS(...)` because the planner may evaluate it before the parallax filter.

Threshold calibration (COUNT per parallax slice 1.087–1.3–1.6–2–3–5–10 mas,
extinction-corrected, raw parallax, gaia_source parallaxes only): cumulative
69 k (M_G0 < 0), 169 k (< 0.5), 225 k (< 0.75), 258 k (< 1.0), 505 k (< 2.0).
Without extinction correction M_G < 1 gave 181 k and M_G < 2 357 k. The COUNT
misses sources whose adopted astrometry is NSS (NULL gaia_source parallax,
mostly bright binaries): they add ≈ 20 %. On the built catalog (bias
corrected, with NSS) the outer layer has 91 k (≤ 0), 122 k (≤ 0.25),
167 k (≤ 0.4), 208 k (≤ 0.5), 250 k (≤ 0.6), 300 k (≤ 0.75). +0.5 is chosen:
it lands mid-target (≈ 0.53 M total) and keeps the luminous red clump core
(M_G ≈ +0.4…+0.5 at typical extinction) plus all giants and OB/A stars.

Completeness: at 920 pc (distance modulus 9.82) the cut corresponds to
G ≤ 10.3 + A_G, far above Gaia's G ≈ 20.7 limit and where DR4 parallax
errors are ≈ 0.01–0.02 mas. S/N ≥ 10 needs σ ≤ 0.11 mas at the outer edge,
so the S/N requirement removes very few stars (24 in the trial build, plus
≈ 800 per 100 k rejected by the loose server cut in the outermost slice).
The magnitude cut dominates. The remaining incompleteness is (1) stars too
bright for Gaia astrometry (G ≲ 3, kept as reviewed literature objects) and
(2) heavily extincted sight lines: `ag` comes from GSP-Phot, missing or
underestimated `ag` lets reddened stars fall below the cut, and stars behind
A_G ≳ 10 mag are not detected at all, so dusty regions (Galactic plane,
molecular clouds) are under-represented.

DR3 identity for outer objects: same source_id or exactly one
`probable_match` in `gaiadr4.dr3_neighbourhood` (rows fetched via a join on
the same selection); a DR3 id claimed by two DR4 objects is dropped. Name
links come from `name_links.json` (45 approved review decisions applied by
`scripts/link_star_names.py`). Reviewed literature objects are kept for all
distances ≤ 920.6 pc (Deneb, Rigel, Betelgeuse, Polaris, Antares, Canopus,
...); Hipparcos-system review decisions (Castor A, Acrux) reuse the existing
SIMBAD supplement row with the same HIP number. Literature objects get the
layer of their distance and selection `reviewed_literature`.

Mac export: `scripts/export_mac_catalog_v2.py` adapts the v2 build to the
v1 `stars`/`star_aliases` shape and reuses `scripts/export_mac_catalog.py`
(stars.bin 48 B/record, metadata.sqlite schema version 1, manifest last), so
`mac/App` readers are unchanged. Added metadata columns: `gaia_dr4_id`,
`layer`, `selection`, `extinction_ag_mag`, `parallax_bias_mas`,
`bias_correction`, `astrometry_origin`; `source_type` is `gaia_dr4_core`,
`gaia_dr4_outer`, `simbad_supplement` or `solar_reference`. Literature objects
keep their v1 ids (`simbad-<oid>`) and v1 semantics (`simbad_parallax`,
uncertain distance). SIMBAD aliases, spectral classes and Bayer names of the
v1 database are reused only through an identity (DR3 id or SIMBAD oid), never
by position. Constellations are recomputed from IAU boundaries (astropy, run
with Homebrew Python 3.14 and `PYTHONPATH=.python-deps`). Before
`mac/Catalog` is replaced the exporter validates counts, finite coordinates,
render indices, unique ids and the presence of Sirius, Canopus, Rigel, Deneb,
Betelgeuse, Polaris, Vega, Proxima Centauri, Barnard's Star, Mizar, Castor
and Acrux. The previous catalog is kept in `builds/CatalogV1Backup/` and can
be regenerated from `data/stars.sqlite` with `scripts/export_mac_catalog.py`
(mac/Catalog is git-ignored).

Result (v0.3.0 build, 2026-12-06): 533,347 objects — `core_100pc` 325,554
(DR4 parallax 288,428, NSS 23,258, resolved-pair parallax 7,423, low-S/N
parallax 6,047, nearest-star dynamics 359, GCNS posterior 15, literature 23,
Sun 1) and `outer_luminous` 207,793 (DR4 parallax 164,073, NSS 43,711,
literature 9). All outer sources have DR4 `ag`; 17 lack a bias value and keep
the raw parallax. DR3 identity for outer sources: 180,697 same id, 2,605
unique probable match, 24,482 unresolved. Files: stars.bin 25.6 MB,
metadata.sqlite 509 MB, app bundle 514 MB. Release on Apple M1: catalog load
1.04 s, 208 MB footprint (peak 241 MB), 60 fps with nebulae.

## 12. Homeworld-sky layer and visibility tags (2026-12-06, v0.3.1)

Observers live in one place, `scripts/homeworlds.py` (`OBSERVERS`: key,
Swedish label, chart name, expected position). Positions are read from the
world-building chart `star_chart.xlsx` (stdlib zip/XML): chart origin = Niva,
Sun at chart (1250, 0, 0); heliocentric Galactic X = −(x − 1250), Y = z,
Z = y, rotated to ICRS with the transpose of the Hipparcos matrix A_G, and
asserted against the verified values to 0.1 ly:

| key | label | ICRS ly | distance |
|---|---|---|---|
| `sun` | Solen/Jorden | (0, 0, 0) | 0 |
| `niva` | Niva | (−68.59, −1091.80, −604.79) | 1250 ly, l = 0, b = 0 |
| `talashan` | Tal'Ashan | (452.19, −2691.21, −1901.73) | 3326 ly (1020 pc), b = −12.6 |
| `kargavagga` | Karga Vagga | (−7.92, −771.85, 282.51) | 822 ly (252 pc) |

Criterion: an object is naked-eye visible from observer k when
`m_k = M_G0 + 5 log10(d_k / 10 pc) ≤ 6.5`, with M_G0 as in the outer layer
(bias-corrected parallax, DR4 `ag` removed) and d_k the 3D distance from the
observer. Core objects use G − 5 log10(d/10) (no `ag` within 100 pc);
literature objects use their SIMBAD magnitude. **Interstellar extinction
along the observer→star path is not modelled**, only the Earth-line `ag` is
removed, so homeworld skies are slightly too rich, most of all toward the
dusty Galactic Centre direction where Niva and Tal'Ashan lie.

Fetch (`scripts/fetch_dr4_homeworlds.py`, `builds/DR4Homeworlds/`): the
observer distance is computed in ADQL from ra/dec/raw parallax (Cartesian),
loose cut m_k < 7.25 for any observer, parallax ≥ 0.2 mas, S/N ≥ 4.5,
`unreliable_astrometry = 'false'`; NSS-adopted sources via the NSS tables.
The `dr3_neighbourhood` join timed out in dense fields (LMC), so DR3 links
of the new objects are fetched by DR4 id list (same rule: same id or exactly
one probable match). The builder (`scripts/build_catalog_v2_homeworlds.py`)
applies the exact bias-corrected cut and dedups on DR4 source_id: existing
objects only get tags.

S/N choice: naked-eye candidates at S/N ≥ 10 vs ≥ 5 were 21,306 vs 21,458
(Tal'Ashan 5,288 vs 5,398), so S/N ≥ 10 is kept for this layer too.

Schema: every object gets `apparent_mag_<key>` per observer and
`visible_from` (comma-separated keys with m_k ≤ 6.5). New objects get
layer `homeworld_sky`, selection
`naked_eye_m_le_6.5_any_observer_snr10_unreliable_false`, source_type
`gaia_dr4_homeworld`. The render record is unchanged (no new flag bit). The
info panel shows "Synlig från" with the Swedish labels and magnitudes.

Result: 6,114 new objects (5,786 gaia_source parallax, 328 NSS; 4,892 beyond
920 pc, farthest 4.05 kpc; DR3: 6,004 same id, 77 probable match, 33 none).
Visible from: Sun 16,852, Niva 14,986, Tal'Ashan 7,116, Karga Vagga 13,513;
union 30,785 of 539,461 objects. New objects per observer: Sun 4,148 (beyond
920 pc), Niva 3,826, Tal'Ashan 4,113, Karga Vagga 3,593.

Positional uncertainty: at 1 kpc a 10 % parallax error is ≈ 100 pc, the
same order as the distances between Niva and its neighbours, so homeworld
neighbourhoods are geometrically fuzzy: individual "nearby" stars may be
much farther from (or closer to) a homeworld than shown.

Sizes and performance (Release, Apple M1, 539,461 stars): stars.bin 25.9 MB
(+0.3), metadata.sqlite 548 MB (+39), app 552 MB (+38); catalog load
1.3–2.4 s, footprint 213–235 MB, 52–60 fps (median ≈ 57) with nebulae while
the Cursor renderer used ≈ 230 % CPU during the measurement.

## 13. Homeworld neighbourhoods (2026-12-06, v0.3.2)

Dense local bubbles of real DR4 stars around the Koinon homeworlds, analogous
to the 100 pc core around the Sun (layer `homeworld_neighbourhood`,
source_type `gaia_dr4_neighbourhood`).

- Centres: Niva (covers Ak'dor, 1 ly away), Selyx 3, Vitas, Torum's star,
  Herisson's star, Karga Vagga, Tal'Ashan, read from `star_chart.xlsx`.
- Fetch (`scripts/fetch_dr4_neighbourhoods.py`): one sky cone plus raw parallax
  window per homeworld, 5 ly and 0.05 mas margins, S/N >= 4.5, written to
  `builds/DR4Neighbourhoods/` (38,791 rows; each cone finished within the TAP limit).
- Build (`scripts/build_catalog_v2_neighbourhoods.py`): exact cut on the
  bias-corrected position, within 50 ly of a homeworld, parallax S/N >= 5,
  unreliable_astrometry = false, dedup on DR4 source_id. 11,022 new objects
  (Niva 1,255, Selyx 3 2,380, Vitas 1,151, Torum 2,023, Herisson 2,971,
  Karga Vagga 953, Tal'Ashan 289); 6,920 of them have S/N 5-10 (`low_snr`).
- Caveat: at 800-3300 ly the parallax error (about +-50 ly at Niva for S/N 10,
  +-250 ly at Tal'Ashan for S/N 5) is comparable to or larger than the radius.
  Positions are kept as measured: the bubbles are "real stars measured to be
  about here", not a complete or exact neighbourhood. Gaia reaches roughly
  K and early M dwarfs at these distances; Niva lies towards the Galactic
  Centre, so dust thins its sample further.

## 14. Tapered homeworld bubbles (2026-12-06, v0.5.0)

Replaces the hard 50 ly spheres of section 13 (same layer
`homeworld_neighbourhood`, source_type `gaia_dr4_neighbourhood`) with a
density that peaks at each homeworld and fades into the outer luminous field,
in the same way as the Sun's thinned core ("Jämn täthet", section 12).

- Rule, with d = distance of the bias-corrected position to the NEAREST
  homeworld (so overlapping bubbles merge and each star is counted once):
  d <= 20 ly keeps every star with unreliable_astrometry = false and S/N >= 5;
  for 20 < d <= 150 ly, t = ln(d/20)/ln(150/20), M_G0 <= 16 + (0.5 - 16) t and
  S/N >= 5 + 5 t. At 150 ly this equals the outer field (M_G0 <= +0.5,
  S/N >= 10), so there is no boundary. Functions `limits()` and `select()`
  in `scripts/build_catalog_v2_neighbourhoods.py`, tested in
  `scripts/test_build_catalog_v2_neighbourhoods.py`.
- Fetch (`scripts/fetch_dr4_neighbourhoods.py`, output `builds/DR4Bubbles/`):
  per homeworld, nested cones for spheres of 40, 60, 90, 120 and 150 ly with a
  raw parallax window and S/N >= 3.8. The 40 ly sphere has no magnitude cut;
  each larger sphere only asks for stars brighter than the taper limit at the
  previous radius + 0.6 mag (bias / missing A_G margin), written with
  `(ag IS NOT NULL AND ...) OR (ag IS NULL AND ...)` because the TAP service
  rejects COALESCE. ESA async results are capped at 50,000 rows: a capped
  result is treated like a timeout and the declination band is split.
  About 150,000 rows in 40 jobs; every job finished within the 60 s limit.
- Result: 10,401 new objects (Niva 1,067, Selyx 3 1,558, Vitas 1,260, Torum
  1,733, Herisson 2,514, Karga Vagga 1,319, Tal'Ashan 950; stars are counted for
  the nearest homeworld). 194 candidates were already in the catalog (dedup on
  gaia_dr4_id); 0 duplicate ids. Catalog 549,862 objects (was 550,483).
  Render indices of all stars closer than the nearest bubble (< 700 ly) are
  unchanged; Koïnon and exoplanet links were rebuilt and are identical.
- Density (stars per 1000 ly³ in 10 ly shells, all layers): Niva 1.9-2.2
  within 40 ly, 1.1 at 60-70, 0.37 at 90-100, 0.24 at 140-150 (the cluster
  neighbours keep this high); Karga Vagga 1.9 -> 1.3 (30-40) -> 0.42 (50-60)
  -> 0.075 (90-100) -> 0.005 (140-150), where the 50 ly spheres had 0-0.01
  everywhere. The merged Niva/Selyx/Vitas/Torum/Herisson region: 3.5-3.9
  within 30 ly, 1.2 at 40-50, 0.09 at 90-100, 0.011 at 140-150. Earth core
  with Jämn täthet (30 ly): 5.3 within 20 ly, 1.1 at 60-80, 0.08 at 180-200,
  0.010 at 300-340. The homeworld centres are 2-3 times sparser than the
  Sun's because Gaia only reaches about M_G0 ~ 8-9 at 800-1400 ly (K/early M
  dwarfs; no late M dwarfs) and Niva lies towards the Galactic Centre
  (extinction); Tal'Ashan (3,326 ly) reaches only about 0.5. Herisson's star
  has the densest centre (6.5).
- Caveat as before: parallax errors at these distances (about +-50 ly at
  Niva for S/N 10) blur the profile along the line of sight; the bubbles are
  "real stars measured to be about here".

### 14.1 Earth-sized bubbles (2026-12-06, v0.6.0)

The bubbles now use exactly the radii of the Sun's "Jämn täthet" core at the
default slider value: full density within FULL_LY = 30 ly, taper edge
RADIUS_LY = 326.156 ly (100 pc), same rule as above with
t = ln(d/30)/ln(326.156/30), M_G0 <= 16 + (0.5 - 16) t. The S/N ramp 5 -> 10
is kept: S/N 5 inside the full radius keeps the faint centre populated, and
reaching S/N 10 at the edge makes the bubble edge identical to the outer
field rule, so there is still no seam.

- Fetch (`builds/DR4Bubbles100pc/`): nested spheres 40, 60, 90, 120, 160,
  210, 270, 326.156 ly; server M_G0 limits = taper at the previous radius +
  0.6 mag (none, 14.7, 12.1, 9.5, 7.6, 5.7, 4.0, 2.3). The unchanged 40 ly
  "all" results were reused from `builds/DR4Bubbles/`. 56 jobs, 712,570
  rows; shells from 160 ly outward were split into declination bands (row cap / 60 s),
  up to 16 bands. Every job completed.
- Result: 53,936 new objects (Niva 3,445, Selyx 3 6,312, Vitas 6,276, Torum
  9,658, Herisson 12,047, Karga Vagga 8,898, Tal'Ashan 7,300; counted for the
  nearest homeworld); 1,442 candidates were already in the catalog (outer
  field, homeworld sky; dedup on gaia_dr4_id), 0 duplicate ids. The Niva
  cluster bubbles overlap almost completely at this radius. The nearest bubble
  star is 542 ly from the Sun (Karga Vagga, 822 ly, edge at about 496 ly; no
  bubble star lies inside the Sun's 100 pc core). Catalog 593,396 objects.
  Render indices of all stars closer than 541 ly are unchanged (first changed
  index 328,564); Koïnon (4 links) and exoplanet (100 systems) outputs are
  byte-identical.
- Render record: the former reserved word at offset 44 now holds the
  Earth-line extinction A_G (float32, 0 if unknown; validated 0 <= A_G < 50).
  Schema version and record size are unchanged; older readers that required
  0 there reject the new file, so app and catalog must ship together.
- App thinning ("Jämn täthet", `keepsInThinnedCore` in SceneMath.swift and
  Stars.metal): the taper distance is the distance to the nearest centre: the
  Sun or one of the 8 Koïnon homeworlds other than the Sun (passed to the GPU as
  a constant buffer of up to 8 float4). The absolute magnitude is
  M_G0 = m - 5 log10(d_sun/10 pc) - A_G, which matches the catalog taper
  (A_G = 0 inside 100 pc, as before). With the default slider (30 ly) the app keeps
  55,788 of 55,797 bubble-region stars (the rest are bias/rounding edge cases);
  smaller radii thin the bubbles like the core (15,936 at 5 ly); larger radii
  cannot add stars the catalog does not contain, so beyond 30 ly the homeworld
  bubbles stay at the 30 ly profile. Switch off: the Sun's core shows all stars to
  100 pc, the homeworld bubbles keep their catalog 30 ly profile (they do not
  become 100 pc all-star spheres; Gaia reaches only about M_G0 ~ 8-9 there).
  The smoke test checks CPU/GPU parity on 20,000 core stars plus all
  bubble-region stars (61,646 of 75,797 kept).
- Density with "Jämn täthet" on (30 ly), stars per 1000 ly³, all layers:

| shell (ly) | Earth | Niva | Karga Vagga |
|---|---|---|---|
| 0-10 | 4.5 | 1.9 | 1.9 |
| 10-20 | 5.6 | 2.1 | 1.7 |
| 20-30 | 3.8 | 2.3 | 1.6 |
| 30-50 | 2.0 | 3.0 | 1.8 |
| 50-75 | 1.3 | 2.7 | 1.2 |
| 75-100 | 0.62 | 1.8 | 0.56 |
| 100-150 | 0.31 | 1.0 | 0.25 |
| 150-200 | 0.12 | 0.48 | 0.097 |
| 200-250 | 0.035 | 0.18 | 0.026 |
| 250-300 | 0.013 | 0.058 | 0.009 |
| 300-326 | 0.011 | 0.024 | 0.005 |

  Outside 30 ly, Karga Vagga follows Earth's profile closely, because the bright end is
  complete at 822 ly. Inside 30 ly the homeworlds are 2-3 times sparser (Gaia
  misses late M dwarfs at 800-1400 ly). Niva runs 2-4 times denser than Earth from 30 to 300 ly
  because the bubbles of Selyx 3, Vitas, Torum and Herisson (within about 200 ly)
  overlap with its own.
- Sizes (Release, Apple M1): stars.bin 28.5 MB (+2.6), metadata.sqlite
  596 MB (+48), app 616 MB; catalog load 1.44 s for 593,397 records, footprint 239 MB.

## 15. Tapered outer edge (2026-12-06, v0.6.1)

The outer luminous field (section 11) ended abruptly at 920.6 pc: shell density
54 stars per 10⁶ pc³ at 800–900 pc, 10 at 900–1000 pc (only the inner 20 pc
of that shell), then 0, a visible spherical wall about 3000 ly from the Sun.
The edge now fades out between 600 and 1400 pc.

- Rule (`taper_fraction`, `taper_limit`, `taper_keeps` in
  `scripts/build_catalog_v2_full.py`; tests in
  `scripts/test_build_catalog_v2_full.py`): for d ≤ 600 pc unchanged
  (M_G0 ≤ +0.5). For 600 < d ≤ 1400 pc, x = ln(d/600)/ln(1400/600),
  s = smoothstep(x) = x²(3 − 2x), and a star is kept when
  M_G0 ≤ 0.5 + (−2.0 − 0.5)·s **and** h(source_id) ≥ s, where h is a
  splitmix64 hash of the DR4 source_id mapped to [0, 1). Nothing beyond 1400 pc.
  S/N ≥ 10 and unreliable_astrometry = false as before.
- Why both parts: a magnitude fade alone (physically, "you only see the
  brighter stars further out") changes the population at the edge to
  only the most luminous giants and OB stars, and makes the fall-off steep
  where the luminosity function is steep. The hash-based thinning removes
  stars of every luminosity at the same rate, so the outer tail keeps the
  mix of the inner field while the brightening limit stays physically
  motivated. The hash is deterministic, so rebuilds are reproducible.
  Smoothstep gives zero slope at both ends (no kink at 600 or 1400 pc).
- Always kept (bypass the taper, still need M_G0 ≤ +0.5 and S/N ≥ 10): linked
  named stars (2), stars with G ≤ 6.5 (150), and stars naked-eye
  (M_G0 + 5 log10(d_k/10 pc) ≤ 6.5, the `visible_from` rule of section 12) from
  the Sun or a homeworld observer (6,300). Every object that had a
  `visible_from` tag in v0.6.0 is still in the catalog with the tag. The
  homeworld_sky and homeworld_neighbourhood layers are separate builds and are
  not thinned; dedup on gaia_dr4_id across layers as before (0 duplicates).
- Tail fetch (`scripts/fetch_dr4_outer.py --tail`, `builds/DR4OuterTail/`):
  same tables and joins as the main outer fetch, raw parallax 0.70–1.0 mas in
  two slices with server cuts M_G0 < −0.85 (0.90–1.0 mas) and < −1.25
  (0.70–0.90 mas): the taper limit at each slice's near edge plus a margin
  for the parallax bias (−0.04…−0.08 mas, tested). 7 datasets, 78,502 rows,
  about 20 minutes; all partitions complete. `fetch_dr4_stage.Fetcher` now
  splits a partition whose result reaches the 50,000-row async cap.
- Result: outer_luminous 137,810 (was 207,793); 9,445 new stars beyond
  920 pc, 80,517 removed between 606 and 920 pc. homeworld_sky 5,096 (was
  6,114: 1,018 stars that the main fetch did not reach are now in the outer
  layer because the tail fetch covers them), homeworld_neighbourhood 53,866
  (70 stars now belong to the outer layer). Catalog 522,326 objects (was
  593,397). Render indices unchanged below 1,978 ly (first changed index
  447,337; every star closer than 606 pc keeps its index). Koïnon (4 links) and
  exoplanet (100 systems) outputs are byte-identical.
- Density, all layers, stars per 10⁶ pc³ in 100 pc shells from the Sun
  (before → after): 500–600 70.2 → 70.2, 600–700 64.0 → 52.6, 700–800 58.3 →
  22.8, 800–900 54.2 → 10.7, 900–1000 11.6 → 6.2, 1000–1100 4.2 → 6.0,
  1100–1200 0.16 → 1.16, 1200–1300 0.10 → 0.77, 1300–1400 0.08 → 0.21,
  1400–1500 0.08 → 0.08. The 1000–1100 pc shell is raised by the Niva cluster
  and Tal'Ashan bubbles (5,580 stars) in both versions. The outer layer alone:
  52.6, 22.8, 10.7, 4.8, 2.0, 1.1, 0.8, 0.2, 0.
- Visible from (m ≤ 6.5): Sun 16,899, Niva 15,127, Karga Vagga 13,560,
  Tal'Ashan 12,016 (was 7,116). The tail fetch adds stars 1000–1400 pc that are
  naked-eye from Tal'Ashan but were neither in the old outer field nor in the
  homeworld-sky fetch.
- Sizes and performance (Release, Apple M1): stars.bin 25.1 MB (−3.4),
  metadata.sqlite 528 MB (−68), app 532 MB; catalog load 1.13 s for 522,326
  records, footprint 207 MB (peak 227 MB).

## 16. Nearest-observer taper and homeworld-sky fix (2026-12-06, v0.6.2)

Symptom: a hard wall about 400 pc behind Tal'Ashan (≈ 1400 pc from the Sun).
In a 45° cone beyond Tal'Ashan the density (stars per 10⁶ pc³, by distance from
Tal'Ashan) was 9–13 at 100–350 pc, 3.9 at 350–400, then 0.6 (all outer_luminous
stars stopped; their median Sun distance at the drop was 1397 pc).

Root cause, two parts:

1. **Fetch formula bug** (`fetch_dr4_homeworlds.visible`, since v0.3.1): the ADQL
   used `G − A_G + 2.5 log10(d_k²/100)`, i.e. the observer distance modulus added
   to the *apparent* magnitude. The correct form is
   `G − A_G + 2.5 log10(d_k²/d_sun²)`. Only the Sun clause ever matched: all 5,096
   v0.6.1 homeworld_sky stars had G − A_G < 7.25. Verified on TAP: DR4
   5957574841738878848 (228 pc from Tal'Ashan, M_G0 −1.2, m_T = 5.6) evaluated
   to 15.6 and was not returned; with the fix it is. Stars naked-eye from
   Niva/Tal'Ashan/Karga Vagga therefore existed only where the Sun-centred
   outer fetches reached (≤ 1400 pc).
2. **Taper exemption at a hard radius** (section 15): those naked-eye stars
   bypass the taper, so ≈ 3,000 Tal'Ashan-visible stars filled 1000–1400 pc
   from the Sun at full density and then stopped at OUTER_PC.

Fix:

- Fetch formula corrected; test `ServerClauseTest` evaluates the generated
  ADQL in Python and compares with `homeworlds.apparent_from`. Re-fetch
  `builds/DR4Homeworlds/` (old in `builds/DR4Homeworlds_v061/`): 94,396 gaia,
  8,183 nss_acc, 1,566 nss_orb rows (was 33,239 / 2,472 / 545); DR3 links of the
  14,415 new objects by id list (15,249 rows).
- Nearest-observer taper (`observer_fraction` in
  `scripts/build_catalog_v2_full.py`, tests `NearestObserverTaperTests`):
  s = min(s_sun, s_k) with s_sun = smoothstep taper 600→1400 pc from the Sun
  (unchanged) and s_k = the same smoothstep with HW_TAPER_START_PC = 200 and
  HW_TAPER_END_PC = 800 pc from homeworld k (Niva, Tal'Ashan, Karga Vagga).
  Keep M_G0 ≤ 0.5 + (−2.0 − 0.5)·s and h(source_id) ≥ s as before. The field
  now surrounds every observer and fades to 0 at 800 pc (≈ 2,600 ly) from the
  nearest homeworld, i.e. ≈ 1820 pc from the Sun behind Tal'Ashan.
- Observer tail fetch (`fetch_dr4_outer.py --observers`,
  `builds/DR4OuterObservers/`): raw parallax 0.45–1.0 mas, M_G0 < +0.75 (raw
  parallax), within 900 pc of a homeworld (Cartesian ADQL distance), same
  tables/joins as the outer fetch. 248,675 gaia, 25,224 nss_acc, 25,337
  nss_orb, 6 nss_mult rows; all partitions complete (row-cap splits).
- Always kept as before (named, G ≤ 6.5, naked-eye from any observer); they
  still need M_G0 ≤ +0.5 and S/N ≥ 10. Decision: every star naked-eye from a
  homeworld stays, also far beyond (homeworld_sky reaches 4.05 kpc; 4,197 of
  its stars lie beyond 1400 pc). With the formula fixed their density falls
  smoothly with distance from each homeworld (∝ luminosity function), and the
  tapered field now surrounds them, so they no longer form a shell.

Result: catalog 538,404 objects (was 522,326): core_100pc 325,554,
outer_luminous 150,557 (was 137,810; farthest 1715 pc), homeworld_sky 14,415
(was 5,096), homeworld_neighbourhood 47,878 (was 53,866; 7,500 bubble stars are
now in the outer/sky layers, dedup on gaia_dr4_id, 0 duplicates). Visible from
(m ≤ 6.5): Sun 16,906, Niva 19,146, Tal'Ashan 19,353, Karga Vagga 16,467
(v0.6.1: 16,899 / 15,127 / 12,016 / 13,560); union 49,941.

Density, 45° cone beyond Tal'Ashan, per 10⁶ pc³ by distance from Tal'Ashan
(before → after): 100–150 8.9 → 150, 200–250 13.3 → 76, 300–350 11.2 → 31,
350–400 3.9 → 22, 400–450 0.6 → 15, 500–550 0.8 → 8.3, 600–650 0.6 → 4.0,
700–750 1.1 → 3.2, 800–850 0.35 → 1.3, 1000–1050 0.22 → 0.42. Sun shells
1100–1200 1.2 → 2.8, 1300–1400 0.21 → 0.69, 1400–1500 0.08 → 0.40,
1600–1700 0.10 → 0.19. Projections (slab ±150 pc through the Sun–Tal'Ashan
line, log density; `scripts/catalog_density.py`):
`builds/talashan-edge-before-v061.png`, `builds/talashan-edge-after-v062.png`.

Render indices: unchanged below index 326,638 (≈ 405 ly). Three v0.6.1 outer
stars (NSS parallax, 3,949–4,267 ly) now adopt their gaia_source parallax
because the observer fetch returned their gaia rows, and fall outside the cut.
Caveat: when a source has several NSS solutions (e.g. OrbitalAlternative and
OrbitalPoorlyConstrained) the adopted one depends on server row order, so 18
objects moved slightly between fetches; a deterministic rule was tried but would
move ≈ 330 existing outer stars, so it was not adopted. Koïnon (4 links) and
exoplanet (100 systems) outputs are byte-identical. Extinction along the
observer path is still not modelled (section 12).

## 17. Baked core, trade corridors and the Niva sphere (2026-12-07, v0.8.0)

### 17.1 Core bake

The faint stars around Earth are removed from the catalog. The app's
"Jämn täthet" rule at its 30 ly default is applied at build time
(`core_keeps` in `scripts/build_catalog_v2_corridors.py`, Sun-centred,
A_G = 0 inside 100 pc): every core star within 30 ly is kept; for
30 < d < 326.156 ly, t = ln(d/30)/ln(326.156/30) and a star is kept when
M_G = G − 5 log10(d/10 pc) ≤ 16 + (0.5 − 16) t. Always kept: G ≤ 6.5, named
stars (WGSN, common/Bayer names, HIP/Gliese/SIMBAD identifiers), every NASA
Exoplanet Archive host within 100 pc (DR3 id or HIP, plus the current
planets.json ids), Koïnon real-star links, and stars that pass the corridor
rule (17.2), so the corridors keep their red dwarfs near the Sun.
Non-named protected stars get render flag bit 16 ("always kept"); the app
treats it like a named star in `keepsInThinnedCore` (CPU and GPU).

App slider: the toggle is now "Jämn täthet (extra gles kärna)" with a
0–30 ly slider (was 0–150). At 30 ly it removes almost nothing (the
catalog is already baked); smaller radii thin further. Switching it off no
longer brings back the removed stars.

### 17.2 Trade corridors (layer `corridor`)

Lanes are data in `scripts/corridors.py` (`LANES`: hub a, hub b, width
factor; hubs are `homeworlds.OBSERVERS` keys): Sun–Niva, Karga Vagga–Niva,
Tal'Ashan–Niva at factor 1.0, Karga Vagga–Sun at 0.5. Per star:

- d, f = capsule distance to the lane segment and fraction along it (clamped
  to [0, 1], so the ends are hemispheres that blend into the hub bubbles).
- Local width w(f) = SIGMA_LY · factor · (1 + Σ a_k sin(2π n_k f + φ_k)),
  WAVES = (0.20, 1.0), (0.12, 2.3), (0.06, 4.1) (±38 % at most), phases φ_k
  from an FNV hash of the lane key, so each lane swells differently.
- u = d / w, s = 1 − exp(−u²/2) (gaussian-like, no flat core, no edge).
  Keep when M_G0 ≤ 16 + (0.5 − 16) s, S/N ≥ 5 + 5 s and
  h(source_id) ≥ s² (the splitmix64 hash of section 15). At s → 1 this is
  the outer field rule; the hash term makes the edges ragged.
  Nothing is evaluated beyond REACH_SIGMA = 3 w (s = 0.989 there).
  The smallest s over all lanes is used.
- SIGMA_LY = 60 ly: full lanes fall to the outer-field level by about
  150–220 ly from the axis, the Karga Vagga–Sun lane by about 75–110 ly.

Fetch (`scripts/fetch_dr4_corridors.py`, `builds/DR4Corridors/`): axis
points every 1.5 nominal widths; around each, nested spheres of 1.25, 2 and
3 local widths, sky cone + raw parallax window (capped at 10.3 mas: the
core is already complete), S/N ≥ 3.8, unreliable_astrometry = false; each
outer sphere only asks for M_G0 below the corridor limit at the previous
radius (reduced by half the point spacing) + 0.6 mag. Timeouts and the
50,000-row cap split the declination band (`fetch_dr4_neighbourhoods.fetch`).

### 17.3 Niva sphere

Niva is a "wide" observer (`WIDE_OBSERVERS` in
`scripts/build_catalog_v2_full.py`): in `observer_fraction` it gets the
Sun's own taper, full (M_G0 ≤ +0.5) to 600 pc from Niva and the smoothstep
magnitude + hash fade to 0 at 1400 pc from Niva, instead of 200 → 800 pc.
Tal'Ashan and Karga Vagga keep 200 → 800 pc. S/N ≥ 10 and
unreliable_astrometry = false as before.

Fetch (`fetch_dr4_outer.py --niva`, `builds/DR4OuterNiva/`): the observer
tail already holds M_G0 < +0.75 within 900 pc of Niva; this adds raw parallax
0.40–1.0 mas, 850–1500 pc from Niva (Cartesian ADQL distance),
M_G0 < −0.15 (raw parallax; taper limit −0.42 at 850 pc + margin), same
tables and joins as the outer fetch.

### 17.4 Result (v0.8.0 build)

| Layer | v0.7.0 | v0.8.0 |
|---|---:|---:|
| core_100pc | 325,553 | 17,825 |
| corridor | – | 83,555 |
| homeworld_neighbourhood | 47,878 | 47,878 |
| homeworld_sky | 14,415 | 14,091 |
| outer_luminous | 150,557 | 200,324 |
| total | 538,403 | 363,673 |

Core bake: 307,728 removed; kept beyond the rule: 65 named, 468 exoplanet
hosts, 4,408 (Sun–Niva) and 961 (Karga Vagga–Sun) corridor stars.
Corridor additions per lane: Sun–Niva 29,975, Karga Vagga–Niva 18,470,
Tal'Ashan–Niva 32,962, Karga Vagga–Sun 2,148; 22,743 candidates were already
in another layer (no duplicate gaia_dr4_id). homeworld_sky lost 324 rows
because the wider Niva taper now takes them into outer_luminous first.

Density (`scripts/catalog_density.py --corridors`, `builds/density_after_v080.txt`,
images `builds/corridors-after-v080.png`, `builds/galactic-after-v080.png`,
before: `*-before-v070.png`), stars per 10⁶ pc³:

- Across Sun–Niva (>400 ly from hubs): 101k at 0–20 ly, 64k at 40–60,
  8k at 80–100, 0.7k at 120–140, ~200–250 (outer-field level) from
  160 ly. Karga Vagga–Niva and Tal'Ashan–Niva fall the same way; Karga
  Vagga–Sun is ~2.5k at 40–60 ly and at field level from ~60 ly. Monotonic,
  no step.
- Along the axis (within 30 ly), the Gaia completeness gradient shows:
  Sun–Niva 90k–127k, Karga Vagga–Niva 60k rising to 170k toward Niva,
  Tal'Ashan–Niva ~20k at the Tal'Ashan end rising to ~200k near Niva.
- Niva shells (pc): 13.4k (0–100), 1.3k, 430, 250, 120, 95, 80 (600–700),
  39, 24, 14, 6.7, 2.8, 1.2, 0.5 (1300–1400), 0.2 beyond; v0.7.0 had a
  bump at 300–500 pc (the Sun's core) and ~52 at 500–700 pc.
