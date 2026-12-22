# Mosaïque des tuiles WMS : type de sortie et calage sur la grille.
# Tuiles synthétiques : ni réseau, ni modèle, ni ortho réelle.

# Remplace le WMS : écrit une tuile INT1U à l'emprise demandée
tuile_synthetique <- function(bbox, layer, res_m, dest_file, ...) {
  r <- terra::rast(xmin = bbox[1], ymin = bbox[2], xmax = bbox[3],
                   ymax = bbox[4], nlyrs = 3, crs = "EPSG:2154",
                   ncols = round((bbox[3] - bbox[1]) / res_m),
                   nrows = round((bbox[4] - bbox[2]) / res_m))
  # La valeur dépend de la position : une tuile décalée se verrait
  xy <- terra::xyFromCell(r, seq_len(terra::ncell(r)))
  v <- (floor(xy[, 1]) + floor(xy[, 2])) %% 250
  terra::values(r) <- cbind(v, v + 1, v + 2)
  terra::writeRaster(r, dest_file, datatype = "INT1U", overwrite = TRUE)
  terra::rast(dest_file)
}

valeurs_attendues <- function(r) {
  (floor(terra::xyFromCell(r, seq_len(terra::ncell(r)))[, 1]) +
     floor(terra::xyFromCell(r, seq_len(terra::ncell(r)))[, 2])) %% 250
}

# 4101 m à 1 m : deux tuiles WMS de 4096 px au plus
emprise <- c(700000.3, 6600000.4, 700000.3 + 4100.3, 6600002.6)

test_that("la mosaïque garde le type INT1U et les valeurs des tuiles", {
  local_mocked_bindings(download_wms_tile = tuile_synthetique)
  dir <- dossier_temp()

  m <- suppressMessages(download_ign_tiled(emprise, "couche", res_m = 1,
                                           output_dir = dir))

  expect_equal(terra::datatype(m), rep("INT1U", 3))
  expect_equal(terra::res(m), c(1, 1))
  expect_equal(as.vector(terra::ext(m)),
               c(xmin = 700000, xmax = 700101 + 4000,
                 ymin = 6600000, ymax = 6600003))
  expect_equal(unname(terra::values(m)[, 1]), valeurs_attendues(m))
})

test_that("ortho_rvb.tif et ortho_irc.tif sont écrits en INT1U", {
  local_mocked_bindings(download_wms_tile = tuile_synthetique)
  dir <- dossier_temp()
  aoi <- sf::st_as_sf(sf::st_as_sfc(sf::st_bbox(
    c(xmin = emprise[1], ymin = emprise[2], xmax = emprise[3],
      ymax = emprise[4]), crs = sf::st_crs(2154))))

  o <- suppressMessages(download_ortho_for_aoi(aoi, output_dir = dir,
                                               res_m = 1))

  expect_equal(terra::datatype(terra::rast(o$rvb_path)), rep("INT1U", 3))
  expect_equal(terra::datatype(terra::rast(o$irc_path)), rep("INT1U", 3))
  expect_equal(unname(terra::values(o$rvb)[, 1]), valeurs_attendues(o$rvb))
})

test_that(".type_commun retient le plus petit type qui contient tous les autres", {
  r <- function(type) {
    f <- fichier_temp()
    terra::writeRaster(terra::rast(nrows = 2, ncols = 2, vals = 1), f,
                       datatype = type)
    terra::rast(f)
  }
  commun <- function(...) .type_commun(lapply(list(...), r))

  expect_equal(commun("INT1U", "INT1U"), "INT1U")
  expect_equal(commun("INT1U", "INT2U"), "INT2U")
  expect_equal(commun("INT1U", "INT2S"), "INT2S")
  expect_equal(commun("INT2U", "INT2S"), "INT4S")
  expect_equal(commun("INT1U", "FLT4S"), "FLT4S")
  expect_equal(commun("INT4S", "FLT4S"), "FLT8S")
  expect_equal(.type_commun(list(terra::rast(nrows = 2, ncols = 2, vals = 1))),
               "FLT4S")
})

test_that(".caler_emprise élargit à la grille sans toucher une emprise calée", {
  expect_equal(.caler_emprise(c(100.05, 200.31, 110.01, 210.59), 0.2),
               c(100, 200.2, 110.2, 210.6))
  calee <- c(854000.2, 6680000.4, 858300.6, 6683180.8)
  expect_equal(.caler_emprise(calee, 0.2), calee, tolerance = 1e-12)
})
