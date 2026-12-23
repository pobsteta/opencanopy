# Lire à distance la partie utile d'une image SPOT

Seule la zone est lue, pas la scène entière. Les valeurs restent brutes.

## Usage

``` r
.extraire_spot(url, sortie, emprise)
```

## Arguments

- url:

  Adresse signée

- sortie:

  Fichier GeoTIFF à écrire

- emprise:

  bbox en Lambert-93

## Value

`sortie`
