# Prédire la hauteur sur un raster déjà prêt pour le modèle

Partie commune à l'ortho IGN et aux images SPOT : tuilage, inférence,
fondu.

## Usage

``` r
.predire_raster(
  r_1_5m,
  model_path,
  model_name = "pvtv2",
  tile_size = 1000,
  overlap = 200,
  open_canopy_src = NULL,
  progress_callback = NULL
)
```

## Arguments

- r_1_5m:

  SpatRaster 4 bandes (Rouge, Vert, Bleu, PIR) à ~1.5 m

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

## Value

SpatRaster CHM prédit
