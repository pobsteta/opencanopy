# Rapprocher les couleurs de l'ortho IGN de celles des images SPOT

Chaque bande est décalée et mise à l'échelle pour que la végétation de
la zone (NDVI \> `seuil_ndvi`) ait la moyenne et l'écart-type des forêts
sur SPOT. La même transformation vaut pour toute la zone : elle ne crée
pas de limite entre tuiles.

## Usage

``` r
.corriger_couleurs_spot(r, couleurs = .couleurs_vegetation(r))
```

## Arguments

- r:

  SpatRaster 4 bandes (Rouge, Vert, Bleu, PIR), déjà à ~1.5 m

- couleurs:

  Résultat de
  [`.couleurs_vegetation()`](https://pobsteta.github.io/opencanopy/reference/dot-couleurs_vegetation.md),
  calculé si `NULL`

## Value

SpatRaster corrigé, borné à 0-255 ; `r` inchangé, avec un avertissement,
si la végétation est insuffisante

## Details

**Ce que la correction ne fait pas** : elle améliore la structure de la
carte (coutures, contrastes entre peuplements), pas la hauteur absolue.
À Marsannay-la-Côte (forêt basse), la corrélation avec le LiDAR HD passe
de 0,41 à 0,71 mais le biais passe de +3,3 à +7,4 m. Un recalage sur
LiDAR reste nécessaire.
