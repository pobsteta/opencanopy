# Couleurs de l'ortho IGN face à celles des images SPOT de l'apprentissage.

image_4b <- function(moyennes, ecarts, n = 60, graine = 1) {
  set.seed(graine)
  r <- terra::rast(nrows = n, ncols = n, xmin = 0, xmax = n * 1.6,
                   ymin = 0, ymax = n * 1.6, nlyrs = 4, crs = "EPSG:2154")
  terra::values(r) <- mapply(function(m, e) stats::rnorm(n * n, m, e),
                             moyennes, ecarts)
  names(r) <- c("Rouge", "Vert", "Bleu", "PIR")
  r
}

# Visible mesuré en forêt à Marsannay-la-Côte ; PIR relevé et bruit réduit pour
# que tous les pixels synthétiques passent le seuil de NDVI
ortho_foret <- function(...) image_4b(c(66, 72, 76, 130), c(4, 4, 4, 6), ...)
ref <- opencanopy:::.COULEURS_FORET_SPOT

test_that("la correction donne a la vegetation les couleurs SPOT", {
  corrige <- opencanopy:::.corriger_couleurs_spot(ortho_foret())
  expect_equal(terra::global(corrige, "mean")[, 1], ref$moyenne, tolerance = 0.01)
  expect_equal(terra::global(corrige, "sd")[, 1], ref$ecart_type, tolerance = 0.01)
  expect_identical(names(corrige), c("Rouge", "Vert", "Bleu", "PIR"))
})

test_that("les statistiques ignorent ce qui n'est pas de la vegetation", {
  r <- ortho_foret()
  sol <- terra::init(r[[1]], "row") <= 20
  avec_sol <- terra::ifel(sol, 140, r)      # NDVI nul
  s <- opencanopy:::.couleurs_vegetation(avec_sol)
  attendu <- terra::global(terra::mask(r, sol, maskvalues = 1), "mean", na.rm = TRUE)
  expect_equal(s$moyenne, attendu[, 1])
  expect_equal(s$part, 2 / 3)
})

test_that("la meme transformation s'applique a toute la zone et garde les NA", {
  r <- ortho_foret()
  r[5] <- NA
  v <- terra::values(r); w <- terra::values(opencanopy:::.corriger_couleurs_spot(r))
  expect_true(all(is.na(w[5, ])))
  for (b in 1:4) {
    libre <- which(w[, b] > 0 & w[, b] < 255)
    expect_gt(stats::cor(v[libre, b], w[libre, b]), 1 - 1e-9)
  }
  expect_gte(min(w, na.rm = TRUE), 0)
  expect_lte(max(w, na.rm = TRUE), 255)
})

test_that("sans vegetation, l'image est rendue telle quelle avec un avertissement", {
  sol <- image_4b(c(140, 140, 140, 140), c(3, 3, 3, 3))
  expect_null(opencanopy:::.couleurs_vegetation(sol))
  expect_warning(r <- opencanopy:::.corriger_couleurs_spot(sol), "impossible")
  expect_identical(terra::values(r), terra::values(sol))
})

test_that("l'alerte se declenche sur l'ortho IGN, pas sur une image SPOT", {
  spot <- image_4b(ref$moyenne, ref$ecart_type)
  expect_warning(opencanopy:::.alerter_couleurs(
    opencanopy:::.couleurs_vegetation(ortho_foret())), "fois plus claire")
  expect_silent(opencanopy:::.alerter_couleurs(
    opencanopy:::.couleurs_vegetation(spot)))
})

test_that("par defaut, le modele recoit toujours l'ortho brute", {
  recu <- NULL
  testthat::local_mocked_bindings(
    init_inference_model = function(...) invisible(TRUE),
    resample_to_spot = function(r) r,
    predict_tile = function(tile, ...) { recu <<- tile; tile[[1]] },
    .package = "opencanopy")
  r <- ortho_foret(n = 64)
  lancer <- function(...) suppressWarnings(suppressMessages(
    opencanopy:::run_inference(r[[1:3]], r[[4]], "x.ckpt", ...)))
  lancer()
  expect_equal(unname(terra::values(recu)), unname(terra::values(r)))
  lancer(couleurs = "spot")
  expect_equal(mean(terra::values(recu)[, 1]), ref$moyenne[1], tolerance = 0.01)
  expect_error(lancer(couleurs = "autre"))
})
