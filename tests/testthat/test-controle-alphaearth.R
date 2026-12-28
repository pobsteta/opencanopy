for (s in c("controle_hauteurs_calcul.R", "controle_alphaearth_calcul.R")) {
  source(system.file("scripts", s, package = "opencanopy"), local = TRUE)
}

# Hectares simulés : trois forêts de 20 x 20 carrés, hauteur liée à la bande A00
hectares_simules <- function(forets = c("a", "b", "c")) {
  set.seed(1)
  do.call(rbind, lapply(forets, function(f) {
    g <- expand.grid(xr = seq(50, 1950, 100), yr = seq(50, 1950, 100))
    a <- matrix(rnorm(nrow(g) * 3), ncol = 3,
                dimnames = list(NULL, c("A00", "A01", "A02")))
    ref <- 15 + 5 * a[, 1] + rnorm(nrow(g), sd = 0.5)
    data.frame(foret = f, g, ref = ref, SPOT = ref + 1, FORMSpoT = ref - 2, a)
  }))
}

lineaire <- function(x, y, x_neuf) as.vector(ridge(x, y, x_neuf, 0.01))

test_that("cas A : la forêt prédite n'entre jamais dans l'apprentissage", {
  d <- hectares_simules()
  plis <- plis_foret(d)
  expect_length(plis, 3)
  for (p in plis) {
    expect_setequal(d$foret[p$teste], p$foret)
    expect_false(p$foret %in% d$foret[p$apprend])
    expect_equal(length(p$apprend) + length(p$teste), nrow(d))
  }
  # sans fuite : changer les hauteurs d'une forêt ne change pas ses prédictions
  d2 <- d
  d2$ref[d2$foret == "a"] <- d2$ref[d2$foret == "a"] + 100
  p1 <- valider(d, plis, lineaire)
  p2 <- valider(d2, plis, lineaire)
  for (m in c("AlphaEarth", "ridge", "naive")) {
    expect_equal(p2[[m]][p2$foret == "a"], p1[[m]][p1$foret == "a"])
  }
  expect_equal(p1$naive[p1$foret == "a"][1], mean(d$ref[d$foret != "a"]))
})

test_that("cas B : une moitié prédit l'autre, 200 m retirés de chaque côté", {
  d <- hectares_simules()
  plis <- plis_moitie(d)
  expect_length(plis, 6)
  for (p in plis) {
    expect_true(all(d$foret[c(p$apprend, p$teste)] == p$foret))
    ecart <- outer(d$xr[p$apprend], d$xr[p$teste], function(a, b) abs(a - b))
    expect_gt(min(ecart), 400)
  }
  expect_true(all(abs(d$xr[unlist(lapply(plis, `[[`, "teste"))] - 1000) > 200))
})

test_that("moyenne par hectare sur les seuls pixels comptés", {
  r <- grille(0, 0, 1.5, 201)
  terra::values(r) <- 10
  # moitié ouest du premier hectare (en haut à gauche) à 30 m
  x <- terra::xyFromCell(r, seq_len(terra::ncell(r)))
  r[x[, 1] < 50 & x[, 2] > 101] <- 30
  # hectare en haut à droite compté au quart seulement
  r[x[, 1] > 125 & x[, 2] > 101] <- NA
  v <- terra::values(moyenner(r, grille(0, 0, 100, 200)))[, 1]
  expect_equal(v[1], 20, tolerance = 0.2)
  expect_true(is.na(v[2]))
})

test_that("résumé : chaque forêt pèse autant, grands arbres à part", {
  p <- data.frame(foret = c("a", "b", "b", "b"), xr = 50, yr = 50,
                  ref = c(25, 10, 10, 10), AlphaEarth = c(21, 12, 12, 12),
                  naive = c(15, 15, 15, 15))
  r <- resumer(p)
  ens <- r[r$foret == "Ensemble" & r$methode == "AlphaEarth", ]
  expect_equal(ens$mae, 3) # (4 + 2) / 2, et non 2,5 par hectare
  expect_equal(ens$biais, -1)
  expect_equal(ens$n20, 1)
  expect_equal(ens$mae20, 4)
})

test_that("verdict : seuil à 3 m compris, naïve dite à part", {
  res <- data.frame(foret = "Ensemble", methode = c("AlphaEarth", "naive"),
                    mae = c(3, 2.5))
  v <- verdict(res)
  expect_equal(v$seuil, "tenu")
  expect_false(v$bat_naive)
  res$mae <- c(3.01, 5)
  expect_equal(verdict(res)$seuil, "non tenu")
  expect_true(verdict(res)$bat_naive)
})

test_that("contre-épreuve : hauteurs mélangées, l'erreur rejoint la naïve", {
  d <- hectares_simules()
  plis <- plis_foret(d)
  mae <- function(p, m) {
    r <- resumer(p, m)
    r$mae[r$foret == "Ensemble"]
  }
  p <- valider(d, plis, lineaire, avec_ridge = FALSE)
  m <- valider(d, plis, lineaire, avec_ridge = FALSE, melange = 1)
  expect_lt(mae(p, "AlphaEarth"), 1)
  expect_gt(mae(m, "AlphaEarth"), 0.95 * mae(m, "naive"))
})

test_that("intervalle par blocs : reproductible, autour de l'erreur", {
  d <- hectares_simules()
  d$AlphaEarth <- d$ref + rnorm(nrow(d), sd = 2)
  i <- ic_blocs(d, "AlphaEarth", n = 200)
  expect_equal(i$foret, c("a", "b", "c", "Ensemble"))
  e <- mean(abs(d$AlphaEarth - d$ref))
  expect_true(i$bas[4] < e && e < i$haut[4])
  expect_equal(ic_blocs(d, "AlphaEarth", n = 200), i)
})

test_that("forêt aléatoire : graine fixée, mêmes prédictions", {
  skip_if_not_installed("ranger")
  d <- hectares_simules()
  plis <- plis_foret(d)
  p <- valider(d, plis, avec_ridge = FALSE)
  expect_equal(valider(d, plis, avec_ridge = FALSE)$AlphaEarth, p$AlphaEarth)
})

test_that("ridge : pénalité choisie en laissant chaque groupe entier de côté", {
  # 12 groupes de 5 lignes recopiées, hauteur sans lien avec les bandes : en
  # gardant le groupe, la plus petite pénalité gagnerait ; en le retirant, non
  set.seed(2)
  x <- matrix(rnorm(12 * 10), 12)[rep(1:12, each = 5), ]
  y <- rnorm(12)[rep(1:12, each = 5)]
  g <- rep(letters[1:12], each = 5)
  expect_gte(choisir_lambda(x, y, g), 10)
  expect_lt(choisir_lambda(x, y, seq_along(y)), 1)
  # hauteur exactement linéaire : la plus petite pénalité
  expect_equal(choisir_lambda(x, drop(x[, 1:3] %*% 1:3), g), min(LAMBDAS))

  # le groupe jugé est bien absent de l'apprentissage
  appels <- list()
  espion <- choisir_lambda
  environment(espion) <- list2env(list(ridge = function(x, y, x_neuf, lambda) {
    appels[[length(appels) + 1]] <<- list(apprend = x[, 1], juge = x_neuf[, 1])
    ridge(x, y, x_neuf, lambda)
  }), parent = environment(choisir_lambda))
  espion(x, y, g)
  expect_length(appels, 12)
  for (a in appels) {
    expect_length(a$juge, 5)
    expect_length(a$apprend, 55)
    expect_false(any(a$juge %in% a$apprend))
  }
})

test_that("ridge : mise à l'échelle sur le seul apprentissage", {
  set.seed(3)
  x <- matrix(rnorm(60), 20)
  y <- rnorm(20)
  neuf <- matrix(rnorm(6), 2)
  # ajouter des lignes très éloignées à prédire ne change pas les autres
  expect_equal(ridge(x, y, rbind(neuf, neuf * 1000), 5)[1:2],
               ridge(x, y, neuf, 5)[1:2])
  z <- scale(x)
  zn <- scale(neuf, attr(z, "scaled:center"), attr(z, "scaled:scale"))
  b <- solve(crossprod(z) + diag(5, 3), crossprod(z, y - mean(y)))
  expect_equal(as.vector(ridge(x, y, neuf, 5)), as.vector(mean(y) + zn %*% b))
})

test_that("blocs de 500 m : 16 blocs de 25 hectares par forêt", {
  d <- hectares_simules()
  n <- table(blocs(d))
  expect_length(n, 3 * 16)
  expect_true(all(n == 25))
  expect_equal(length(unique(blocs(data.frame(foret = "a", xr = c(50, 450, 550),
                                              yr = 50)))), 2)
  expect_equal(formals(ic_blocs)$cote, 500)
})

test_that("pas de fuite par les bandes", {
  d <- hectares_simules()
  plis <- plis_foret(d)
  # le modèle ne reçoit que les bandes, et celles du seul apprentissage
  i <- 0
  espion <- function(x, y, x_neuf) {
    i <<- i + 1
    bandes <- as.matrix(d[, c("A00", "A01", "A02")])
    expect_equal(x, bandes[plis[[i]]$apprend, ])
    expect_equal(x_neuf, bandes[plis[[i]]$teste, ])
    lineaire(x, y, x_neuf)
  }
  p1 <- valider(d, plis, espion)
  # changer les bandes d'un hectare prédit ne change pas les autres prédictions
  # de sa forêt
  d2 <- d
  un <- which(d$foret == "a")[1]
  d2[un, c("A00", "A01", "A02")] <- 1000
  p2 <- valider(d2, plis, lineaire)
  autres <- which(p1$foret == "a")[-1]
  for (m in c("AlphaEarth", "ridge", "naive")) {
    expect_equal(p2[[m]][autres], p1[[m]][autres])
  }
})
