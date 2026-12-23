# Préparer une image SPOT 6-7 pour les modèles Open-Canopy

Reproduit la préparation des auteurs du modèle : fusion de la couleur (6
m) et du panchromatique (1.5 m) par la méthode de Brovey à poids égaux,
puis passage en 8 bits (valeurs bornées à `valeur_max`, ramenées à
0-255).

## Usage

``` r
.preparer_spot(pan, xs, emprise = NULL, valeur_max = 2000)
```

## Arguments

- pan:

  SpatRaster ou chemin, image panchromatique (1 bande, valeurs brutes)

- xs:

  SpatRaster ou chemin, image couleur : Rouge, Vert, Bleu, PIR, valeurs
  brutes, sans retouche

- emprise:

  Emprise à garder (`SpatExtent` ou objet accepté par
  [`terra::ext()`](https://rspatial.github.io/terra/reference/ext.html)),
  dans le CRS des images ; `NULL` pour l'image entière

- valeur_max:

  Valeur brute ramenée à 255 (2000 chez les auteurs)

## Value

SpatRaster 4 bandes (Rouge, Vert, Bleu, PIR), valeurs entières 0-255
