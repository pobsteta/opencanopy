source(system.file("scripts", "controle_hauteurs_calcul.R", package = "opencanopy"),
       local = TRUE)

carte_alea <- function(graine = 1, n = 60) {
  set.seed(graine)
  r <- grille(0, 0, 1.5, n * 1.5)
  terra::values(r) <- runif(terra::ncell(r), 0, 30)
  r
}

test_that("écart connu : erreur moyenne, biais et classes", {
  ref <- c(1, 4, 5, 9, 12, 19, 20, 35, NA)
  carte <- ref + c(2, -2, 1, 1, -3, -3, 4, -4, 0)
  e <- erreurs(carte, ref)
  expect_equal(e$classe, c("toutes", "0-5", "5-10", "10-20", "20+"))
  expect_equal(e$n, c(8, 2, 2, 2, 2))
  expect_equal(e$mae, c(2.5, 2, 1, 3, 4))
  expect_equal(e$biais, c(-0.5, 0, 1, -3, 0))
})

test_that("la référence à 1,5 m prend le maximum des pixels à 0,5 m", {
  m <- terra::rast(ncols = 3, nrows = 3, xmin = 0, xmax = 1.5, ymin = 0,
                   ymax = 1.5, crs = "EPSG:2154", vals = c(1:8, NA))
  expect_equal(terra::values(reference_15m(m))[1], 8)
})

test_that("moyenne à 10 m : un écart constant reste, les vides sont écartés", {
  ref <- carte_alea(n = 134)
  cible <- grille(0, 0, 10, 200)
  d <- terra::values(moyenner(ref + 3, cible)) - terra::values(moyenner(ref, cible))
  expect_equal(range(d, na.rm = TRUE), c(3, 3), tolerance = 1e-5)
  trou <- terra::ifel(terra::init(ref, "x") < 100, NA, ref)
  m <- terra::as.matrix(moyenner(trou, cible), wide = TRUE)
  expect_true(all(is.na(m[, 1:9])))
  expect_false(anyNA(m[, 12:19]))
})

test_that("les cartes sont comptées sur les mêmes pixels", {
  a <- carte_alea(1, 4)
  b <- carte_alea(2, 4)
  a[1] <- NA
  b[2] <- NA
  m <- terra::rast(a, vals = 1)
  m[3] <- NA
  r <- pixels_communs(list(a, b), m)
  for (x in r) expect_equal(which(is.na(terra::values(x))), 1:3)
})

test_that("chaque forêt pèse autant dans le total", {
  x <- data.frame(foret = c("a", "b"), carte = "SPOT", echelle = "10 m",
                  classe = "toutes", jeu = "tout", n = c(1000, 10),
                  mae = c(1, 3), biais = c(-1, 3))
  t <- total_forets(x)
  expect_equal(c(t$mae, t$biais, t$n), c(2, 1, 1010))
})

test_that("un décalage de position connu est retrouvé", {
  ref <- carte_alea()
  decale <- terra::shift(ref, dx = 3, dy = -1.5) # 2 pixels à l'est, 1 au sud
  decale <- terra::resample(decale, ref, method = "near")
  d <- decalage(decale, ref, portee = 3)
  expect_equal(c(d$dx, d$dy), c(2, 1))
  expect_equal(d$cor, 1, tolerance = 1e-6)
})

test_that("coupe probable seulement si les dates sont éloignées", {
  avant <- terra::rast(ncols = 3, nrows = 1, vals = c(15, 15, 3))
  apres <- terra::rast(ncols = 3, nrows = 1, vals = c(1, 14, 1))
  v <- function(d) as.vector(terra::values(coupe_probable(avant, apres, d, "2024-01-11")))
  expect_equal(v("2023-08-10"), c(1, 0, 0))
  expect_equal(v("2024-01-01"), c(0, 0, 0))
})

test_that("verdicts : seuils de la spec appliqués ligne par ligne", {
  x <- data.frame(foret = rep(c("a", "Ensemble"), 2),
                  carte = rep(c("SPOT", "FORMSpoT"), each = 2), echelle = "10 m",
                  classe = "toutes", jeu = "tout", n = 10,
                  mae = c(4.5, 3, 5, 2.9), biais = c(-2.5, 2, 0, 0))
  v <- verdicts(x)
  expect_equal(v$verdict, c("tenu", "non tenu", "non tenu", "tenu", "non tenu"))
})
