# Caler une emprise sur la grille des pixels

Élargit l'emprise au multiple de `res_m` le plus proche, vers
l'extérieur. Sans ce calage, la dernière tuile WMS de chaque ligne a une
résolution légèrement fausse (0.2000001 m) et
[`terra::merge()`](https://rspatial.github.io/terra/reference/merge.html)
la rééchantillonne.

## Usage

``` r
.caler_emprise(bbox, res_m)
```

## Arguments

- bbox:

  c(xmin, ymin, xmax, ymax)

- res_m:

  Résolution en mètres

## Value

c(xmin, ymin, xmax, ymax) calée
