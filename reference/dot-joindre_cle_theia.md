# Joindre la clé THEIA à la demande de signature

Seule fonction qui lit la clé : aucune variable ne la garde ailleurs.

## Usage

``` r
.joindre_cle_theia(req)
```

## Arguments

- req:

  Requête httr2

## Value

La requête, avec la clé en en-têtes masqués
