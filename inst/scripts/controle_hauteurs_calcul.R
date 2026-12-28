# Calcul d'erreur du contrôle des hauteurs (mission 363). Fonctions sans réseau
# ni modèle, lues par controle_hauteurs.R et par les tests.

# Grille d'un carré de côté `cote` à la résolution `res`, coin sud-ouest donné
grille <- function(x0, y0, res, cote = 2000) {
  n <- ceiling(cote / res - 1e-9)
  terra::rast(xmin = x0, ymin = y0, xmax = x0 + n * res, ymax = y0 + n * res,
              resolution = res, crs = "EPSG:2154")
}

# Référence : MNH LiDAR HD à 0,5 m ramené à 1,5 m par le maximum
# (Open-Canopy : plus grande hauteur dans chaque pixel)
reference_15m <- function(mnh05) terra::aggregate(mnh05, 3, "max", na.rm = TRUE)

# Moyenne à une résolution plus grossière des seuls pixels connus ; une cellule
# connue à moins de `part_min` de sa surface n'est pas comptée
moyenner <- function(carte, cible, part_min = 0.5) {
  m <- terra::resample(carte, cible, method = "average")
  part <- terra::resample(terra::ifel(is.na(carte), 0, 1), cible, method = "average")
  terra::mask(m, part >= part_min, maskvalues = c(0, NA))
}

# Mêmes pixels pour toutes les cartes : NA partout dès qu'une carte est NA
pixels_communs <- function(cartes, masque = NULL) {
  ok <- Reduce(`&`, lapply(cartes, function(r) !is.na(r)))
  if (!is.null(masque)) ok <- ok & !is.na(masque)
  lapply(cartes, function(r) terra::mask(r, ok, maskvalues = c(0, NA)))
}

CLASSES_HAUTEUR <- c("0-5", "5-10", "10-20", "20+")

# Erreur absolue moyenne et biais (carte - référence), au total et par classe de
# hauteur de la référence
erreurs <- function(carte, reference) {
  stopifnot(length(carte) == length(reference))
  ok <- !is.na(carte) & !is.na(reference)
  d <- carte[ok] - reference[ok]
  cl <- cut(reference[ok], c(-Inf, 5, 10, 20, Inf), labels = CLASSES_HAUTEUR,
            right = FALSE)
  un <- function(x, nom) {
    data.frame(classe = nom, n = length(x),
               mae = if (length(x)) mean(abs(x)) else NA_real_,
               biais = if (length(x)) mean(x) else NA_real_)
  }
  do.call(rbind, c(list(un(d, "toutes")),
                   lapply(CLASSES_HAUTEUR, function(k) un(d[cl == k], k))))
}

# Total : chaque forêt pèse autant (moyenne des valeurs par forêt)
total_forets <- function(x) {
  cle <- interaction(x$carte, x$echelle, x$classe, x$jeu, drop = TRUE)
  do.call(rbind, lapply(split(x, cle), function(g) {
    g <- g[g$n > 0, ]
    if (nrow(g) == 0) return(NULL)
    data.frame(foret = "Ensemble", carte = g$carte[1], echelle = g$echelle[1],
               classe = g$classe[1], jeu = g$jeu[1], n = sum(g$n),
               mae = mean(g$mae), biais = mean(g$biais))
  }))
}

# Décalage (en pixels) de la carte qui la corrèle le mieux à la référence.
# dx > 0 : la carte est trop à l'est ; dy > 0 : trop au sud.
decalage <- function(carte, reference, portee = 5) {
  a <- terra::as.matrix(carte, wide = TRUE)
  b <- terra::as.matrix(reference, wide = TRUE)
  stopifnot(identical(dim(a), dim(b)))
  i <- (portee + 1):(nrow(a) - portee)
  j <- (portee + 1):(ncol(a) - portee)
  r <- expand.grid(dx = -portee:portee, dy = -portee:portee)
  r$cor <- mapply(function(dx, dy) {
    stats::cor(as.vector(a[i + dy, j + dx]), as.vector(b[i, j]),
               use = "complete.obs")
  }, r$dx, r$dy)
  meilleur <- r[which.max(r$cor), ]
  data.frame(dx = meilleur$dx, dy = meilleur$dy, cor = meilleur$cor,
             cor_sans = r$cor[r$dx == 0 & r$dy == 0])
}

# Coupe probable entre les deux dates : FORMSpoT passe d'au moins 5 m à moins
# de 5 m d'une année à l'autre (indépendant du LiDAR et de la carte SPOT).
# Dates à 60 jours ou moins : aucune coupe signalée.
coupe_probable <- function(avant, apres, date_image, date_lidar) {
  if (abs(as.numeric(as.Date(date_lidar) - as.Date(date_image))) <= 60) {
    return(avant * 0)
  }
  terra::ifel((avant - apres) >= 5 & apres < 5, 1, 0)
}

# Seuils de la spec, à 10 m, sur les seules classes « toutes » et jeu « tout »
verdicts <- function(x) {
  v <- x[x$echelle == "10 m" & x$classe == "toutes" & x$jeu == "tout", ]
  spot <- v[v$carte == "SPOT", ]
  fs <- v[v$carte == "FORMSpoT", ]
  fs <- fs$mae[match(spot$foret, fs$foret)]
  ens <- spot$foret == "Ensemble"
  ligne <- function(seuil, foret, valeur, limite) {
    data.frame(seuil = seuil, foret = foret, valeur = valeur, limite = limite,
               verdict = ifelse(valeur <= limite, "tenu", "non tenu"))
  }
  rbind(
    ligne("erreur moyenne (ensemble)", "Ensemble", spot$mae[ens], 3),
    ligne("erreur moyenne (forêt)", spot$foret[!ens], spot$mae[!ens], 4),
    ligne("biais absolu", spot$foret, abs(spot$biais), 2),
    ligne("erreur ≤ FORMSpoT", spot$foret[ens], spot$mae[ens], fs[ens]))
}
