# Prédire la hauteur de canopée depuis une image SPOT 6-7

Voie à préférer à
[`pipeline_aoi_to_chm()`](https://pobsteta.github.io/opencanopy/reference/pipeline_aoi_to_chm.md)
: les modèles Open-Canopy ont été appris sur SPOT 6-7. À
Marsannay-la-Côte, face au LiDAR HD de janvier 2025, l'erreur moyenne à
10 m est de 1,8 m avec l'image SPOT d'août 2024, contre 6,2 m avec
l'ortho IGN. Une seule commune a été testée.

## Usage

``` r
predict_chm_from_spot(
  pan = NULL,
  xs = NULL,
  aoi_path = NULL,
  output_dir = file.path(getwd(), "outputs"),
  model_name = "pvtv2",
  model_path = NULL,
  open_canopy_src = NULL,
  valeur_max = 2000,
  annees = NULL,
  mois = 5:9,
  nuages_max = 20,
  progress_callback = NULL
)
```

## Arguments

- pan:

  Chemin de l'image panchromatique (1.5 m) ; `NULL` pour télécharger

- xs:

  Chemin de l'image couleur (6 m ; Rouge, Vert, Bleu, PIR) ; `NULL` pour
  télécharger

- aoi_path:

  Zone d'étude (GeoPackage) ; `NULL` pour l'image entière, déconseillé
  sur une scène complète (60 km de côté). Obligatoire pour télécharger

- output_dir:

  Répertoire de sortie

- model_name:

  "unet" ou "pvtv2"

- model_path:

  Chemin d'un modèle local ; `NULL` pour le télécharger

- open_canopy_src:

  Chemin vers le code source Open-Canopy (facultatif)

- valeur_max:

  Valeur brute ramenée à 255 (2000 chez les auteurs)

- annees, mois, nuages_max:

  Choix de l'image à télécharger, voir
  [`download_spot_for_aoi()`](https://pobsteta.github.io/opencanopy/reference/download_spot_for_aoi.md)

- progress_callback:

  Fonction appelée à chaque étape ; `NULL` pour rien

## Value

SpatRaster de hauteur (m) à 1.5 m, aussi écrit dans `chm_spot_1_5m.tif`

## Details

Sans `pan` ni `xs`, l'image est cherchée et téléchargée pour la zone par
[`download_spot_for_aoi()`](https://pobsteta.github.io/opencanopy/reference/download_spot_for_aoi.md).
Avec ses propres images, en prendre une d'été et **ne modifier ni les
couleurs ni le nombre de bits**.

La carte ne permet pas de découper les houppiers, et les peuplements de
plus de 20 m restent sous-estimés.

## Examples

``` r
if (FALSE) { # \dontrun{
# L'image est téléchargée
predict_chm_from_spot(aoi_path = "foret.gpkg", annees = 2024)

# Avec ses propres images
predict_chm_from_spot("spot_20240824_pan.tif", "spot_20240824_xs.tif",
                      aoi_path = "foret.gpkg")
} # }
```
