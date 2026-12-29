# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working
with code in this repository.

## Project

R package `opencanopy` that adapts the **Open-Canopy** pre-trained
models (UNet/SMP and PVTv2/timm, originally trained on SPOT 6-7 imagery
at 1.5 m) to run on **IGN BD ORTHO®** aerial photography at 0.20 m. The
end-to-end goal is a canopy height model (CHM) raster for an arbitrary
AOI.

End-user workflow is typically: provide an AOI as a GeoPackage →
download IGN ortho via WMS → resample → run inference in Python (via
reticulate) → export CHM TIFFs.

The package language (code, identifiers, comments, user-facing messages)
is **French**. Preserve that convention.

## Common commands

All commands assume the repo root as working directory.

``` bash
# End-to-end smoke test (CLI entry point)
Rscript inst/scripts/test_pipeline_aoi.R                            # uses data/aoi.gpkg, pvtv2
Rscript inst/scripts/test_pipeline_aoi.R path/to/aoi.gpkg unet      # custom AOI + model

# Regenerate man/ from roxygen comments — NEVER devtools::document(), see below
Rscript -e 'roxygen2::roxygenise(roclets = "rd")'

# Install the package locally
R CMD INSTALL .
# or: Rscript -e 'devtools::install()'

# R CMD check (data/ and outputs/ are in .Rbuildignore)
R CMD build . && R CMD check opencanopy_*.tar.gz

# Tests (testthat is declared in Suggests but no tests/ directory is checked in yet)
Rscript -e 'devtools::test()'
```

### Running from an R session (interactive)

The four `R/` files are designed to be
[`source()`](https://rdrr.io/r/base/source.html)’d directly — they are
not just package code, they are also callable as scripts. See
`README.md` for the high-level API
([`pipeline_aoi_to_chm()`](https://pobsteta.github.io/opencanopy/reference/pipeline_aoi_to_chm.md),
[`predict_chm_from_ign()`](https://pobsteta.github.io/opencanopy/reference/predict_chm_from_ign.md),
[`compute_ndvi()`](https://pobsteta.github.io/opencanopy/reference/compute_ndvi.md),
…).

### Python/conda environment

Inference requires a conda env named **`open_canopy`** with: `torch`,
`torchvision`, `numpy`, `rasterio`, `segmentation-models-pytorch`,
`timm`. `reticulate` auto-detects it via `conda_list()`, `CONDA_PREFIX`,
or a pre-activated Python on `PATH` (see
`inst/scripts/test_pipeline_aoi.R` for the detection chain).

## Architecture

### Four-stage R pipeline (`R/0{1..4}_*.R`)

The numbering is the data-flow order, not just filename sorting:

1.  **`download_open_canopy.R`** — acquisition. Hugging Face dataset
    download (native `hfhub` preferred, Python `huggingface_hub`
    fallback), IGN WMS download (`data.geopf.fr/wms-r`), loading `.jp2`
    ortho, resampling ortho IGN (0.20 m) → SPOT grid (1.5 m) with
    `aggregate(fact = 8)`.
2.  **`analyse_open_canopy.R`** — spectral indices (NDVI, GNDVI, SAVI,
    NDWI) from the IRC ortho (bands PIR/R/V), vegetation masks,
    multi-panel plots, zonal stats, NDVI × CHM cross-tabulation.
3.  **`prediction_open_canopy.R`** — inference. Sets up the conda env,
    downloads pretrained checkpoints from HF (auto-discovers the
    checkpoint filename via the HF API in
    [`find_checkpoint_name()`](https://pobsteta.github.io/opencanopy/reference/find_checkpoint_name.md)),
    tiles/stitches for inference, calls Python via `reticulate`,
    upsamples the 1.5 m CHM back to 0.20 m.
4.  **`pipeline_aoi_to_chm.R`** — orchestration.
    `pipeline_aoi_to_chm("aoi.gpkg")` glues the above: AOI → Lambert-93
    reprojection → tiled WMS download (`WMS_MAX_PX = 4096`) → RVB+IRC
    combination into 4-band (R, G, B, NIR) → aggregation → Python
    inference → mosaic → CHM TIFFs + indices (NDVI/GNDVI/SAVI/NDWI) +
    masked CHM + recap PDF (3×3 panels).

`NAMESPACE` is grouped by source file (see comments) — keep that
grouping when adding exports.

### R ↔︎ Python bridge

- `reticulate::use_condaenv("open_canopy", required = TRUE)` is the
  canonical way; the test script has fallback detection for RStudio
  launched outside the conda env.
- UNet checkpoints load directly via `segmentation_models_pytorch`.
- PVTv2 requires extra code from the upstream repo. This is handled in
  two ways:
  1.  Preferred: **embedded standalone module** at
      `inst/python/timmnet_standalone.py` — vendored minimal subset of
      `fajwel/Open-Canopy` (`timmNet`, `SimpleSegmentationHead`,
      `infer_output`, `set_first_layer`). This avoids cloning the
      upstream repo.
  2.  Fallback:
      [`download_open_canopy_src()`](https://pobsteta.github.io/opencanopy/reference/download_open_canopy_src.md)
      clones the upstream repo on demand (see `OPEN_CANOPY_SRC` config
      in `04_*.R`).

### Model contract — do not break these invariants

These are stated at the top of `R/pipeline_aoi_to_chm.R` and the recent
commit history (e.g. `9687201 "remove incorrect input normalization"`)
confirms they have already bitten:

- **Input:** 4 channels in order **R, G, B, NIR** (SPOT 6-7 order).
- **No normalization.** The model expects **raw pixel values**, not 0–1
  or mean/std normalized inputs. Earlier versions normalized and
  produced wrong predictions.
- **Targets stored as decimetres / 10** in the Open-Canopy dataset; the
  model outputs metres directly.
- **Checkpoint layout:** PyTorch Lightning, weights prefixed with
  `net.seg_model.` — strip this prefix when loading into a bare
  `smp.Unet` / `timmNet`.
- **Resampling factor is 8** (0.20 m → 1.5 m ≈ ×7.5, rounded up to 8).
  Pre-agg with `terra::aggregate(fact = 8, fun = "mean")`; post-disagg
  with `disagg(fact = 8)` if you want CHM at native IGN resolution.

### Geospatial conventions

- All AOI inputs are reprojected to **Lambert-93 (EPSG:2154)** before
  any WMS call — IGN layers are served in L93.
- WMS layer names are millésime-aware:
  [`ign_layer_name()`](https://pobsteta.github.io/opencanopy/reference/ign_layer_name.md)
  in `04_*.R` appends the year (`ORTHOIMAGERY.ORTHOPHOTOS2024`,
  `ORTHOIMAGERY.ORTHOPHOTOS.IRC.2024`); `NULL` means “most recent”.
- Any AOI \> ~25 km² will take a long time (multi-tile WMS + tiled
  inference); the test script warns but does not abort.

### Outputs

`outputs/` is gitignored. Expect: `ortho_rvb.tif`, `ortho_irc.tif`,
`ndvi.tif`, `chm_predicted_1_5m.tif`, `chm_predicted_0_2m.tif`,
`resultats_aoi.pdf`.

## Notes for edits

- The code base is flat (no sub-modules in `R/`). Function-level docs
  are roxygen2.
- **Never run `devtools::document()`.** Despite its
  `# Generated by roxygen2` header, `NAMESPACE` is maintained **by
  hand** — no roxygen block carries `@export`, so `document()` silently
  drops all 44 `export()` lines and breaks the package. Regenerate docs
  with `roxygen2::roxygenise(roclets = "rd")`, which only writes `man/`
  and leaves `NAMESPACE` alone. When adding an exported function, add
  its `export()` line to `NAMESPACE` by hand, in the block for its
  source file.
- `man/` is checked in and pkgdown needs it: every exported function
  must have a roxygen block *and* an entry in the `reference:` section
  of `_pkgdown.yml`; every internal function with a roxygen block must
  carry `@keywords internal`, or
  [`pkgdown::check_pkgdown()`](https://pkgdown.r-lib.org/reference/check_pkgdown.html)
  fails on “topics missing from index”. Run that check before pushing
  doc changes.
- HF auth: `Sys.setenv(HF_TOKEN = "hf_...")` is read by both the `hfhub`
  R path and the Python fallback.
- Recent work has focused on (a) switching HF downloads to the R-native
  `hfhub` path (commit `343847c`), (b) Windows symlink warnings in
  [`.resolve_hf_path()`](https://pobsteta.github.io/opencanopy/reference/dot-resolve_hf_path.md)
  (`fc6427d`), and (c) downsampling before RStudio preview (`d4634b1`) —
  keep these fixes in mind when touching the download / display code.

## Versions et publication

- Numéro **`AAAA.M.N`** : mois sans zéro, N repart à 1 chaque mois
  (dernier tag du mois + 1). Le tag est `vAAAA.M.N`.
- **Seule source de vérité : `Version:` dans `DESCRIPTION`.** La version
  du commit tagué est celle du tag.
- Entre deux versions : **`AAAA.M.N.9000`**, N étant la dernière version
  publiée, jamais `.9001`. `1.1.0.9000` reste jusqu’à la première
  version calendaire.
- **Une fusion ne publie rien** tant que la version porte 9000, et on ne
  pose ni tag ni release à la main.
- **Publier** : fusionner une PR qui pose la version stable dans
  `DESCRIPTION` et l’entrée `# opencanopy AAAA.M.N` en tête de
  `NEWS.md`. Après les CI vertes, `release.yml` pose le tag et la
  release, une seule fois. Revenir ensuite à `AAAA.M.N.9000` (entrée
  `# opencanopy (développement)`).
- La CI échoue si la forme est mauvaise ou si une version stable diffère
  de l’entrée en tête de `NEWS.md` :
  `sh .github/scripts/version.sh verifier` (tests :
  `sh .github/scripts/test-version.sh`).

## Méthode

Ce dépôt suit la méthode de l’Impératrice (plugin `imperatrice`),
pilotée par l’orchestrateur de nemetonplateforme. Missions dans
`pilotage/missions/`, avancement dans `pilotage/kanban.md`, mémoire dans
`pilotage/journal.md` (ajout seul). Commande de tests :
`.claude/test-command`.
