# Réutilisation des tuiles WMS déjà téléchargées. Sans réseau : le
# téléchargement est remplacé par une fausse fonction qui compte ses appels.

emprise_reprise <- c(700000, 6600000, 700600, 6600600)

# Lance download_ign_tiled() sur une tuile ; rend le nombre d'appels au WMS
telecharger <- function(dir, ..., couche = "couche") {
  appels <- 0
  local_mocked_bindings(
    download_wms_tile = function(bbox, layer, res_m, dest_file, ...) {
      appels <<- appels + 1
      r <- terra::rast(xmin = bbox[1], ymin = bbox[2], xmax = bbox[3],
                       ymax = bbox[4], resolution = res_m, nlyrs = 3,
                       crs = "EPSG:2154")
      terra::values(r) <- (seq_len(terra::ncell(r) * 3) * 7919) %% 251
      terra::writeRaster(r, dest_file, datatype = "INT1U", overwrite = TRUE)
      terra::rast(dest_file)
    }
  )
  messages <- testthat::capture_messages(
    download_ign_tiled(emprise_reprise, couche, res_m = 1,
                       output_dir = dir, ...))
  list(appels = appels, messages = paste(messages, collapse = ""))
}

# Répertoire contenant une tuile valide
dossier_avec_tuile <- function() {
  dir <- dossier_temp()
  telecharger(dir)
  dir
}
tuile <- function(dir) file.path(dir, "ortho_tile_001.tif")

# Remplace la tuile par une autre, sans toucher à sa note de couche
reecrire <- function(dir, decalage = 0, res_m = 1, bandes = 3,
                     type = "INT1U") {
  r <- terra::rast(xmin = 700000 + decalage, ymin = 6600000,
                   xmax = 700600 + decalage, ymax = 6600600,
                   resolution = res_m, nlyrs = bandes, crs = "EPSG:2154")
  terra::values(r) <- 1
  terra::writeRaster(r, tuile(dir), datatype = type, overwrite = TRUE)
}

test_that("une tuile valide est gardée, sans appel au WMS", {
  dir <- dossier_avec_tuile()
  res <- telecharger(dir)
  expect_equal(res$appels, 0)
  expect_match(res$messages, "tuile 1 déjà présente, gardée")
})

test_that("une tuile tronquée ou abîmée est retéléchargée", {
  dir <- dossier_avec_tuile()
  octets <- readBin(tuile(dir), "raw", file.size(tuile(dir)))
  writeBin(octets[seq_len(length(octets) %/% 2)], tuile(dir))
  expect_equal(telecharger(dir)$appels, 1)

  # En-tête intact mais pixels illisibles
  octets <- readBin(tuile(dir), "raw", file.size(tuile(dir)))
  milieu <- length(octets) %/% 4 + seq_len(length(octets) %/% 4)
  octets[milieu] <- as.raw(0)
  writeBin(octets, tuile(dir))
  expect_equal(telecharger(dir)$appels, 1)

  # La tuile écrasée est de nouveau valable
  expect_equal(telecharger(dir)$appels, 0)
})

test_that("une tuile d'emprise, de grille ou de format différent est retéléchargée", {
  cas <- list(list(decalage = 5), list(res_m = 2), list(bandes = 1),
              list(type = "INT2U"))
  for (arguments in cas) {
    dir <- dossier_avec_tuile()
    do.call(reecrire, c(list(dir), arguments))
    expect_equal(telecharger(dir)$appels, 1, info = names(arguments))
  }
})

test_that("une autre couche ou une tuile sans couche notée est retéléchargée", {
  dir <- dossier_avec_tuile()
  expect_equal(telecharger(dir, couche = "autre millesime")$appels, 1)

  # Tuile d'une version antérieure : décalée de moins d'un demi-pixel, sans note
  dir <- dossier_avec_tuile()
  reecrire(dir, decalage = 0.3)
  unlink(paste0(tuile(dir), ".couche"))
  expect_equal(telecharger(dir)$appels, 1)
})

test_that("reutiliser_tuiles = FALSE retélécharge une tuile valide", {
  dir <- dossier_avec_tuile()
  expect_equal(telecharger(dir, reutiliser_tuiles = FALSE)$appels, 1)
})

test_that("reutiliser_tuiles est transmis, et FALSE ignore le cache des ortho", {
  recus <- logical(0)
  local_mocked_bindings(
    download_ign_tiled = function(..., reutiliser_tuiles = TRUE) {
      recus <<- c(recus, reutiliser_tuiles)
      r <- terra::rast(xmin = 700000, ymin = 6600000, xmax = 700010,
                       ymax = 6600010, resolution = 1, nlyrs = 3,
                       crs = "EPSG:2154", vals = 1)
      f <- fichier_temp()
      terra::writeRaster(r, f, datatype = "INT1U")
      terra::rast(f)
    }
  )
  aoi <- sf::st_as_sf(sf::st_as_sfc(sf::st_bbox(
    c(xmin = 700000, ymin = 6600000, xmax = 700010, ymax = 6600010),
    crs = sf::st_crs(2154))))
  dir <- dossier_temp()
  lancer <- function(...) {
    suppressMessages(download_ortho_for_aoi(aoi, output_dir = dir, ...))
  }

  lancer()
  lancer()
  expect_equal(recus, c(TRUE, TRUE))
  lancer(reutiliser_tuiles = FALSE)
  expect_equal(recus, c(TRUE, TRUE, FALSE, FALSE))
  expect_true("reutiliser_tuiles" %in% names(formals(pipeline_aoi_to_chm)))
})
