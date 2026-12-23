# Alerter quand les couleurs s'éloignent de celles des images SPOT

Les modèles Open-Canopy lisent les valeurs brutes des pixels. Sur
l'ortho IGN, les forêts sont deux à quatre fois plus claires dans le
visible que sur SPOT : les hauteurs prédites sautent alors d'une tuile à
l'autre.

## Usage

``` r
.alerter_couleurs(couleurs, rapport_max = 1.5)
```

## Arguments

- couleurs:

  Résultat de
  [`.couleurs_vegetation()`](https://pobsteta.github.io/opencanopy/reference/dot-couleurs_vegetation.md)

- rapport_max:

  Rapport de clarté (rouge, vert, bleu) toléré

## Value

`TRUE` si l'alerte a été émise, `FALSE` sinon (invisible)
