# Python déjà lancé par reticulate, sans en lancer un

[`reticulate::py_config()`](https://rstudio.github.io/reticulate/reference/py_config.html)
démarre Python s'il ne l'est pas : l'appeler avant
[`use_python()`](https://rstudio.github.io/reticulate/reference/use_python.html)
lie la session au Python par défaut (un env `uv` temporaire avec les
versions récentes de reticulate), et ce choix est définitif.

## Usage

``` r
.python_deja_lance()
```

## Value

Chemin du Python lancé, ou `""`
