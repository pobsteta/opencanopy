# Obtenir les adresses de téléchargement des images SPOT

DINAMIS demande une connexion personnelle. Elle est gérée par le module
Python officiel `teledetection` : au premier appel, un lien s'affiche, à
ouvrir dans un navigateur. opencanopy ne voit ni mot de passe ni clé.

## Usage

``` r
.signer_spot(urls)
```

## Arguments

- urls:

  Adresses à signer

## Value

Adresses signées, valables quelques heures, à ne pas afficher

## Details

La session est gardée dans un dossier propre à opencanopy, pour ne pas
reprendre une ancienne clé ; `TLD_CONFIG_DIR` permet d'en choisir un
autre.
