# Répertoire et fichier temporaires
dossier_temp <- function() {
  d <- tempfile("oc-test-")
  dir.create(d)
  d
}
fichier_temp <- function() tempfile(fileext = ".tif")
