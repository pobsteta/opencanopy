# Calculs du contrôle AlphaEarth (mission 366). Fonctions sans réseau, lues par
# controle_alphaearth.R et par les tests. Un « hectare » est une ligne : foret,
# xr, yr (centre du carré, en mètres depuis le coin sud-ouest de la forêt), ref
# (hauteur moyenne du LiDAR), SPOT, FORMSpoT et les bandes A00 à A63.

# Cas A : chaque forêt est prédite par les cinq autres
plis_foret <- function(d) {
  lapply(unique(d$foret), function(f) {
    list(foret = f, apprend = which(d$foret != f), teste = which(d$foret == f))
  })
}

# Cas B : dans une forêt, une moitié (ouest, est) prédit l'autre ; les hectares
# dont le centre est à `marge` mètres ou moins de la limite sont retirés
plis_moitie <- function(d, limite = 1000, marge = 200) {
  plis <- lapply(unique(d$foret), function(f) {
    ouest <- which(d$foret == f & d$xr < limite - marge)
    est <- which(d$foret == f & d$xr > limite + marge)
    list(list(foret = f, apprend = ouest, teste = est),
         list(foret = f, apprend = est, teste = ouest))
  })
  Filter(function(p) length(p$apprend) && length(p$teste),
         unlist(plis, recursive = FALSE))
}

# Régression ridge sur variables centrées réduites (statistiques du seul
# apprentissage) ; `lambda` peut être un vecteur, une colonne de prédictions par
# valeur
ridge <- function(x, y, x_neuf, lambda) {
  m <- colMeans(x)
  s <- apply(x, 2, stats::sd)
  s[!is.finite(s) | s == 0] <- 1
  z <- scale(x, m, s)
  d <- svd(z)
  uy <- crossprod(d$u, y - mean(y))
  zn <- scale(x_neuf, m, s) %*% d$v
  vapply(lambda, function(l) {
    as.vector(mean(y) + zn %*% (d$d / (d$d^2 + l) * uy))
  }, numeric(nrow(x_neuf)))
}

LAMBDAS <- 10^seq(-2, 5, by = 0.25)

# Pénalité choisie sur les seules données d'apprentissage, un groupe laissé de
# côté à tour de rôle, chaque groupe pesant autant
choisir_lambda <- function(x, y, groupe, lambdas = LAMBDAS) {
  err <- vapply(unique(groupe), function(g) {
    dehors <- groupe == g
    p <- ridge(x[!dehors, , drop = FALSE], y[!dehors],
               x[dehors, , drop = FALSE], lambdas)
    p <- matrix(p, ncol = length(lambdas))
    colMeans(abs(p - y[dehors]))
  }, numeric(length(lambdas)))
  lambdas[which.min(rowMeans(matrix(err, nrow = length(lambdas))))]
}

# Blocs de `cote` mètres, propres à chaque forêt
blocs <- function(d, cote = 500) {
  paste(d$foret, floor(d$xr / cote), floor(d$yr / cote))
}

ajuster_foret <- function(x, y, x_neuf, graine = 366, fils = 4) {
  m <- ranger::ranger(x = x, y = y, num.trees = 500, seed = graine,
                      num.threads = fils)
  stats::predict(m, x_neuf, num.threads = fils)$predictions
}

# Prédictions hors apprentissage. `foret_alea` est le modèle principal ;
# `avec_ridge = FALSE` et `melange` servent à la contre-épreuve (hauteurs
# d'apprentissage mélangées, l'apprentissage seul voit `y`)
valider <- function(d, plis, ajuster = ajuster_foret, avec_ridge = TRUE,
                    melange = NULL) {
  bandes <- grep("^A[0-9]{2}$", names(d), value = TRUE)
  x <- as.matrix(d[, bandes])
  if (!is.null(melange)) set.seed(melange)
  do.call(rbind, lapply(plis, function(p) {
    stopifnot(!any(p$apprend %in% p$teste))
    y <- d$ref[p$apprend]
    if (!is.null(melange)) y <- y[sample.int(length(y))]
    xa <- x[p$apprend, , drop = FALSE]
    xt <- x[p$teste, , drop = FALSE]
    r <- d[p$teste, c("foret", "xr", "yr", "ref", "SPOT", "FORMSpoT")]
    r$AlphaEarth <- ajuster(xa, y, xt)
    if (avec_ridge) {
      # plusieurs forêts : un pli par forêt ; une seule : un pli par bloc
      a <- d[p$apprend, ]
      g <- if (length(unique(a$foret)) > 1) a$foret else blocs(a)
      l <- choisir_lambda(xa, y, g)
      r$ridge <- as.vector(ridge(xa, y, xt, l))
    }
    r$naive <- mean(y)
    r
  }))
}

METHODES <- c("AlphaEarth", "ridge", "naive", "SPOT", "FORMSpoT")

# Erreur absolue moyenne et biais par forêt et par méthode, sur tous les
# hectares puis sur ceux de plus de `seuil` m ; « Ensemble » : chaque forêt pèse
# autant (les forêts sans hectare de plus de `seuil` m ne comptent pas pour eux)
resumer <- function(p, methodes = intersect(METHODES, names(p)), seuil = 20) {
  moy <- function(x) if (length(x)) mean(x) else NA_real_
  r <- do.call(rbind, lapply(methodes, function(m) {
    par <- do.call(rbind, lapply(unique(p$foret), function(f) {
      g <- p[p$foret == f, ]
      e <- g[[m]] - g$ref
      h <- e[g$ref > seuil]
      data.frame(foret = f, methode = m, n = length(e), mae = moy(abs(e)),
                 biais = moy(e), n20 = length(h), mae20 = moy(abs(h)),
                 biais20 = moy(h))
    }))
    ens <- data.frame(foret = "Ensemble", methode = m, n = sum(par$n),
                      mae = mean(par$mae), biais = mean(par$biais),
                      n20 = sum(par$n20), mae20 = mean(par$mae20, na.rm = TRUE),
                      biais20 = mean(par$biais20, na.rm = TRUE))
    rbind(par, ens)
  }))
  rownames(r) <- NULL
  r
}

# Intervalle à 95 % de l'erreur moyenne : blocs de 500 m tirés avec remise dans
# chaque forêt, modèles non réappris
ic_blocs <- function(p, methode, n = 2000, cote = 500, graine = 366) {
  set.seed(graine)
  e <- abs(p[[methode]] - p$ref)
  par <- lapply(split(seq_along(e), factor(p$foret, unique(p$foret))),
                function(i) {
    b <- blocs(p[i, ], cote)
    somme <- tapply(e[i], b, sum)
    nb <- tapply(e[i], b, length)
    replicate(n, {
      k <- sample.int(length(somme), replace = TRUE)
      sum(somme[k]) / sum(nb[k])
    })
  })
  par$Ensemble <- Reduce(`+`, par) / length(par)
  data.frame(foret = names(par), methode = methode,
             bas = vapply(par, stats::quantile, 0, 0.025, names = FALSE),
             haut = vapply(par, stats::quantile, 0, 0.975, names = FALSE),
             row.names = NULL)
}

# Verdict de la spec : erreur moyenne du cas A, AlphaEarth, ensemble
verdict <- function(res, limite = 3) {
  v <- res[res$foret == "Ensemble", ]
  ae <- v$mae[v$methode == "AlphaEarth"]
  naive <- v$mae[v$methode == "naive"]
  data.frame(erreur = ae, limite = limite, naive = naive,
             seuil = if (ae <= limite) "tenu" else "non tenu",
             bat_naive = ae < naive)
}
