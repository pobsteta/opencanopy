# Contrôle des hauteurs SPOT face au LiDAR HD (mission 363, lot 2 de la spec).
#
#   nice -n 15 Rscript inst/scripts/controle_hauteurs.R [forêt ...]   # calcul
#   Rscript inst/scripts/controle_hauteurs.R rapport                  # tableaux
#
# Depuis la racine du dépôt. Réseau, clé THEIA (~/.Renviron) et environnement
# Python open_canopy nécessaires. Chaque étape finie est gardée dans
# ~/.cache/nemetonplateforme/m363/calcul/ : une relance reprend où elle en était.

suppressMessages(pkgload::load_all(".", quiet = TRUE))
library(terra)
library(sf)
source("inst/scripts/controle_hauteurs_calcul.R")

CACHE <- path.expand("~/.cache/nemetonplateforme/m363/calcul")
ETUDE <- "docs/etudes"

# Carrés de 2 km (coin sud-ouest, Lambert-93), dates fixées par la fiche ;
# date_lidar : milieu de la période de vol. Fordead est hors score (spec) : cas
# d'essai à part, carré autour de la tuile du brief du 18 septembre 2026.
FORETS <- data.frame(
  foret = c("Bercé", "Morvan", "Landes", "Ventoux", "Chartreuse", "Aigoual", "Fordead"),
  x = c(504000, 778000, 399000, 879000, 917000, 745000, 840600),
  y = c(6748000, 6688000, 6345000, 6339000, 6473000, 6335000, 6902800),
  image = c("2023-08-10", "2023-09-26", "2023-06-24", "2022-06-17",
            "2021-08-15", "2021-08-14", "2024-06-07"),
  lidar = c("2024-01-11", "2024-02-06", "2023-09-23", "2022-05-24",
            "2021-08-12", "2021-07-06", "2024-11-30"),
  printemps = c(NA, NA, "2024-04-12", NA, NA, "2022-04-05", NA))
HORS_SCORE <- "Fordead"
# Tuile où le modèle rendait 0 m avec l'ortho IGN
TUILE_FORDEAD <- c(841233, 842052, 6903400, 6904219)

FORMSPOT <- paste0("https://s3-data.meso.umontpellier.fr/sm1-gdc-ext/FORMSpoT/",
                   "%d/full_%d.vrt")

# Une étape : faite seulement si son fichier manque, écrit d'un seul coup
etape <- function(fichier, faire) {
  if (!file.exists(fichier)) {
    debut <- Sys.time()
    provisoire <- file.path(dirname(fichier), paste0("part_", basename(fichier)))
    unlink(provisoire)
    faire(provisoire)
    stopifnot(file.rename(provisoire, fichier))
    message(sprintf("== %s : %.0f s", basename(fichier),
                    as.numeric(difftime(Sys.time(), debut, units = "secs"))))
  }
  fichier
}

telecharger <- function(url, sortie) {
  curl::curl_download(url, sortie, handle = curl::new_handle(timeout = 600))
}

mnh <- function(f, dossier) etape(file.path(dossier, "mnh05.tif"), function(s) {
  telecharger(paste0(
    "https://data.geopf.fr/wms-r?SERVICE=WMS&VERSION=1.3.0&REQUEST=GetMap",
    "&LAYERS=IGNF_LIDAR-HD_MNH_ELEVATION.ELEVATIONGRIDCOVERAGE.LAMB93",
    "&FORMAT=image/geotiff&STYLES=&CRS=EPSG:2154&BBOX=",
    paste(format(c(f$x, f$y, f$x + 2001, f$y + 2001), scientific = FALSE,
                 trim = TRUE), collapse = ","),
    "&WIDTH=4002&HEIGHT=4002"), s)
})

wfs <- function(f, dossier, couche, nom) {
  etape(file.path(dossier, paste0(nom, ".rds")), function(s) {
    lots <- list()
    debut <- 0
    repeat {
      u <- paste0(
        "https://data.geopf.fr/wfs/ows?SERVICE=WFS&VERSION=2.0.0",
        "&REQUEST=GetFeature&TYPENAMES=", couche,
        "&OUTPUTFORMAT=application/json&SRSNAME=EPSG:2154&COUNT=1000",
        "&STARTINDEX=", debut, "&BBOX=",
        paste(c(f$x, f$y, f$x + 2001, f$y + 2001), collapse = ","), ",EPSG:2154")
      j <- tempfile(fileext = ".geojson")
      telecharger(u, j)
      n <- length(jsonlite::fromJSON(j, simplifyVector = FALSE)$features)
      if (n > 0) lots[[length(lots) + 1]] <- st_read(j, quiet = TRUE)
      if (n < 1000) break
      debut <- debut + 1000
    }
    geo <- do.call(rbind, lapply(lots, function(l) {
      l <- l[, intersect(c("tfv", "essence"), names(l))]
      st_set_crs(st_zm(l), 2154)
    }))
    saveRDS(geo, s)
  }) |> readRDS()
}

# Carte SPOT par la fonction publique, sur la scène de la date voulue
spot <- function(f, dossier, date, nom) {
  etape(file.path(dossier, paste0("chm_", nom, ".tif")), function(s) {
    zone <- st_sf(geometry = st_as_sfc(st_bbox(
      c(xmin = f$x, ymin = f$y, xmax = f$x + 2001, ymax = f$y + 2001),
      crs = 2154)))
    gpkg <- file.path(dossier, "zone.gpkg")
    st_write(zone, gpkg, quiet = TRUE, delete_dsn = TRUE)
    img <- file.path(dossier, paste0(nom, c("_pan.tif", "_xs.tif")))
    if (!all(file.exists(img))) {
      choix <- opencanopy:::.chercher_spot(zone, mois = 1:12, nuages_max = 100)
      choix <- choix[choix$date == as.Date(date), ]
      if (nrow(choix) == 0) stop("Pas de scène SPOT du ", date, " sur ", f$foret)
      im <- choix[which.min(choix$nuages), ]
      if (nrow(im) == 0) im <- choix[1, ]
      message("Scène ", im$id, ", nuages : ", im$nuages)
      writeLines(paste(im$id, im$date, im$nuages),
                 file.path(dossier, paste0(nom, "_scene.txt")))
      signees <- opencanopy:::.signer_spot(c(im$pan, im$ms))
      large <- st_bbox(st_buffer(st_geometry(zone), 250))
      for (i in 1:2) opencanopy:::.extraire_spot(signees[i], img[i], large)
    }
    sortie <- file.path(dossier, paste0("tmp_", nom))
    predict_chm_from_spot(img[1], img[2], aoi_path = gpkg, output_dir = sortie)
    file.copy(file.path(sortie, "chm_spot_1_5m.tif"), s)
    unlink(sortie, recursive = TRUE)
  })
}

formspot <- function(f, dossier, annee) {
  etape(file.path(dossier, paste0("formspot_", annee, ".tif")), function(s) {
    url <- opencanopy:::.signer_spot(sprintf(FORMSPOT, annee, annee))
    opencanopy:::.extraire_spot(url, s, c(xmin = f$x - 30, ymin = f$y - 30,
                                          xmax = f$x + 2030, ymax = f$y + 2030))
  })
}

calculer <- function(f) {
  message("\n######## ", f$foret)
  debut <- Sys.time()
  dossier <- file.path(CACHE, chartr("é", "e", tolower(f$foret)))
  dir.create(dossier, recursive = TRUE, showWarnings = FALSE)
  an <- as.integer(substr(f$image, 1, 4))

  ref15 <- grille(f$x, f$y, 1.5)
  brut <- rast(mnh(f, dossier))
  crs(brut) <- "EPSG:2154"
  brut <- ifel(brut < -100 | brut > 80, NA, clamp(brut, lower = 0))
  ref <- resample(reference_15m(brut), ref15, method = "near")

  sur_grille <- function(r) project(r, ref15, method = "bilinear")
  # FORMSpoT : entiers en décimètres, 65535 = vide
  fs <- function(a) {
    r <- rast(formspot(f, dossier, a))
    sur_grille(subst(r, 65535, NA) / 10)
  }
  cartes <- list(SPOT = sur_grille(rast(spot(f, dossier, f$image, "spot"))),
                 FORMSpoT = fs(an))
  if (!is.na(f$printemps)) {
    cartes$`SPOT printemps` <- sur_grille(rast(spot(f, dossier, f$printemps,
                                                    "printemps")))
  }

  bd <- wfs(f, dossier, "LANDCOVER.FORESTINVENTORY.V2:formation_vegetale",
            "bdforet")
  bd <- bd[!grepl("^(Lande|Formation herbac)", bd$tfv), ]
  bati <- wfs(f, dossier, "BDTOPO_V3:batiment", "bati")
  eau <- wfs(f, dossier, "BDTOPO_V3:surface_hydrographique", "eau")
  dans <- function(g) {
    if (is.null(g) || nrow(g) == 0) return(init(ref15, 0))
    rasterize(vect(g), ref15, field = 1, background = 0)
  }
  masque <- ifel(dans(bd) == 1 & dans(bati) == 0 & dans(eau) == 0, 1, NA)
  masque <- ifel(is.na(ref), NA, masque)

  tous <- pixels_communs(c(list(ref = ref), cartes), masque)
  an_coupe <- min(an, 2023) # FORMSpoT s'arrête en 2024
  coupe <- coupe_probable(fs(an_coupe), fs(an_coupe + 1), f$image, f$lidar)
  coupe <- ifel(is.na(tous$ref), NA, subst(coupe, NA, 0))

  res <- list()
  cibles <- list(`1,5 m` = NULL, `10 m` = grille(f$x, f$y, 10),
                 `1 ha` = grille(f$x, f$y, 100))
  for (jeu in c("tout", "sans coupe")) {
    x <- tous
    if (jeu == "sans coupe") {
      x <- lapply(x, function(r) mask(r, coupe, maskvalues = c(1, NA)))
    }
    for (e in names(cibles)) {
      y <- if (is.null(cibles[[e]])) x else lapply(x, moyenner, cibles[[e]])
      v <- lapply(y, function(r) values(r)[, 1])
      for (carte in names(cartes)) {
        res[[length(res) + 1]] <- cbind(
          foret = f$foret, carte = carte, echelle = e, jeu = jeu,
          erreurs(v[[carte]], v$ref))
      }
    }
  }
  write.csv(do.call(rbind, res), file.path(dossier, "erreurs.csv"),
            row.names = FALSE)

  dec <- do.call(rbind, lapply(names(cartes), function(n) {
    cbind(foret = f$foret, carte = n, decalage(tous[[n]], tous$ref))
  }))
  write.csv(dec, file.path(dossier, "decalage.csv"), row.names = FALSE)

  aire <- function(r) sum(values(r) == 1, na.rm = TRUE) / ncell(r)
  essences <- if (nrow(bd) > 0) {
    g <- suppressWarnings(st_intersection(bd, st_as_sfc(st_bbox(ref15))))
    a <- tapply(as.numeric(st_area(g)), g$tfv, sum)
    a <- sort(a / sum(a), decreasing = TRUE)
    paste(sprintf("%s %.0f %%", names(a), 100 * a)[seq_len(min(3, length(a)))],
          collapse = " ; ")
  } else ""
  q <- quantile(values(tous$ref)[, 1], c(0.5, 0.95), na.rm = TRUE)
  write.csv(data.frame(
    foret = f$foret,
    part_comptee = mean(!is.na(values(tous$ref)[, 1])),
    part_coupe = sum(values(coupe), na.rm = TRUE) / sum(!is.na(values(coupe))),
    mediane = q[[1]], p95 = q[[2]], peuplement = essences,
    scene = paste(vapply(list.files(dossier, "_scene.txt$", full.names = TRUE),
                         readLines, ""), collapse = " / ")),
    file.path(dossier, "forets.csv"), row.names = FALSE)

  if (f$foret == HORS_SCORE) {
    t <- lapply(tous, function(r) values(crop(r, ext(TUILE_FORDEAD)))[, 1])
    write.csv(do.call(rbind, lapply(names(cartes), function(n) {
      cbind(carte = n, mediane_lidar = median(t$ref, na.rm = TRUE),
            mediane_carte = median(t[[n]], na.rm = TRUE),
            erreurs(t[[n]], t$ref)[1, c("n", "mae", "biais")])
    })), file.path(dossier, "tuile.csv"), row.names = FALSE)
  }

  planche(f, dossier, tous$ref, cartes)
  message(sprintf("######## %s fini en %.0f s", f$foret,
                  as.numeric(difftime(Sys.time(), debut, units = "secs"))))
}

# Planche légère : image SPOT, LiDAR, SPOT, FORMSpoT, écart SPOT - LiDAR à 10 m
planche <- function(f, dossier, ref, cartes) {
  dir.create(ETUDE, showWarnings = FALSE, recursive = TRUE)
  jpeg(file.path(ETUDE, paste0("363-", basename(dossier), ".jpg")), 1300, 300,
       res = 78, quality = 80, type = "cairo")
  on.exit(dev.off())
  par(mfrow = c(1, 5))
  vu <- ext(ref)
  xs <- crop(project(rast(file.path(dossier, "spot_xs.tif"))[[1:3]],
                     grille(f$x, f$y, 6)), vu)
  plotRGB(xs, stretch = "lin", mar = c(1, 1, 3, 1), main = paste(f$foret, "- SPOT", f$image),
          axes = TRUE)
  haut <- function(r, titre) {
    plot(clamp(r, 0, 40), range = c(0, 40), main = titre, axes = FALSE,
         col = hcl.colors(50, "viridis"), mar = c(1, 1, 3, 4))
  }
  haut(ref, "LiDAR HD (m)")
  haut(cartes$SPOT, "SPOT (m)")
  haut(cartes$FORMSpoT, "FORMSpoT (m)")
  g <- grille(f$x, f$y, 10)
  plot(clamp(moyenner(mask(cartes$SPOT, ref), g) - moyenner(ref, g), -15, 15),
       range = c(-15, 15), col = hcl.colors(30, "Blue-Red 3"), axes = FALSE,
       main = "SPOT - LiDAR, 10 m", mar = c(1, 1, 3, 4))
}

rapport <- function() {
  lire <- function(n) {
    d <- file.path(CACHE, chartr("é", "e", tolower(FORETS$foret)), n)
    do.call(rbind, lapply(d[file.exists(d)], read.csv))
  }
  e <- lire("erreurs.csv")
  hors <- e[e$foret == HORS_SCORE, ]
  e <- e[e$foret != HORS_SCORE, ]
  tot <- total_forets(e[e$carte != "SPOT printemps", ])
  e <- rbind(e, tot[, names(e)])
  vd <- verdicts(e) # sur les valeurs non arrondies
  e$mae <- round(e$mae, 2)
  e$biais <- round(e$biais, 2)
  hors$mae <- round(hors$mae, 2)
  hors$biais <- round(hors$biais, 2)
  # Fordead est dans le CSV, marquée hors score
  write.csv(rbind(cbind(e, score = TRUE), cbind(hors, score = rep(FALSE, nrow(hors)))),
            file.path(ETUDE, "363-controle-des-hauteurs.csv"), row.names = FALSE)
  print(knitr::kable(vd, row.names = FALSE, digits = 3))
  v <- e[e$jeu == "tout" & e$classe == "toutes", ]
  v$val <- sprintf("%.2f (%+.2f)", v$mae, v$biais)
  for (g in list(c("tout", "toutes"), c("sans coupe", "toutes"))) {
    v <- e[e$jeu == g[1] & e$classe == g[2], ]
    v$val <- sprintf("%.2f (%+.2f)", v$mae, v$biais)
    cat("\nJeu :", g[1])
    w <- reshape(v[, c("foret", "carte", "echelle", "val")], direction = "wide",
                 idvar = c("foret", "carte"), timevar = "echelle")
    print(knitr::kable(w[order(match(w$foret, c(FORETS$foret, "Ensemble"))), ],
                       row.names = FALSE))
  }
  v <- e[e$jeu == "tout" & e$echelle == "10 m" & e$classe != "toutes", ]
  v$val <- ifelse(v$n == 0, "-", sprintf("%.2f (%+.2f, n=%d)", v$mae, v$biais, v$n))
  w <- reshape(v[, c("foret", "carte", "classe", "val")], direction = "wide",
               idvar = c("foret", "carte"), timevar = "classe")
  cat("\nPar classe, 10 m")
  print(knitr::kable(w[order(match(w$foret, c(FORETS$foret, "Ensemble"))), ],
                     row.names = FALSE))
  print(knitr::kable(lire("forets.csv"), row.names = FALSE, digits = 3))
  print(knitr::kable(lire("decalage.csv"), row.names = FALSE, digits = 3))
}

args <- commandArgs(trailingOnly = TRUE)
if (identical(args, "rapport")) {
  rapport()
} else {
  choisies <- if (length(args)) FORETS[FORETS$foret %in% args, ] else FORETS
  stopifnot(nrow(choisies) > 0)
  for (i in seq_len(nrow(choisies))) {
    calculer(choisies[i, ])
    gc()
  }
}
