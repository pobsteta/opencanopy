# Entrée SPOT 6-7 : fusion et passage en 8 bits comme chez les auteurs.

spot_factice <- function(xs = c(168, 271, 295, 910), pan = 267, n = 60) {
  p <- terra::rast(nrows = n * 4, ncols = n * 4, xmin = 0, xmax = n * 6,
                   ymin = 0, ymax = n * 6, crs = "EPSG:2154", vals = pan)
  x <- terra::rast(nrows = n, ncols = n, xmin = 0, xmax = n * 6,
                   ymin = 0, ymax = n * 6, nlyrs = 4, crs = "EPSG:2154")
  terra::values(x) <- rep(xs, each = n * n)
  list(pan = p, xs = x)
}
preparer <- function(...) opencanopy:::.preparer_spot(...)

test_that("la fusion suit Brovey a poids egaux, puis 0-2000 vers 0-255", {
  s <- spot_factice()
  r <- preparer(s$pan, s$xs)
  attendu <- floor(round(c(168, 271, 295, 910) * 267 / 411) / 2000 * 255)
  expect_equal(as.numeric(terra::values(r)[5000, ]), attendu)
  expect_identical(names(r), c("Rouge", "Vert", "Bleu", "PIR"))
  expect_equal(terra::res(r), c(1.5, 1.5))
})

test_that("les valeurs fortes sont bornees a 255 et le hors-image devient NA", {
  s <- spot_factice(xs = c(3000, 3000, 3000, 9000), pan = 6000)
  s$pan[1:10, 1:10] <- 0
  r <- preparer(s$pan, s$xs)
  expect_equal(max(terra::values(r), na.rm = TRUE), 255)
  expect_true(all(is.na(terra::values(r)[1, ])))
})

test_that("l'emprise demandee limite l'image", {
  s <- spot_factice()
  r <- preparer(s$pan, s$xs, terra::ext(60, 180, 60, 150))
  expect_equal(as.vector(terra::ext(r)), c(xmin = 60, xmax = 180, ymin = 60, ymax = 150))
  expect_error(preparer(s$pan, s$xs, terra::ext(9000, 9100, 9000, 9100)), "hors des images")
})

test_that("les entrees inutilisables sont refusees ou signalees", {
  s <- spot_factice()
  expect_error(preparer(s$pan, s$xs[[1:3]]), "4 bandes")
  expect_error(preparer(s$xs, s$xs), "1 bande")
  expect_warning(preparer(s$pan / 4, s$xs / 4), "8 bits")
  expect_error(predict_chm_from_spot("absent.tif", "absent2.tif"), "introuvable")
})

test_that("predict_chm_from_spot donne l'image preparee au modele et ecrit la carte", {
  s <- spot_factice(n = 100)
  d <- withr::local_tempdir()
  terra::writeRaster(s$pan, file.path(d, "pan.tif"))
  terra::writeRaster(s$xs, file.path(d, "xs.tif"))
  zone <- sf::st_sf(geometry = sf::st_as_sfc(sf::st_bbox(
    c(xmin = 240, ymin = 240, xmax = 360, ymax = 360), crs = 2154)))
  sf::st_write(zone, file.path(d, "zone.gpkg"), quiet = TRUE)
  recu <- NULL
  src <- NULL
  testthat::local_mocked_bindings(
    setup_python = function() invisible(TRUE),
    download_model = function(...) "x.ckpt",
    .trouver_open_canopy_src = function(...) "source",
    .predire_raster = function(r, ..., open_canopy_src) {
      recu <<- r
      src <<- open_canopy_src
      r[[1]]
    },
    .package = "opencanopy")
  chm <- suppressWarnings(suppressMessages(predict_chm_from_spot(
    file.path(d, "pan.tif"), file.path(d, "xs.tif"),
    aoi_path = file.path(d, "zone.gpkg"), output_dir = d)))
  expect_identical(src, "source")
  expect_equal(terra::nlyr(recu), 4)
  expect_lte(max(terra::values(recu), na.rm = TRUE), 255)
  expect_gte(terra::xmax(recu) - terra::xmin(recu), 500)   # contexte garde
  expect_equal(terra::xmax(chm) - terra::xmin(chm), 120)
  expect_true(file.exists(file.path(d, "chm_spot_1_5m.tif")))
})
