# Pipeline complet : AOI → Ortho IGN → CHM prédit

Pipeline complet : AOI → Ortho IGN → CHM prédit

## Usage

``` r
pipeline_aoi_to_chm(
  aoi_path,
  output_dir = file.path(getwd(), "outputs"),
  model_name = "pvtv2",
  model_path = NULL,
  open_canopy_src = NULL,
  res_m = RES_IGN,
  millesime_ortho = MILLESIME_ORTHO,
  millesime_irc = MILLESIME_IRC,
  ndvi_threshold = 0.25,
  ndwi_threshold = 0.2,
  progress_callback = NULL,
  reutiliser_tuiles = TRUE,
  couleurs = c("brutes", "spot")
)
```

## Arguments

- aoi_path:

  Chemin vers le fichier aoi.gpkg

- output_dir:

  Répertoire de sortie

- model_name:

  "unet" ou "pvtv2"

- model_path:

  Chemin local vers un checkpoint .ckpt (optionnel, sinon téléchargé
  depuis HuggingFace)

- open_canopy_src:

  Chemin vers le code source Open-Canopy (optionnel, le module embarqué
  timmnet_standalone est utilisé par défaut)

- res_m:

  Résolution de téléchargement IGN (0.2m par défaut)

- millesime_ortho:

  Millésime ortho RVB (NULL = plus récent)

- millesime_irc:

  Millésime IRC (NULL = plus récent)

- ndvi_threshold:

  Seuil NDVI au-dessus duquel une cellule est végétale

- ndwi_threshold:

  Seuil NDWI au-dessous duquel une cellule n'est pas de l'eau

- progress_callback:

  Fonction appelée à chaque étape avec une liste décrivant l'avancement
  ; `NULL` pour ne rien émettre

- reutiliser_tuiles:

  Par défaut (`TRUE`), une relance garde les ortho et les tuiles WMS
  déjà présentes dans `output_dir` ; `FALSE` retélécharge tout

- couleurs:

  `"brutes"` (défaut) donne l'ortho telle quelle au modèle ; `"spot"`
  rapproche ses couleurs de celles des images SPOT, ce qui supprime les
  sauts entre tuiles mais surestime les hauteurs (à recaler sur LiDAR)

## Value

Liste avec tous les résultats
