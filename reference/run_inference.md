# Pipeline d'inférence complet sur un raster

Pipeline d'inférence complet sur un raster

## Usage

``` r
run_inference(
  rvb,
  irc,
  model_path,
  model_name = "pvtv2",
  tile_size = 1000,
  overlap = 200,
  open_canopy_src = NULL,
  progress_callback = NULL,
  couleurs = c("brutes", "spot")
)
```

## Arguments

- rvb:

  SpatRaster ortho RVB (0.20m, 3 bandes)

- irc:

  SpatRaster ortho IRC (0.20m, 3 bandes)

- model_path:

  Chemin du modèle .ckpt

- model_name:

  "unet" ou "pvtv2"

- tile_size:

  Taille des tuiles en mètres

- overlap:

  Chevauchement entre tuiles en mètres (fondu au recollement)

- open_canopy_src:

  Chemin vers le code source Open-Canopy (pour PVTv2)

- progress_callback:

  Fonction appelée à chaque étape ; `NULL` pour rien

- couleurs:

  `"brutes"` ou `"spot"`, voir
  [`pipeline_aoi_to_chm()`](https://pobsteta.github.io/opencanopy/reference/pipeline_aoi_to_chm.md)

## Value

SpatRaster CHM prédit
