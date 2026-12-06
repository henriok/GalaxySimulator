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
