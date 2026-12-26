# Plan: distribute the app and the star catalog separately

Status: draft for approval (2026-12-14). Nothing below is built yet.

## Decisions so far

| Question | Decision |
|---|---|
| Hosting | GitHub Releases in `henriok/GalaxySimulator` |
| Audience | Public |
| Updates | Sparkle for the app; the app checks for new catalogs itself |
| Catalog size | Ship the full catalog as built (no slimmed distribution database) |

## Current state

- The app bundle (373 MB) contains `Catalog/` (368 MB): `metadata.sqlite` 368 MB, `stars.bin` 17 MB, JSON for nebulae, Koïnon, planets and systems, and `manifest.json` with SHA-256 per file.
- `AppModel` loads the catalog from `Bundle.main.resourceURL/Catalog`.
- Signing is ad hoc (`CODE_SIGN_IDENTITY = "-"`), hardened runtime is off, and there is no Sparkle and no release script.
- Compressed with Apple Archive (LZFSE) the catalog is about 140 MB (gzip: 126 MB + 13 MB).

## Target

```
GitHub Releases
├── v0.10.0             Galaxy Simulator-0.10.0.zip  (app, ~5–10 MB, notarised)
│                       appcast.xml entry (Sparkle, EdDSA signed)
└── catalog-2026.12.08  galaxy-catalog-2026.12.08.aar (~140 MB)
                        catalog-manifest.json
```

`catalog-manifest.json` (fetched first, small):

```json
{ "catalogVersion": "2026.12.08", "schemaVersion": 1, "minAppVersion": "0.10.0",
  "archive": { "name": "galaxy-catalog-2026.12.08.aar", "bytes": 146000000, "sha256": "…" },
  "files": { "stars.bin": { "bytes": 17456376, "sha256": "…" }, "metadata.sqlite": { … } } }
```

The app needs a fixed URL for the latest catalog. `releases/latest/download/…` does not work, because app releases are also marked latest. Instead the app reads `catalog-manifest.json` from a dedicated release tagged `catalog-latest`, whose assets are replaced on each catalog release (no git push needed).

## Status (2026-12-14)

| Step | State |
|------|-------|
| 1. Catalog location | Done: `CatalogStore` (launch argument / user default `GSCatalogDirectory`, installed, bundled). JSON layers link stars by catalog id, not render index. |
| 2. Starter catalog | Done: `scripts/build_starter_catalog.py`, 11,738 stars (≤ 50 ly, V ≤ 6.5, named, exoplanet hosts), 12 MB in `mac/Catalog`. |
| 3. Download and install | Done: `CatalogDownloader` (size, SHA-256, `aa extract`, per-file checksums, atomic move, prune after next launch) and the sheet in `CatalogUpdates.swift`; menu "Sök efter ny stjärnkatalog…". Resume of interrupted downloads is not implemented yet. |
| 4. Catalog release script | Done: `scripts/release_catalog.sh <version> [--publish]`. The public catalog (144,184 stars) packs to 58.5 MB. Published as `catalog-2026.12.14`; `catalog-latest` holds its manifest. |
| 5–7 | Open. |

The public catalog is `builds/CatalogPublic` (`scripts/build_public_catalog.py` then `export_mac_catalog_v2.py --source builds/CatalogV2/public/catalog.sqlite --output builds/CatalogPublic`). The app uses the public catalog on the author's machine too; `GALAXY_PRIVATE_CATALOG=1 scripts/build_mac.sh` points it at the private catalog in `Koinon-data/catalog` through the `GSCatalogDirectory` user default (any other build removes that default); `GALAXY_PUBLIC=1` forces the public data everywhere.

Tests: `scripts/test_mac.sh` runs against the starter by default, against `GS_CATALOG_DIR` when set, and against the private catalog when `Koinon-data` is present. All three pass.

## Steps

### 1. Catalog location in the app
- New `CatalogStore`: resolves the active catalog directory in this order:
  1. `-GSCatalogDirectory <path>` (development and tests);
  2. `~/Library/Application Support/Galaxy Simulator/Catalog/<catalogVersion>/` (installed);
  3. the bundled starter catalog.
- `AppModel` loads from `CatalogStore.activeDirectory` instead of the bundle.
- Debug builds keep reading `mac/Catalog/` through the launch argument set in the scheme.

### 2. Starter catalog in the bundle
- `scripts/build_starter_catalog.py`: Solen, all Koïnon stars, stars within ~50 ly and the brightest named stars (a few thousand rows), same schema, so the app works offline and on first launch.
- Bundle carries the starter catalog only; Release app drops to a few MB.

### 3. Download and install
- First launch with only the starter catalog: a sheet "Ladda ner stjärnkatalogen (≈ 140 MB)" with progress, cancel and resume (`URLSession` download task with resume data).
- Verify the archive SHA-256, extract with Apple Archive into a temporary directory, verify each file against the manifest, then move into place atomically and switch the active version. Keep the previous version until the new one has loaded once; then delete it.
- Free-space check before downloading (archive + extracted ≈ 520 MB).
- A menu item "Sök efter ny stjärnkatalog…" and a check at launch (at most daily). Only catalogs with a matching `schemaVersion` and `minAppVersion ≤ app version` are offered.

### 4. Catalog release script
- `scripts/release_catalog.sh <catalogVersion>`: builds the archive (`aa archive -a lzfse`), writes the manifest, creates the GitHub release `catalog-<version>` with `gh release create`, uploads both files and re-points `catalog-latest`.
- Schema changes bump `schemaVersion`; the app refuses catalogs with a newer schema and asks for an app update.

### 5. App release (signing, notarisation, Sparkle) – done 2026-12-18
- Done: `scripts/release_app.sh [--publish]` builds the public app, signs it (Developer ID: Stendahls.net AB, hardened runtime, Sparkle helpers inside out), notarises and staples it, signs the zip with Sparkle's EdDSA key and prepends it to `appcast.xml` on the fixed release `appcast` (uploaded last). The private key is in the login keychain (account `galaxysimulator`) with a backup in 1Password (Private vault, "Galaxy Simulator Sparkle EdDSA key"); restore with `generate_keys --account galaxysimulator -f <file>`. Builds run from DerivedData never start the updater.
- Developer ID signing and hardened runtime in the Release configuration; follow the `notarize-mac-app` skill.
- Add Sparkle (Swift package), `SUFeedURL` pointing at `appcast.xml` on GitHub Pages or a release asset, EdDSA key stored in 1Password (never in the repo), public key in Info.plist.
- `scripts/release_app.sh <version>`: archive, sign, notarise, staple, zip, sign the update, append to the appcast, `gh release create v<version>`.
- Version and changelog through the `versioning-and-changelog` skill.

### 6. Attribution and licence page (done 2026-12-15)
`DATA_LICENSE.md` (shipped in every catalog archive) and the in-app window "Om data och källor" (app menu and sidebar link).
Licences: MIT for code, CC BY-SA 4.0 for the derived catalog.

- In-app "Om data och källor" and a `DATA_SOURCES.md` in the release notes:
  ESA/Gaia/DPAC (Gaia DR4 acknowledgement text), NASA Exoplanet Archive, SIMBAD (CDS), nebula sources.
- Choose and state a licence for the app code and for the derived catalog (to decide).

### 7. Tests
- `CatalogStoreTests` covers resolution order, version selection, verified archive installation, corrupt archive rejection, failed upgrades preserving the previous catalogue, invalid same-version replacements, retention until pruning, and offline fallback from incomplete installs.
- Resume-file tests cover version-specific availability and persistence across downloader instances. They do **not** prove a real interrupted HTTP transfer resumes; that integration check remains open.
- `scripts/test_mac.sh` runs against the starter catalog and against the full catalog via `-GSCatalogDirectory`.
- Still required on a clean user account: install the notarized zip, first launch offline (starter), download, relaunch, and Sparkle update. Automated catalogue tests do not replace this check.
- Minimum supported platform: macOS 27 and Apple silicon (also stated in README).

## Open questions

0. **Koïnon in public builds** – decided 2026-12-14, see "Public vs. private content" below.
1. Licence for the code and the derived catalog (public release needs one).
2. Starter catalog contents: is ~50 ly plus Koïnon and bright named stars enough?
3. Minimum macOS: the app targets macOS 27; keep that?
4. (Answered: see "Public vs. private content".)
5. ~~Sparkle feed location~~ – a release asset (`appcast` release), decided 2026-12-18.

## Public vs. private content

Decision: the distributed app and catalog contain **no Koïnon content except
Solen and the nearby stars the Solborna have colonised** (today Alfa Centauri A
and Tau Ceti in `star_chart.json`, affiliation `Solborna`; Alfa Centauri B is
listed with no affiliation and counts as part of the same system).

Koïnon leaks through more than `koinon.json`, so a public build needs:

| Leak | Where | Public build |
|---|---|---|
| Koïnon stars, names, affiliations, homeworld flags | `koinon.json` (356 stars) | Filter to Solborna stars and Solen (`scripts/build_public_koinon.py`) |
| Brightness and visibility from homeworlds | `metadata.sqlite`: `apparent_mag_niva`, `apparent_mag_talashan`, `apparent_mag_kargavagga`, `visible_from` | Drop the columns (keep `apparent_mag_sun`) |
| Catalog shape that reveals the homeworlds | layers `gaia_dr4_homeworld` (14 k), `gaia_dr4_corridor` (84 k), the 1000 pc sphere around Niva, and `layer`/`selection` values naming them | Decide: drop these stars, or keep them but rename layers to neutral names (the dense regions still hint at the locations) |
| Code paths | `Koinon.swift`, homeworld bubbles, Koïnon labels and toggles | Hidden when no private Koïnon data is installed |
| Narrative systems | `data/systems/` (only `sol.planetsystem` today) | Only Sol and Solborna colonies ship |
| PlanetKit / PlanetGen | `PlanetCore/Catalogue.swift` lists Koïnon bodies (Tharam, Ak'dor, Niva, Vitas, Karga Vagga, Selyx 3, Tal'Ashan); both repos are **public** | Already public today; move the Koïnon catalogue out of PlanetKit if it should stay private |

Private Koïnon data then becomes an optional overlay: a separate, non-public
package (`koinon-private.aar`) installed into Application Support on your own
machines, read by the same app. Public and private builds are the same binary.

GitHub note: `henriok/GalaxySimulator` is **private**, and release assets in a
private repo are not downloadable without a token.

Decided 2026-12-14:

- **Dense regions:** the public catalog drops the corridor, homeworld-bubble
  and Niva-sphere stars; only the Sun-centred layers remain.
- **PlanetKit:** the Koïnon bodies move out of the public PlanetKit catalogue
  (issue in `henriok/PlanetKit`); Galaxy Simulator supplies them from the
  private overlay instead.
- **Repository:** `henriok/GalaxySimulator` becomes public after the Koïnon
  data has moved out. Koïnon data is in the git history (3 commits touch
  `data/koinon/`, the Koïnon plan and the Rilani scripts; 44 commits in
  total), so removing the files is not enough. Options, to choose before
  publishing:
  1. rewrite history with `git filter-repo` to drop the Koïnon paths (and
     the homeworld columns/layers if they were committed in catalog builds),
     then force-push; or
  2. publish a fresh repo from a clean snapshot and keep the current one
     private as the archive.
  Recommended: option 2 (no force-push, no risk of a missed path in history).
- The private overlay (Koïnon chart, homeworld layers, narrative systems,
  Rilani tools) moves to a separate private repo, e.g. `henriok/Koinon-data`.

## Order of work

1 → 2 → 3 (app can run from Application Support), 4 (first catalog release), 5 (first public app release), 6 and 7 alongside. Estimated as one longer session for 1–4 and one for 5–6.

## Koïnon as star packs (2026-12-19)

The app bundle and the public catalogs carry no Koïnon world. Koïnon is two ordinary star packs in the library
(Stjärnbibliotek…), replacing the 0.11–0.12 "Tillägg…" content pack:

| Pack | Contents |
|---|---|
| `koinon` – Koïnon – stjärnkartan | The 356 chart stars with the world columns (`affiliation`, `colony_class`, `homeworld`, `description`) and `affiliation_colors`. Solen, α Centauri A/B and Tau Ceti keep their catalogue ids, so they annotate the base catalogue's stars instead of being added |
| `koinon-slice` – handelsstråk och hemvärldar | The Gaia DR4 corridors, homeworld bubbles and homeworld skies (~351k stars) |

| Part | Where |
|---|---|
| Build | `tools/galaxy-pack/koinon_chart.py <version>` from `Koinon-data` → `builds/Library/private/koinon.gspack` |
| Release | `scripts/release_library.sh --publish … builds/Library/private/koinon.gspack` (with the other extra packs) |
| App | World tags in `MergedCatalog.worldTags`, shown by `WorldTags.swift`: inspector rows, labels (Visa världsnamn, ⇧⌘L), the homeworld list and the "Jämn täthet" centres. The old add-on copy (`Application Support/Galaxy Simulator/Packs/koinon`) is removed on launch and the library opens with a hint |
| Guard | `scripts/package_app.sh` runs `scripts/check_public_bundle.sh` on the Release app before zipping |

The 0.10.0 release zip was rebuilt on 2026-12-16 with the public layers (the first upload carried the private chart).
