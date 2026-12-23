# Chercher les images SPOT 6-7 qui couvrent une zone

Consulte le catalogue DINAMIS, sans connexion, et classe les images :
année la plus récente d'abord, puis la moins nuageuse.

## Usage

``` r
.chercher_spot(zone, annees = NULL, mois = 5:9, nuages_max = 20)
```

## Arguments

- zone:

  Objet sf ou sfc en Lambert-93

- annees:

  Années acceptées ; `NULL` pour toutes

- mois:

  Mois acceptés

- nuages_max:

  Couverture nuageuse maximale de la scène entière, en %

## Value

data.frame : id, date, nuages, ms, pan (adresses non signées)
