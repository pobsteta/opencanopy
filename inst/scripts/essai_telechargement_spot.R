# Essai réel du téléchargement SPOT, hors de la suite de tests (réseau et clé
# THEIA nécessaires : TLD_ACCESS_KEY et TLD_SECRET_KEY dans ~/.Renviron).
#
#   Rscript inst/scripts/essai_telechargement_spot.R
#
# Python est rendu introuvable. La clé n'est jamais affichée : le script dit
# seulement « trouvée » ou « absente » après avoir fouillé ce qu'il a produit.

Sys.setenv(RETICULATE_PYTHON = "/chemin/absent/python")
if (!nzchar(Sys.getenv("TLD_ACCESS_KEY")) || !nzchar(Sys.getenv("TLD_SECRET_KEY"))) {
  cat("Clé THEIA absente : essai non fait.\n")
  quit(status = 2)
}
# Dans le dépôt, le code du dépôt ; sinon le paquet installé
if (file.exists("DESCRIPTION")) {
  pkgload::load_all(".", quiet = TRUE)
} else {
  library(opencanopy)
}

dossier <- tempfile("essai_spot_")
dir.create(dossier)
zone <- file.path(dossier, "zone.gpkg")
sf::st_write(sf::st_sf(geometry = sf::st_as_sfc(sf::st_bbox(
  c(xmin = 848000, ymin = 6688000, xmax = 848600, ymax = 6688600), crs = 2154))),
  zone, quiet = TRUE)

dit <- character()
garder <- function(x) {
  dit <<- c(dit, conditionMessage(x))
  cat(conditionMessage(x))
}
debut <- Sys.time()
img <- withCallingHandlers(
  download_spot_for_aoi(zone, dossier),
  message = function(m) {
    garder(m)
    invokeRestart("muffleMessage")
  },
  warning = function(w) garder(w))
duree <- as.numeric(difftime(Sys.time(), debut, units = "secs"))

cat("\nScène :", img$id, "- date :", format(img$date), "\n")
infos <- character()
for (f in c(img$pan, img$xs)) {
  r <- terra::rast(f)
  cat(basename(f), ":", terra::ncol(r), "x", terra::nrow(r), "pixels, résolution",
      paste(signif(terra::res(r), 4), collapse = " x "), "m,", terra::nlyr(r),
      "bande(s)\n")
  infos <- c(infos, utils::capture.output(terra::describe(f)),
             sf::gdal_utils("info", f, quiet = TRUE))
}
cat("Durée :", round(duree, 1), "s\n")
cat("Python démarré par reticulate :",
    reticulate::py_available(initialize = FALSE), "\n")

# Fouille des fichiers (octets), messages et métadonnées
fichiers <- list.files(dossier, recursive = TRUE, full.names = TRUE, all.files = TRUE)
texte <- paste(c(dit, infos, unlist(format(img))), collapse = "\n")
present <- function(motif) {
  m <- charToRaw(motif)
  dans <- function(octets) length(grepRaw(m, octets, fixed = TRUE)) > 0
  dans(charToRaw(texte)) ||
    any(vapply(fichiers, function(f) dans(readBin(f, "raw", file.size(f))), TRUE))
}
verdict <- function(x) if (x) "trouvée" else "absente"
cat("Fichiers fouillés :", length(fichiers), "\n")
cat("Clé d'accès :", verdict(present(trimws(Sys.getenv("TLD_ACCESS_KEY")))), "\n")
cat("Clé secrète :", verdict(present(trimws(Sys.getenv("TLD_SECRET_KEY")))), "\n")
cat("Signature d'adresse :",
    verdict(present("X-Amz-Signature") || present("X-Amz-Credential")), "\n")
cat("Sortie :", dossier, "\n")
