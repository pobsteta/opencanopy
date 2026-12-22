# Relire une tuile WMS déjà téléchargée, si elle est encore valable

Une tuile n'est gardée que si la couche notée à côté d'elle (fichier
`.couche`) est celle demandée, si son emprise (à un demi-pixel près), sa
résolution, ses 3 bandes et son type `INT1U` sont ceux attendus, et si
tous ses pixels se lisent sans erreur ni avertissement.

## Usage

``` r
.lire_tuile_existante(fichier, bbox, layer, res_m)
```

## Arguments

- fichier:

  Chemin de la tuile

- bbox:

  c(xmin, ymin, xmax, ymax) attendue, en Lambert-93

- layer:

  Couche WMS attendue

- res_m:

  Résolution attendue en mètres

## Value

SpatRaster, ou `NULL` si la tuile doit être téléchargée
