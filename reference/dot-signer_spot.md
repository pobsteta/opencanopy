# Obtenir les adresses de téléchargement des images SPOT

Demande à la passerelle THEIA de signer les adresses, avec la clé
personnelle lue dans `TLD_ACCESS_KEY` et `TLD_SECRET_KEY`. Tout se fait
en R. La clé n'est envoyée qu'en `https://`, sans suivre de redirection,
et n'apparaît dans aucun message.

## Usage

``` r
.signer_spot(urls, adresse = .SIGNATURE_SPOT)
```

## Arguments

- urls:

  Adresses à signer

- adresse:

  Adresse de la passerelle de signature

## Value

Adresses signées, dans l'ordre de `urls`, valables quelques heures, à ne
pas afficher
