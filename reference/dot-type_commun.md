# Type de données commun à plusieurs rasters

`terra` écrit par défaut en `FLT4S` (4 octets par pixel). Sur une grande
emprise, une mosaïque de tuiles `INT1U` dépasse alors la limite de 4 Go
d'un GeoTIFF et l'écriture échoue (`cannot write values`). On assemble
donc dans le type des tuiles, ou dans le plus petit type qui les
contient toutes.

## Usage

``` r
.type_commun(rasters)
```

## Arguments

- rasters:

  Liste de SpatRasters lus depuis des fichiers

## Value

Nom de type `terra` ; `"FLT4S"` si un type est inconnu (raster en
mémoire)
