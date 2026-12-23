# Statistiques de couleur de la végétation d'une image 4 bandes

Statistiques de couleur de la végétation d'une image 4 bandes

## Usage

``` r
.couleurs_vegetation(r, seuil_ndvi = 0.15)
```

## Arguments

- r:

  SpatRaster 4 bandes (Rouge, Vert, Bleu, PIR), déjà à ~1.5 m

- seuil_ndvi:

  NDVI au-dessus duquel un pixel compte comme végétation

## Value

Liste `moyenne`, `ecart_type` (4 valeurs) et `part` (part des pixels
valides en végétation) ; `NULL` s'il y a moins de 1000 pixels de
végétation
