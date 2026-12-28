# Hauteur moyenne par hectare tirée d'AlphaEarth, face au LiDAR HD (mission 366,
# critère 3 de la spec). Étude : rien du paquet ne change.
#
#   nice -n 15 Rscript inst/scripts/controle_alphaearth.R
#
# Depuis la racine du dépôt. Relit (sans les modifier) les cartes de la mission
# 363, télécharge AlphaEarth (réseau). Paquets propres à ce script :
# alphaearthnemeton et ranger. Chaque forêt finie est gardée dans
# ~/.cache/nemetonplateforme/m366/ : une relance reprend où elle en était.

suppressMessages({
  library(terra)
  library(sf)
})
source("inst/scripts/controle_hauteurs_calcul.R")
source("inst/scripts/controle_alphaearth_calcul.R")

M363 <- path.expand("~/.cache/nemetonplateforme/m363/calcul")
CACHE <- path.expand("~/.cache/nemetonplateforme/m366")
ETUDE <- "docs/etudes"

# Les six forêts de la 363 et l'année de leur image SPOT
FORETS <- data.frame(
  foret = c("Bercé", "Morvan", "Landes", "Ventoux", "Chartreuse", "Aigoual"),
  annee = c(2023, 2023, 2023, 2022, 2021, 2021))

# Table des hectares d'une forêt, sur la zone comptée de la 363
preparer <- function(f) {
  nom <- chartr("é", "e", tolower(f$foret))
  sortie <- file.path(CACHE, "hectares", paste0(nom, ".csv"))
  if (file.exists(sortie)) return(read.csv(sortie))
  dossier <- file.path(M363, nom)
  zone <- st_read(file.path(dossier, "zone.gpkg"), quiet = TRUE)
  coin <- st_bbox(zone)[c("xmin", "ymin")]
  x0 <- coin[[1]]
  y0 <- coin[[2]]
  ref15 <- grille(x0, y0, 1.5)

  brut <- rast(file.path(dossier, "mnh05.tif"))
  crs(brut) <- "EPSG:2154"
  brut <- ifel(brut < -100 | brut > 80, NA, clamp(brut, lower = 0))
  ref <- resample(reference_15m(brut), ref15, method = "near")
  sur_grille <- function(r) project(r, ref15, method = "bilinear")
  fs <- rast(file.path(dossier, paste0("formspot_", f$annee, ".tif")))
  cartes <- list(SPOT = sur_grille(rast(file.path(dossier, "chm_spot.tif"))),
                 FORMSpoT = sur_grille(subst(fs, 65535, NA) / 10))
  # la carte de printemps a aussi borné la zone comptée de la 363
  printemps <- file.path(dossier, "chm_printemps.tif")
  if (file.exists(printemps)) cartes$printemps <- sur_grille(rast(printemps))

  bd <- readRDS(file.path(dossier, "bdforet.rds"))
  bd <- bd[!grepl("^(Lande|Formation herbac)", bd$tfv), ]
  dans <- function(g) {
    if (is.null(g) || nrow(g) == 0) return(init(ref15, 0))
    rasterize(vect(g), ref15, field = 1, background = 0)
  }
  masque <- ifel(dans(bd) == 1 &
                   dans(readRDS(file.path(dossier, "bati.rds"))) == 0 &
                   dans(readRDS(file.path(dossier, "eau.rds"))) == 0, 1, NA)
  masque <- ifel(is.na(ref), NA, masque)
  tous <- pixels_communs(c(list(ref = ref), cartes), masque)

  aef <- alphaearthnemeton::aef_fetch(zone, years = f$annee, crs = 2154,
                                      cache_dir = file.path(CACHE, "aef"))
  stopifnot(nlyr(aef) == 64)
  aef <- resample(aef, ref15, method = "near")
  aef <- mask(aef, tous$ref)
  trous <- sum(!is.na(values(tous$ref))) -
    min(colSums(!is.na(values(aef))))
  if (trous > 0) stop(f$foret, " : ", trous, " pixels comptés sans AlphaEarth")

  g <- grille(x0, y0, 100)
  v <- lapply(tous[c("ref", "SPOT", "FORMSpoT")],
              function(r) values(moyenner(r, g))[, 1])
  bandes <- values(moyenner(aef, g))
  xy <- xyFromCell(g, seq_len(ncell(g)))
  h <- data.frame(foret = f$foret, xr = xy[, 1] - x0, yr = xy[, 2] - y0,
                  v, bandes, check.names = FALSE)
  h <- h[!is.na(h$ref), ]
  stopifnot(!anyNA(h))
  dir.create(dirname(sortie), recursive = TRUE, showWarnings = FALSE)
  provisoire <- paste0(sortie, ".part")
  write.csv(h, provisoire, row.names = FALSE)
  stopifnot(file.rename(provisoire, sortie))
  read.csv(sortie)
}

d <- do.call(rbind, lapply(seq_len(nrow(FORETS)),
                           function(i) preparer(FORETS[i, ])))

sorties <- list()
for (cas in c("A", "B")) {
  plis <- if (cas == "A") plis_foret(d) else plis_moitie(d)
  p <- valider(d, plis)
  res <- resumer(p)
  ic <- do.call(rbind, lapply(intersect(METHODES, names(p)),
                              function(m) ic_blocs(p, m)))
  i <- match(paste(res$foret, res$methode), paste(ic$foret, ic$methode))
  sorties[[cas]] <- cbind(cas = cas, res, ic_bas = ic$bas[i],
                          ic_haut = ic$haut[i])
}
res <- do.call(rbind, sorties)

# Contre-épreuve : hauteurs d'apprentissage mélangées, vingt tirages
# (chaque tirage est gardé ; supprimer le cache m366 pour tout recalculer)
melanges <- vapply(1:20, function(g) {
  garde <- file.path(CACHE, "melange", paste0(g, ".rds"))
  if (file.exists(garde)) return(readRDS(garde))
  r <- resumer(valider(d, plis_foret(d), avec_ridge = FALSE, melange = g),
               "AlphaEarth")
  v <- r$mae[r$foret == "Ensemble"]
  dir.create(dirname(garde), recursive = TRUE, showWarnings = FALSE)
  saveRDS(v, paste0(garde, ".part"))
  stopifnot(file.rename(paste0(garde, ".part"), garde))
  v
}, 0)

num <- vapply(res, is.numeric, TRUE)
arrondi <- res
arrondi[num] <- round(res[num], 3)
dir.create(ETUDE, showWarnings = FALSE, recursive = TRUE)
write.csv(arrondi, file.path(ETUDE, "366-alphaearth.csv"), row.names = FALSE)

print(arrondi, row.names = FALSE)
print(verdict(res[res$cas == "A", ]), row.names = FALSE)
cat(sprintf("Contre-épreuve (mélange) : moyenne %.3f m, de %.3f à %.3f m\n",
            mean(melanges), min(melanges), max(melanges)))
