# Télécharger l'image SPOT 6-7 d'une zone

Cherche dans le catalogue ouvert DINAMIS une image d'été qui couvre
toute la zone, puis ne télécharge que la partie utile : panchromatique
(1.5 m) et couleur (6 m), en valeurs brutes. Par défaut, l'année la plus
récente, et dans cette année l'image la moins nuageuse.

## Usage

``` r
download_spot_for_aoi(
  aoi_path,
  output_dir = file.path(getwd(), "outputs"),
  annees = NULL,
  mois = 5:9,
  nuages_max = 20,
  marge = 250
)
```

## Arguments

- aoi_path:

  Zone d'étude (GeoPackage)

- output_dir:

  Répertoire de sortie

- annees:

  Années acceptées, par exemple `2022:2024` ; `NULL` pour toutes

- mois:

  Mois acceptés (mai à septembre : arbres en feuilles)

- nuages_max:

  Couverture nuageuse maximale de la scène, en %

- marge:

  Largeur ajoutée autour de la zone, en mètres

## Value

Liste : `pan` et `xs` (chemins), `date`, `nuages`, `id`

## Details

La première fois, un lien s'affiche : il faut l'ouvrir et se connecter à
DINAMIS (compte gratuit). Cette connexion passe par le module Python
`teledetection`, à installer dans l'env `open_canopy`
(`pip install teledetection`, Python 3.10 ou plus).

Le taux de nuages est celui de la scène entière (60 km de côté) :
vérifier à l'œil qu'aucun nuage ne couvre la zone. Une zone à cheval sur
deux scènes n'est pas traitée.

## Examples

``` r
if (FALSE) { # \dontrun{
img <- download_spot_for_aoi("foret.gpkg", annees = 2024)
terra::plotRGB(terra::rast(img$xs), stretch = "lin")
} # }
```
