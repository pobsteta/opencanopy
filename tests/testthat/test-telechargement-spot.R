# Recherche et telechargement des images SPOT 6-7, sans acces au reseau.

zone_l93 <- function(d, nom = "zone.gpkg") {
  z <- sf::st_sf(geometry = sf::st_as_sfc(sf::st_bbox(
    c(xmin = 848000, ymin = 6688000, xmax = 848600, ymax = 6688600), crs = 2154)))
  f <- file.path(d, nom)
  sf::st_write(z, f, quiet = TRUE)
  f
}

image_stac <- function(id, date, nuages, bb = c(4.6, 47.0, 5.4, 47.6)) {
  coins <- list(bb[c(1, 2)], bb[c(3, 2)], bb[c(3, 4)], bb[c(1, 4)], bb[c(1, 2)])
  list(type = "Feature", id = id,
       geometry = list(type = "Polygon", coordinates = list(coins)),
       properties = c(list(datetime = paste0(date, "T00:00:00Z")),
                      if (!is.null(nuages)) list(`eo:cloud_cover` = nuages)),
       assets = list(MS = list(href = paste0("https://x/", id, "/ms.tif")),
                     PAN = list(href = paste0("https://x/", id, "/pan.tif"))))
}
page_stac <- function(images, suite = NULL) {
  liens <- list(list(rel = "self", href = "https://x"))
  if (!is.null(suite)) liens <- c(liens, list(list(rel = "next", href = suite)))
  as.character(jsonlite::toJSON(
    list(type = "FeatureCollection", features = images, links = liens),
    auto_unbox = TRUE, digits = NA))
}
catalogue <- function() {
  list(p1 = page_stac(list(
         image_stac("hiver", "2025-02-01", 0),
         image_stac("ete24_nuageuse", "2024-08-24", 12),
         image_stac("ailleurs", "2025-07-01", 0, c(4.0, 46.0, 4.5, 46.5))), "page2"),
       p2 = page_stac(list(
         image_stac("ete24_claire", "2024-07-10", 1),
         image_stac("ete22", "2022-05-09", 0),
         image_stac("ete24_inconnue", "2024-06-01", NULL),
         image_stac("bouchee", "2024-06-02", 80))))
}
faux_reseau <- function(env = parent.frame()) {
  pages <- catalogue()
  testthat::local_mocked_bindings(
    .lire_page_stac = function(url) if (url == "page2") pages$p2 else pages$p1,
    .package = "opencanopy", .env = env)
}
ecrire_image <- function(f, res, n, valeur = 300) {
  r <- terra::rast(xmin = 847700, xmax = 848900, ymin = 6687700, ymax = 6688900,
                   resolution = res, nlyrs = n, crs = "EPSG:2154", vals = valeur)
  terra::writeRaster(r, f, datatype = "INT2U", overwrite = TRUE)
}

test_that("la recherche suit les pages, filtre et classe les images", {
  faux_reseau()
  z <- sf::st_read(zone_l93(withr::local_tempdir()), quiet = TRUE)
  r <- opencanopy:::.chercher_spot(z)
  expect_identical(r$id, c("ete24_claire", "ete24_nuageuse", "ete24_inconnue", "ete22"))
  expect_identical(opencanopy:::.chercher_spot(z, annees = 2022)$id, "ete22")
  expect_equal(nrow(opencanopy:::.chercher_spot(z, annees = 2019)), 0)
})

test_that("un catalogue vide ne provoque pas d'erreur", {
  testthat::local_mocked_bindings(.lire_page_stac = function(url) page_stac(list()),
                                  .package = "opencanopy")
  f <- zone_l93(withr::local_tempdir())
  expect_equal(nrow(opencanopy:::.chercher_spot(sf::st_read(f, quiet = TRUE))), 0)
  expect_error(suppressMessages(download_spot_for_aoi(f, dirname(f))), "Aucune image SPOT")
})

test_that("une image vide est ecartee, la suivante prise puis reutilisee", {
  faux_reseau()
  d <- withr::local_tempdir()
  f <- zone_l93(d)
  signatures <- 0
  testthat::local_mocked_bindings(
    .signer_spot = function(urls) {
      signatures <<- signatures + 1
      urls
    },
    .extraire_spot = function(url, sortie, emprise) {
      vide <- grepl("claire", url)
      pan <- grepl("pan.tif", url)
      ecrire_image(sortie, if (pan) 1.5 else 6, if (pan) 1 else 4, if (vide) 0 else 300)
    }, .package = "opencanopy")
  expect_message(r <- download_spot_for_aoi(f, d), "100 % de la zone est vide")
  expect_identical(r$id, "ete24_nuageuse")
  expect_equal(r$date, as.Date("2024-08-24"))
  expect_true(all(file.exists(c(r$pan, r$xs))))
  expect_length(list.files(d, "claire"), 0)
  expect_equal(signatures, 2)
  suppressMessages(download_spot_for_aoi(f, d, nuages_max = 15, annees = 2024, mois = 8))
  expect_equal(signatures, 2)
})

test_that("un refus de connexion arrete tout, sans essayer d'autres images", {
  faux_reseau()
  f <- zone_l93(withr::local_tempdir())
  n <- 0
  testthat::local_mocked_bindings(
    .signer_spot = function(urls) {
      n <<- n + 1
      stop("Connexion refusee")
    }, .package = "opencanopy")
  expect_error(suppressMessages(download_spot_for_aoi(f, dirname(f))), "Connexion refusee")
  expect_equal(n, 1)
})

test_that("l'adresse signee n'apparait jamais dans une erreur", {
  d <- withr::local_tempdir()
  bb <- sf::st_bbox(c(xmin = 0, ymin = 0, xmax = 9, ymax = 9), crs = 2154)
  e <- tryCatch(
    opencanopy:::.extraire_spot("http://127.0.0.1:9/a.tif?X-Amz-Signature=SECRET",
                                file.path(d, "a.tif"), bb),
    error = conditionMessage)
  expect_match(e, "lecture impossible")
  expect_no_match(e, "SECRET")
  expect_identical(opencanopy:::.masquer_signature("voir https://a/b.tif?k=SECRET ici"),
                   "voir https://a/b.tif?... ici")
})

test_that("predict_chm_from_spot telecharge quand aucune image n'est donnee", {
  d <- withr::local_tempdir()
  f <- zone_l93(d)
  demande <- NULL
  testthat::local_mocked_bindings(
    setup_python = function() invisible(TRUE),
    download_model = function(...) "x.ckpt",
    .trouver_open_canopy_src = function(...) "source",
    .predire_raster = function(r, ...) r[[1]],
    download_spot_for_aoi = function(aoi_path, output_dir, annees, mois, nuages_max) {
      demande <<- annees
      list(pan = ecrire_image(file.path(d, "p.tif"), 1.5, 1) |> terra::sources(),
           xs = ecrire_image(file.path(d, "x.tif"), 6, 4) |> terra::sources())
    }, .package = "opencanopy")
  r <- suppressWarnings(suppressMessages(
    predict_chm_from_spot(aoi_path = f, output_dir = d, annees = 2024)))
  expect_equal(demande, 2024)
  expect_equal(terra::xmax(r) - terra::xmin(r), 600, tolerance = 0.01)
  expect_error(predict_chm_from_spot("a.tif", aoi_path = f), "les deux images")
  expect_error(predict_chm_from_spot(), "aoi_path")
})
