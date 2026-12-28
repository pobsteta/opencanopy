#!/usr/bin/env Rscript
# ==============================================================================
# pipeline_aoi_to_chm.R
# Pipeline complet : AOI (GeoPackage) → Ortho IGN RVB+IRC → CHM prédit
#
# Entrée  : fichier aoi.gpkg (zone d'intérêt, n'importe quel CRS)
# Sorties : ortho_rvb.tif, ortho_irc.tif, chm_predicted.tif dans outputs/
#
# Workflow :
#   1. Charger l'AOI depuis aoi.gpkg → reprojection Lambert-93
#   2. Télécharger les ortho IGN RVB + IRC via WMS (tuiles si nécessaire)
#   3. Combiner RVB + PIR en image 4 bandes (R, V, B, PIR)
#   4. Rééchantillonner de 0.20m → 1.5m (résolution SPOT / Open-Canopy)
#   5. Inférence du modèle Open-Canopy (UNet/SMP, 4 canaux) via reticulate
#   6. Mosaïquer et exporter le CHM prédit
#
# Architecture Open-Canopy :
#   - Modèle UNet (smp) avec encodeur ResNet34, 4 canaux → 1 sortie
#   - Modèle PVTv2 (timm) avec pvt_v2_b3, 4 canaux → 1 sortie
#   - Entrée : 4 bandes (R, G, B, NIR), valeurs brutes (PAS de normalisation)
#   - Sortie : hauteur de canopée en mètres (targets stockés en dm / 10)
#   - Checkpoint : PyTorch Lightning, clés préfixées "net.seg_model."
# ==============================================================================

library(terra)
library(sf)
library(fs)
library(curl)

# ==============================================================================
# Configuration
# ==============================================================================

# --- IGN Géoplateforme ---
IGN_WMS_URL      <- "https://data.geopf.fr/wms-r"
IGN_LAYER_ORTHO  <- "ORTHOIMAGERY.ORTHOPHOTOS"
IGN_LAYER_IRC    <- "ORTHOIMAGERY.ORTHOPHOTOS.IRC"

# --- Millésime (NULL = couche la plus récente disponible) ---
# Exemples : "2024", "2023", "2021"...
# Ortho RVB → couche ORTHOIMAGERY.ORTHOPHOTOS{année}
# IRC       → couche ORTHOIMAGERY.ORTHOPHOTOS.IRC.{année}
MILLESIME_ORTHO <- NULL
MILLESIME_IRC   <- NULL

#' Construire le nom de couche WMS en fonction du millésime
#'
#' @param type "ortho" ou "irc"
#' @param millesime Année (chaîne ou numérique), NULL pour la couche courante
#' @return Nom de couche WMS IGN
ign_layer_name <- function(type = c("ortho", "irc"), millesime = NULL) {
  type <- match.arg(type)
  if (is.null(millesime)) {
    if (type == "ortho") return(IGN_LAYER_ORTHO)
    else                 return(IGN_LAYER_IRC)
  }
  millesime <- as.character(millesime)
  if (type == "ortho") {
    return(paste0("ORTHOIMAGERY.ORTHOPHOTOS", millesime))
  } else {
    return(paste0("ORTHOIMAGERY.ORTHOPHOTOS.IRC.", millesime))
  }
}

# --- Résolutions ---
RES_IGN  <- 0.2   # BD ORTHO® IGN
RES_SPOT <- 1.5   # Modèles Open-Canopy (SPOT 6-7)

# --- Modèle Open-Canopy ---
HF_REPO_ID <- "AI4Forest/Open-Canopy"
CONDA_ENV  <- "open_canopy"
N_INPUT_CHANNELS <- 4  # R, G, B, NIR (ordre SPOT 6-7)
# Chemin vers le code source Open-Canopy (optionnel pour PVTv2)
OPEN_CANOPY_SRC <- NULL  # Auto-détecté, téléchargé, ou module embarqué

# --- Limites WMS ---
WMS_MAX_PX <- 4096  # Taille max par requête WMS

# --- Plafond mémoire ---
# Fraction du plafond mémoire du cgroup laissée à terra. Le reste couvre
# l'interpréteur R, reticulate/torch et les objets vivants du pipeline.
TERRA_MEM_FRACTION <- 0.5

#' Lire le plafond mémoire du cgroup courant (Linux)
#'
#' `terra` dimensionne ses décisions « en mémoire vs sur disque » à partir de
#' `/proc/meminfo`, qui n'est pas cgroup-aware : dans un conteneur ou sous un
#' `systemd-run --property=MemoryMax=...`, il voit la RAM de la machine entière
#' et se fait tuer par le cgroup. Cette fonction retrouve le plafond réel.
#'
#' On remonte toute la hiérarchie du cgroup : la contrainte effective est le
#' plus petit plafond rencontré entre la racine et le cgroup du processus.
#'
#' @param racine Racine du système de fichiers cgroup (paramétrable pour les tests)
#' @param proc_cgroup Fichier décrivant le cgroup du processus
#' @return Plafond en octets, ou NA si aucun plafond n'est posé
#' @keywords internal
.limite_memoire_cgroup <- function(racine = "/sys/fs/cgroup",
                                    proc_cgroup = "/proc/self/cgroup") {
  if (.Platform$OS.type != "unix" || !dir.exists(racine)) {
    return(NA_real_)
  }
  lire_octets <- function(chemin) {
    if (!file.exists(chemin)) return(NA_real_)
    val <- tryCatch(readLines(chemin, warn = FALSE)[1],
                    error = function(e) NA_character_)
    if (is.na(val) || identical(val, "max")) return(NA_real_)
    val <- suppressWarnings(as.numeric(val))
    # cgroups v1 code « pas de limite » par une valeur énorme (~2^63)
    if (is.na(val) || val <= 0 || val > 2^53) return(NA_real_)
    val
  }

  limites <- numeric(0)

  # cgroups v2 : /proc/self/cgroup donne "0::<chemin relatif>"
  if (file.exists(proc_cgroup)) {
    lignes <- tryCatch(readLines(proc_cgroup, warn = FALSE),
                       error = function(e) character(0))
    v2 <- grep("^0::", lignes, value = TRUE)
    if (length(v2) > 0) {
      segments <- strsplit(sub("^0::", "", v2[1]), "/", fixed = TRUE)[[1]]
      segments <- segments[nzchar(segments)]
      dossiers <- racine
      if (length(segments) > 0) {
        dossiers <- c(dossiers,
                      file.path(racine,
                                Reduce(function(a, b) paste(a, b, sep = "/"),
                                       segments, accumulate = TRUE)))
      }
      for (d in dossiers) {
        limites <- c(limites, lire_octets(file.path(d, "memory.max")))
      }
    }
  }

  # cgroups v1
  limites <- c(limites,
               lire_octets(file.path(racine, "memory", "memory.limit_in_bytes")))

  limites <- limites[is.finite(limites)]
  if (length(limites) == 0) return(NA_real_)
  min(limites)
}

#' Aligner le budget mémoire de terra sur le plafond du cgroup
#'
#' Sans cela, `terra` conclut qu'un calcul tient en RAM (il voit la mémoire de
#' la machine) alors que le cgroup le tue bien avant : c'est ce qui a produit
#' un SIGKILL au calcul des indices, après une heure, sur un AOI de
#' 233 millions de cellules. Avec `memmax`, `terra` bascule seul sur disque.
#'
#' @param fraction Part du plafond laissée à terra
#' @param ... Passé à [.limite_memoire_cgroup()] (racine du cgroup, pour les tests)
#' @return Le `memmax` appliqué en Go, ou NA si aucun plafond détecté
#' @keywords internal
configurer_memoire_terra <- function(fraction = TERRA_MEM_FRACTION, ...) {
  limite <- .limite_memoire_cgroup(...)
  if (!is.finite(limite)) return(invisible(NA_real_))

  memmax_go <- (limite * fraction) / 1024^3
  if (memmax_go < 0.1) memmax_go <- 0.1
  terraOptions(memmax = memmax_go)
  message(sprintf(
    "Plafond m\u00e9moire du cgroup d\u00e9tect\u00e9 : %.1f Go -> terra limit\u00e9 \u00e0 %.1f Go",
    limite / 1024^3, memmax_go))
  invisible(memmax_go)
}

# ==============================================================================
# 1. Charger et préparer l'AOI
# ==============================================================================

#' Charger l'AOI depuis un fichier GeoPackage
#'
#' @param gpkg_path Chemin vers le fichier .gpkg
#' @param layer Nom de la couche (NULL = première couche)
#' @return sf object en Lambert-93 (EPSG:2154)
load_aoi <- function(gpkg_path, layer = NULL) {
  if (!file.exists(gpkg_path)) {
    stop("Fichier AOI introuvable: ", gpkg_path)
  }

  # Lister les couches disponibles
  layers <- st_layers(gpkg_path)
  message("Couches dans ", basename(gpkg_path), ": ",
          paste(layers$name, collapse = ", "))

  if (is.null(layer)) {
    layer <- layers$name[1]
  }

  aoi <- st_read(gpkg_path, layer = layer, quiet = TRUE)
  message(sprintf("AOI charg\u00e9e: %d entit\u00e9(s), CRS: %s",
                   nrow(aoi), st_crs(aoi)$Name))

  # Reprojection en Lambert-93 si nécessaire
  if (st_crs(aoi)$epsg != 2154) {
    message("Reprojection vers Lambert-93 (EPSG:2154)...")
    aoi <- st_transform(aoi, 2154)
  }

  # Union de toutes les géométries pour obtenir une seule emprise
  aoi_union <- st_union(aoi)

  bbox <- st_bbox(aoi_union)
  message(sprintf("Emprise Lambert-93: [%.0f, %.0f] - [%.0f, %.0f]",
                   bbox["xmin"], bbox["ymin"], bbox["xmax"], bbox["ymax"]))
  message(sprintf("Surface: %.2f ha",
                   as.numeric(st_area(aoi_union)) / 10000))

  return(aoi)
}

#' Rattacher le CRS d'un raster à l'autorité EPSG:2154
#'
#' Les GeoTIFF renvoyés par le WMS IGN portent un WKT dont le *nom* est
#' "EPSG:2154" mais qui n'a pas de bloc d'autorité `ID["EPSG",2154]` : le datum
#' y est "unnamed" et l'ellipsoïde "unretrievable - using WGS84". Conséquence,
#' `sf::st_crs(x)$epsg` y lit `NA`, et tout aval qui écrit un GeoPackage depuis
#' ces rasters (segmentation de houppiers, exports vectoriels) embarque un CRS
#' non rattachable. On le re-tamponne à l'écriture, une fois pour tous les
#' consommateurs, plutôt que de laisser chacun le rattraper à la lecture.
#'
#' Ne touche que les rasters dépourvus de code d'autorité : un raster
#' correctement identifié dans un autre CRS est laissé tel quel (ce serait un
#' bug ailleurs, pas quelque chose à masquer ici).
#'
#' @param r SpatRaster
#' @return le SpatRaster, CRS rattaché à EPSG:2154 si l'autorité manquait
ancrer_crs_l93 <- function(r) {
  if (is.na(crs(r, describe = TRUE)$code)) {
    crs(r) <- "EPSG:2154"
  }
  r
}

# ==============================================================================
# 2. Téléchargement des ortho IGN via WMS (avec tuilage)
# ==============================================================================

#' Télécharger une tuile WMS IGN
#'
#' Effectue des tentatives répétées en cas d'erreurs serveur transitoires
#' (HTTP 5xx, timeouts), avec backoff exponentiel.
#'
#' @param bbox c(xmin, ymin, xmax, ymax) en Lambert-93
#' @param layer Couche WMS
#' @param res_m Résolution en mètres
#' @param dest_file Fichier de sortie
#' @param max_attempts Nombre maximal de tentatives en cas d'échec transitoire
#' @return SpatRaster ou NULL si échec
download_wms_tile <- function(bbox, layer, res_m = RES_IGN, dest_file,
                              max_attempts = 4) {
  xmin <- bbox[1]; ymin <- bbox[2]; xmax <- bbox[3]; ymax <- bbox[4]

  width  <- round((xmax - xmin) / res_m)
  height <- round((ymax - ymin) / res_m)

  # WMS 1.3.0 avec CRS EPSG:2154 : BBOX = xmin,ymin,xmax,ymax (easting, northing)
  wms_url <- paste0(
    IGN_WMS_URL, "?",
    "SERVICE=WMS&VERSION=1.3.0&REQUEST=GetMap",
    "&LAYERS=", layer,
    "&CRS=EPSG:2154",
    "&BBOX=", paste(xmin, ymin, xmax, ymax, sep = ","),
    "&WIDTH=", width,
    "&HEIGHT=", height,
    "&FORMAT=image/geotiff",
    "&STYLES="
  )

  # Erreur transitoire ? (HTTP 5xx, timeouts, resets) → on retente.
  is_transient <- function(msg) {
    grepl("50[234]|timed? ?out|timeout|reset|temporar|operation was aborted",
          msg, ignore.case = TRUE)
  }

  last_err <- NULL
  for (attempt in seq_len(max_attempts)) {
    tmp_file <- tempfile(fileext = ".tif")
    res <- tryCatch({
      curl_download(url = wms_url, destfile = tmp_file, quiet = TRUE)

      # Vérifier que c'est bien un raster (pas un XML d'erreur)
      r <- rast(tmp_file)

      # Assigner / rattacher le CRS : le WMS renvoie soit rien, soit un WKT
      # nommé "EPSG:2154" mais sans bloc d'autorité (cf. ancrer_crs_l93()).
      r <- ancrer_crs_l93(r)

      # Forcer l'emprise correcte
      ext(r) <- ext(xmin, xmax, ymin, ymax)

      # Écrire le fichier final (depuis le temp, pas de conflit)
      writeRaster(r, dest_file, overwrite = TRUE)

      # Libérer la source temp et nettoyer
      r <- rast(dest_file)
      unlink(tmp_file)
      list(ok = TRUE, raster = r)
    }, error = function(e) {
      unlink(tmp_file)
      list(ok = FALSE, message = conditionMessage(e))
    })

    if (isTRUE(res$ok)) return(res$raster)

    last_err <- res$message
    if (attempt < max_attempts && is_transient(last_err)) {
      backoff <- 2 ^ (attempt - 1)  # 1s, 2s, 4s, ...
      message(sprintf("    WMS \u00e9chec transitoire (tentative %d/%d): %s \u2014 nouvel essai dans %ds...",
                      attempt, max_attempts, last_err, backoff))
      Sys.sleep(backoff)
    } else {
      break
    }
  }

  warning("\u00c9chec WMS: ", last_err)
  return(NULL)
}

#' Caler une emprise sur la grille des pixels
#'
#' Élargit l'emprise au multiple de `res_m` le plus proche, vers l'extérieur.
#' Sans ce calage, la dernière tuile WMS de chaque ligne a une résolution
#' légèrement fausse (0.2000001 m) et `terra::merge()` la rééchantillonne.
#'
#' @param bbox c(xmin, ymin, xmax, ymax)
#' @param res_m Résolution en mètres
#' @return c(xmin, ymin, xmax, ymax) calée
#' @keywords internal
.caler_emprise <- function(bbox, res_m) {
  px <- unname(bbox) / res_m
  # La tolérance évite d'ajouter un pixel sur une borne déjà calée
  c(floor(px[1:2] + 1e-6), ceiling(px[3:4] - 1e-6)) * res_m
}

#' Type de données commun à plusieurs rasters
#'
#' `terra` écrit par défaut en `FLT4S` (4 octets par pixel). Sur une grande
#' emprise, une mosaïque de tuiles `INT1U` dépasse alors la limite de 4 Go d'un
#' GeoTIFF et l'écriture échoue (`cannot write values`). On assemble donc dans
#' le type des tuiles, ou dans le plus petit type qui les contient toutes.
#'
#' @param rasters Liste de SpatRasters lus depuis des fichiers
#' @return Nom de type `terra` ; `"FLT4S"` si un type est inconnu (raster en
#'   mémoire)
#' @keywords internal
.type_commun <- function(rasters) {
  types <- unique(unlist(lapply(rasters, terra::datatype)))
  if (length(types) == 1 && nzchar(types)) return(types)

  # Bornes des valeurs que chaque type représente exactement
  bornes <- list(INT1U = c(0, 255), INT1S = c(-128, 127),
                 INT2U = c(0, 65535), INT2S = c(-32768, 32767),
                 INT4U = c(0, 4294967295), INT4S = c(-2147483648, 2147483647))
  if (!all(types %in% c(names(bornes), "FLT4S", "FLT8S"))) return("FLT4S")

  # FLT4S ne représente pas exactement les entiers sur 4 octets
  if ("FLT8S" %in% types) return("FLT8S")
  if ("FLT4S" %in% types) {
    return(if (any(types %in% c("INT4U", "INT4S"))) "FLT8S" else "FLT4S")
  }

  mini <- min(vapply(bornes[types], `[`, numeric(1), 1))
  maxi <- max(vapply(bornes[types], `[`, numeric(1), 2))
  for (type in names(bornes)) {
    if (bornes[[type]][1] <= mini && bornes[[type]][2] >= maxi) return(type)
  }
  "FLT8S"
}

#' Relire une tuile WMS déjà téléchargée, si elle est encore valable
#'
#' Une tuile n'est gardée que si la couche notée à côté d'elle (fichier
#' `.couche`) est celle demandée, si son emprise (à un demi-pixel près), sa
#' résolution, ses 3 bandes et son type `INT1U` sont ceux attendus, et si tous
#' ses pixels se lisent sans erreur ni avertissement.
#'
#' @param fichier Chemin de la tuile
#' @param bbox c(xmin, ymin, xmax, ymax) attendue, en Lambert-93
#' @param layer Couche WMS attendue
#' @param res_m Résolution attendue en mètres
#' @return SpatRaster, ou `NULL` si la tuile doit être téléchargée
#' @keywords internal
.lire_tuile_existante <- function(fichier, bbox, layer, res_m) {
  marque <- paste0(fichier, ".couche")
  if (!file.exists(fichier) || !file.exists(marque)) return(NULL)

  # Un avertissement GDAL signale une lecture douteuse : on retélécharge
  rejeter <- function(e) NULL
  tryCatch({
    if (!identical(readLines(marque), layer)) return(NULL)
    r <- terra::rast(fichier)
    ecart <- abs(as.vector(terra::ext(r)) - bbox[c(1, 3, 2, 4)])
    if (terra::nlyr(r) != 3 ||
        !all(terra::datatype(r) == "INT1U") ||
        any(ecart > res_m / 2) ||
        any(abs(terra::res(r) - res_m) > res_m * 1e-4)) {
      return(NULL)
    }

    # L'en-tête ne suffit pas : lire tous les pixels, par paquets de lignes
    terra::readStart(r)
    on.exit(terra::readStop(r))
    for (ligne in seq(1, terra::nrow(r), by = 512)) {
      n <- min(512, terra::nrow(r) - ligne + 1)
      terra::readValues(r, row = ligne, nrows = n)
    }
    r
  }, warning = rejeter, error = rejeter)
}

#' Télécharger une ortho IGN complète pour une emprise (avec tuilage automatique)
#'
#' Découpe en sous-tuiles si l'emprise dépasse la limite WMS (4096 px)
#'
#' @param bbox c(xmin, ymin, xmax, ymax) en Lambert-93
#' @param layer Couche WMS (RVB ou IRC)
#' @param res_m Résolution en mètres
#' @param output_dir Répertoire de sortie
#' @param prefix Préfixe pour les fichiers
#' @param progress_callback Fonction appelée à chaque étape avec une liste
#'   décrivant l'avancement ; `NULL` pour ne rien émettre
#' @param reutiliser_tuiles Garder les tuiles déjà présentes dans `output_dir`
#'   et encore valables (`TRUE`), ou tout retélécharger (`FALSE`)
#' @return SpatRaster mosaïqué
download_ign_tiled <- function(bbox, layer, res_m = RES_IGN,
                                output_dir, prefix = "ortho",
                                progress_callback = NULL,
                                reutiliser_tuiles = TRUE) {
  bbox <- .caler_emprise(bbox, res_m)
  xmin <- bbox[1]; ymin <- bbox[2]; xmax <- bbox[3]; ymax <- bbox[4]

  # Taille max d'une tuile WMS en mètres
  tile_size_m <- WMS_MAX_PX * res_m  # 4096 * 0.2 = 819.2 m

  # Calculer la grille de tuiles
  x_starts <- seq(xmin, xmax, by = tile_size_m)
  y_starts <- seq(ymin, ymax, by = tile_size_m)

  n_tiles <- length(x_starts) * length(y_starts)
  message(sprintf("T\u00e9l\u00e9chargement %s: %d tuile(s) WMS...", prefix, n_tiles))
  if (is.function(progress_callback)) {
    progress_callback(list(type = "tile_phase_start",
                           prefix = prefix, n_tiles = n_tiles))
  }

  tile_rasters <- list()
  idx <- 1
  n_attempted <- 0

  for (x0 in x_starts) {
    for (y0 in y_starts) {
      x1 <- min(x0 + tile_size_m, xmax)
      y1 <- min(y0 + tile_size_m, ymax)

      # Ignorer les tuiles trop petites
      if ((x1 - x0) < res_m * 2 || (y1 - y0) < res_m * 2) next

      tile_bbox <- c(x0, y0, x1, y1)
      tile_file <- file.path(output_dir,
                              sprintf("%s_tile_%03d.tif", prefix, idx))

      message(sprintf("  Tuile %d/%d [%.0f,%.0f - %.0f,%.0f]...",
                       idx, n_tiles, x0, y0, x1, y1))
      if (is.function(progress_callback)) {
        progress_callback(list(type = "tile", prefix = prefix,
                               idx = idx, n_tiles = n_tiles,
                               bbox = tile_bbox))
      }

      n_attempted <- n_attempted + 1
      r <- if (reutiliser_tuiles) {
        .lire_tuile_existante(tile_file, tile_bbox, layer, res_m)
      }
      if (!is.null(r)) {
        message(sprintf("    tuile %d d\u00e9j\u00e0 pr\u00e9sente, gard\u00e9e", idx))
      } else {
        # La couche n'est not\u00e9e qu'apr\u00e8s un t\u00e9l\u00e9chargement r\u00e9ussi
        marque <- paste0(tile_file, ".couche")
        unlink(marque)
        r <- download_wms_tile(tile_bbox, layer, res_m, tile_file)
        if (!is.null(r)) writeLines(layer, marque)
      }
      if (!is.null(r)) {
        tile_rasters[[idx]] <- r
      }
      idx <- idx + 1
    }
  }

  # Compacter pour éliminer les trous laissés par les tuiles en échec
  # (sinon terra::merge plante avec "[sprc] list element is a: NULL").
  tile_rasters <- Filter(Negate(is.null), tile_rasters)

  if (length(tile_rasters) == 0) {
    stop("Aucune tuile WMS t\u00e9l\u00e9charg\u00e9e avec succ\u00e8s ",
         "(serveur IGN injoignable ? r\u00e9essayez plus tard).")
  }

  n_failed <- n_attempted - length(tile_rasters)
  if (n_failed > 0) {
    warning(sprintf("%d/%d tuile(s) WMS en \u00e9chec : la mosa\u00efque sera incompl\u00e8te. ",
                    n_failed, n_attempted),
            "Pour retenter ces zones, supprimez ortho_rvb.tif et ",
            "ortho_irc.tif (s'ils existent) puis relancez le pipeline.")
  }

  # Mosaïquer si plusieurs tuiles. Qualifier terra::merge et stripper
  # les noms éventuels pour forcer le matching positionnel (cf. le
  # même pattern corrigé dans run_inference()).
  if (length(tile_rasters) == 1) {
    mosaic <- tile_rasters[[1]]
  } else {
    message("Mosa\u00efquage de ", length(tile_rasters), " tuiles...")
    # Écrite sur disque dans le type des tuiles (cf. .type_commun()) : le
    # raster rendu garde ce type, ce qu'un raster en mémoire ne ferait pas.
    mosaic <- terra::merge(terra::sprc(unname(tile_rasters)),
                           filename = tempfile(fileext = ".tif"),
                           datatype = .type_commun(tile_rasters))
  }

  return(mosaic)
}

#' Télécharger les ortho RVB et IRC pour une AOI
#'
#' @param aoi sf object (AOI en Lambert-93)
#' @param output_dir Répertoire de sortie
#' @param res_m Résolution en mètres
#' @param millesime_ortho Millésime ortho RVB (NULL = plus récent)
#' @param millesime_irc Millésime IRC (NULL = plus récent)
#' @param progress_callback Fonction appelée à chaque étape avec une liste
#'   décrivant l'avancement ; `NULL` pour ne rien émettre
#' @param reutiliser_tuiles `FALSE` force le retéléchargement : ni les tuiles
#'   ni `ortho_rvb.tif` / `ortho_irc.tif` déjà présents ne sont réutilisés
#' @return Liste avec rvb, irc (SpatRaster) et millésimes utilisés
download_ortho_for_aoi <- function(aoi, output_dir, res_m = RES_IGN,
                                    millesime_ortho = MILLESIME_ORTHO,
                                    millesime_irc = MILLESIME_IRC,
                                    progress_callback = NULL,
                                    reutiliser_tuiles = TRUE) {
  dir_create(output_dir)

  # Résoudre les couches WMS selon le millésime
  layer_ortho <- ign_layer_name("ortho", millesime_ortho)
  layer_irc   <- ign_layer_name("irc",   millesime_irc)
  label_ortho <- if (is.null(millesime_ortho)) "plus r\u00e9cent" else millesime_ortho
  label_irc   <- if (is.null(millesime_irc))   "plus r\u00e9cent" else millesime_irc

  # Vérifier si les fichiers existent déjà (cache)
  rvb_path <- file.path(output_dir, "ortho_rvb.tif")
  irc_path <- file.path(output_dir, "ortho_irc.tif")

  if (reutiliser_tuiles && file.exists(rvb_path) && file.exists(irc_path)) {
    message("\n=== Ortho IGN d\u00e9j\u00e0 pr\u00e9sentes (cache) ===")
    message(sprintf("  RVB: %s", rvb_path))
    message(sprintf("  IRC: %s", irc_path))
    message("R\u00e9utilisation des fichiers existants (supprimez-les pour forcer le re-t\u00e9l\u00e9chargement).")

    # Les mosaïques mises en cache par une version antérieure peuvent porter
    # le WKT WMS non rattaché : les ancrer avant de les servir à l'aval.
    rvb <- ancrer_crs_l93(rast(rvb_path))
    irc <- ancrer_crs_l93(rast(irc_path))
    # Restaurer les noms de bandes (perdus lors de l'écriture GeoTIFF)
    names(rvb)[1:min(3, nlyr(rvb))] <- c("Rouge", "Vert", "Bleu")[1:min(3, nlyr(rvb))]
    names(irc)[1:min(3, nlyr(irc))] <- c("PIR", "Rouge", "Vert")[1:min(3, nlyr(irc))]

    return(list(rvb = rvb, irc = irc,
                rvb_path = rvb_path, irc_path = irc_path,
                millesime_ortho = millesime_ortho,
                millesime_irc = millesime_irc,
                layer_ortho = layer_ortho,
                layer_irc = layer_irc))
  }

  bbox <- as.numeric(st_bbox(st_union(aoi)))

  message(sprintf("\n=== T\u00e9l\u00e9chargement ortho IGN pour l'AOI ==="))
  message(sprintf("Emprise: %.0f, %.0f - %.0f, %.0f (Lambert-93)",
                   bbox[1], bbox[2], bbox[3], bbox[4]))
  message(sprintf("Taille: %.0f x %.0f m (%.2f ha)",
                   bbox[3] - bbox[1], bbox[4] - bbox[2],
                   (bbox[3] - bbox[1]) * (bbox[4] - bbox[2]) / 10000))
  message(sprintf("Mill\u00e9sime RVB: %s (couche: %s)", label_ortho, layer_ortho))
  message(sprintf("Mill\u00e9sime IRC: %s (couche: %s)", label_irc, layer_irc))

  # --- RVB ---
  message("\n--- Ortho RVB ---")
  rvb <- tryCatch(
    download_ign_tiled(bbox, layer = layer_ortho, res_m = res_m,
                       output_dir = output_dir, prefix = "rvb",
                       progress_callback = progress_callback,
                       reutiliser_tuiles = reutiliser_tuiles),
    error = function(e) {
      if (!is.null(millesime_ortho)) {
        message(sprintf("  Couche %s indisponible, fallback sur %s",
                        layer_ortho, IGN_LAYER_ORTHO))
        layer_ortho <<- IGN_LAYER_ORTHO
        label_ortho <<- "plus r\u00e9cent (fallback)"
        download_ign_tiled(bbox, layer = IGN_LAYER_ORTHO, res_m = res_m,
                           output_dir = output_dir, prefix = "rvb",
                           progress_callback = progress_callback,
                       reutiliser_tuiles = reutiliser_tuiles)
      } else stop(e)
    }
  )
  names(rvb)[1:min(3, nlyr(rvb))] <- c("Rouge", "Vert", "Bleu")[1:min(3, nlyr(rvb))]

  # --- IRC ---
  message("\n--- Ortho IRC ---")
  irc <- tryCatch(
    download_ign_tiled(bbox, layer = layer_irc, res_m = res_m,
                       output_dir = output_dir, prefix = "irc",
                       progress_callback = progress_callback,
                       reutiliser_tuiles = reutiliser_tuiles),
    error = function(e) {
      if (!is.null(millesime_irc)) {
        message(sprintf("  Couche %s indisponible, fallback sur %s",
                        layer_irc, IGN_LAYER_IRC))
        layer_irc <<- IGN_LAYER_IRC
        label_irc <<- "plus r\u00e9cent (fallback)"
        download_ign_tiled(bbox, layer = IGN_LAYER_IRC, res_m = res_m,
                           output_dir = output_dir, prefix = "irc",
                           progress_callback = progress_callback,
                       reutiliser_tuiles = reutiliser_tuiles)
      } else stop(e)
    }
  )
  names(irc)[1:min(3, nlyr(irc))] <- c("PIR", "Rouge", "Vert")[1:min(3, nlyr(irc))]

  # Découper aux limites exactes de l'AOI et sauvegarder les mosaïques finales
  # (CRS rattaché à l'autorité EPSG). Le type des tuiles est imposé, sinon
  # terra écrit en FLT4S et dépasse 4 Go sur une grande emprise.
  aoi_vect <- vect(st_union(aoi))
  crop(ancrer_crs_l93(rvb), aoi_vect, filename = rvb_path, overwrite = TRUE,
       datatype = .type_commun(list(rvb)))
  crop(ancrer_crs_l93(irc), aoi_vect, filename = irc_path, overwrite = TRUE,
       datatype = .type_commun(list(irc)))

  # Recharger depuis les fichiers consolidés pour que les SpatRaster
  # pointent vers ortho_rvb.tif / ortho_irc.tif (et non les tuiles)
  rvb <- rast(rvb_path)
  irc <- rast(irc_path)
  # Restaurer les noms de bandes (perdus lors de l'écriture GeoTIFF)
  names(rvb)[1:min(3, nlyr(rvb))] <- c("Rouge", "Vert", "Bleu")[1:min(3, nlyr(rvb))]
  names(irc)[1:min(3, nlyr(irc))] <- c("PIR", "Rouge", "Vert")[1:min(3, nlyr(irc))]

  message(sprintf("\nRVB sauvegard\u00e9: %s (%d x %d px)", rvb_path, ncol(rvb), nrow(rvb)))
  message(sprintf("IRC sauvegard\u00e9: %s (%d x %d px)", irc_path, ncol(irc), nrow(irc)))

  # Nettoyer les tuiles temporaires (et leurs sidecars GDAL :
  # .tif.aux.xml cache stats terra, .tif.ovr éventuelles pyramides).
  # On passe par fs::dir_ls avec un regexp pour tout attraper en un
  # seul appel.
  tile_files <- dir_ls(
    output_dir,
    regexp = "_tile_[0-9]+\\.tif(\\.aux\\.xml|\\.ovr)?$"
  )
  if (length(tile_files) > 0) fs::file_delete(tile_files)

  return(list(rvb = rvb, irc = irc,
              rvb_path = rvb_path, irc_path = irc_path,
              millesime_ortho = millesime_ortho,
              millesime_irc = millesime_irc,
              layer_ortho = layer_ortho,
              layer_irc = layer_irc))
}

# ==============================================================================
# 3. Rééchantillonnage IGN 0.20m → 1.5m
# ==============================================================================

#' Agréger une ortho IGN de 0.20m vers 1.5m
#'
#' @param ign_raster SpatRaster à 0.20m
#' @return SpatRaster à ~1.5m
#' @keywords internal
resample_to_spot <- function(ign_raster) {
  current_res <- res(ign_raster)[1]
  agg_factor <- round(RES_SPOT / current_res)

  message(sprintf("Agr\u00e9gation: %.2fm \u2192 %.2fm (facteur %dx)",
                   current_res, RES_SPOT, agg_factor))
  message(sprintf("  Avant: %d x %d px", ncol(ign_raster), nrow(ign_raster)))

  r_agg <- aggregate(ign_raster, fact = agg_factor, fun = "mean", na.rm = TRUE)

  message(sprintf("  Apr\u00e8s: %d x %d px", ncol(r_agg), nrow(r_agg)))
  return(r_agg)
}

# ==============================================================================
# 4. Inférence Open-Canopy via Python (reticulate)
# ==============================================================================

#' Python déjà lancé par reticulate, sans en lancer un
#'
#' `reticulate::py_config()` démarre Python s'il ne l'est pas : l'appeler avant
#' `use_python()` lie la session au Python par défaut (un env `uv` temporaire
#' avec les versions récentes de reticulate), et ce choix est définitif.
#'
#' @return Chemin du Python lancé, ou `""`
#' @keywords internal
.python_deja_lance <- function() {
  if (!reticulate::py_available(initialize = FALSE)) return("")
  tryCatch(reticulate::py_config()$python, error = function(e) "")
}

#' Locate the open_canopy conda env Python executable.
#'
#' Tries, in order:
#' 1. `RETICULATE_PYTHON` env var if it points to a `…/open_canopy/bin/python`
#' 2. `reticulate::py_config()$python` if already bound to open_canopy
#' 3. Canonical conda install paths (miniforge3, miniconda3, anaconda3, mambaforge)
#' 4. `CONDA_PREFIX` when it looks like the base install (→ `envs/open_canopy`)
#' 5. `reticulate::conda_list()` — last resort, known to return garbage on
#'    some boxes (single pseudo-entry "envs").
#'
#' @return Character path to a python executable, or NA if none is found.
#' @noRd
.find_open_canopy_python <- function() {
  is_win <- .Platform$OS.type == "windows"
  py_leaf <- if (is_win) file.path("Scripts", "python.exe") else file.path("bin", "python")

  looks_like_open_canopy <- function(path) {
    nzchar(path) && file.exists(path) &&
      grepl(paste0(.Platform$file.sep, CONDA_ENV, .Platform$file.sep), path, fixed = TRUE)
  }

  # 1. User override via RETICULATE_PYTHON
  env_py <- Sys.getenv("RETICULATE_PYTHON", "")
  if (looks_like_open_canopy(env_py)) return(env_py)

  # 2. Already bound (e.g. user did reticulate::use_python() earlier)
  current <- .python_deja_lance()
  if (looks_like_open_canopy(current)) return(current)

  # 3. Canonical conda install paths
  home <- Sys.getenv("HOME", unset = path.expand("~"))
  candidate_roots <- c(
    Sys.getenv("CONDA_PREFIX_1", ""),  # base when in sub-env
    Sys.getenv("MAMBA_ROOT_PREFIX", ""),
    file.path(home, "miniforge3"),
    file.path(home, "mambaforge"),
    file.path(home, "miniconda3"),
    file.path(home, "anaconda3"),
    file.path(home, ".conda"),
    "/opt/miniforge3", "/opt/miniconda3", "/opt/anaconda3",
    "/usr/local/miniforge3", "/usr/local/miniconda3"
  )
  for (root in candidate_roots) {
    if (!nzchar(root)) next
    cand <- file.path(root, "envs", CONDA_ENV, py_leaf)
    if (file.exists(cand)) return(cand)
  }

  # 4. CONDA_PREFIX pointing at the base install
  cp <- Sys.getenv("CONDA_PREFIX", "")
  if (nzchar(cp)) {
    cand <- file.path(cp, "envs", CONDA_ENV, py_leaf)
    if (file.exists(cand)) return(cand)
    # Maybe CONDA_PREFIX already points at open_canopy
    cand2 <- file.path(cp, py_leaf)
    if (looks_like_open_canopy(cand2)) return(cand2)
  }

  # 5. reticulate::conda_list() — unreliable on some systems
  envs <- tryCatch(reticulate::conda_list(), error = function(e) NULL)
  if (!is.null(envs) && nrow(envs) > 0) {
    idx <- which(envs$name == CONDA_ENV)
    if (length(idx) == 1L && file.exists(envs$python[idx])) {
      return(envs$python[idx])
    }
  }

  NA_character_
}

#' Configurer l'environnement Python
#'
#' Vérifie que les modules Python nécessaires sont disponibles.
#' Python (torch, rasterio, segmentation_models_pytorch, timm,
#' numpy) est TOUJOURS requis pour l'inférence — c'est là que
#' tourne le modèle PVTv2/UNet. Le package R `hfhub` remplace
#' seulement le sous-module Python `huggingface_hub` pour
#' l'étape de téléchargement du checkpoint, ce qui fait une
#' dépendance Python en moins mais ne dispense jamais d'une
#' installation Python complète.
setup_python <- function() {

  target <- .find_open_canopy_python()
  current <- .python_deja_lance()
  already_bound <- nzchar(current)

  if (!is.na(target)) {
    # Found a valid open_canopy python. Bind reticulate to it if not
    # already done — reticulate cannot switch once initialized, so if
    # the user already bound a *different* Python we abort with a
    # clear message instead of silently falling back.
    if (already_bound && !identical(normalizePath(current, mustWork = FALSE),
                                    normalizePath(target,  mustWork = FALSE))) {
      stop(
        "reticulate is already bound to a different Python:\n",
        "  current: ", current, "\n",
        "  target : ", target, "\n",
        "Restart your R session with:\n",
        "  Sys.setenv(RETICULATE_PYTHON = \"", target, "\")\n",
        "before loading any package that uses reticulate, or add\n",
        "RETICULATE_PYTHON=", target, "\n",
        "to your ~/.Renviron.",
        call. = FALSE
      )
    }
    if (!already_bound) {
      reticulate::use_python(target, required = TRUE)
    }
    message("  Env conda '", CONDA_ENV, "' d\u00e9tect\u00e9: ", target)
  } else {
    # No open_canopy env found via any method. Fall through to whatever
    # reticulate picked (if anything); the module checks below will
    # report what's missing. Report clearly what was tried.
    message("  AVERTISSEMENT: env conda '", CONDA_ENV,
            "' introuvable via RETICULATE_PYTHON, chemins canoniques ",
            "(miniforge3/miniconda3/anaconda3/mambaforge) ou reticulate::conda_list().")
    if (already_bound) {
      message("  Python actuellement utilis\u00e9 : ", current)
    }
  }

  # Modules Python essentiels pour l'inférence (toujours requis).
  # Le modèle PVTv2/UNet tourne via reticulate ; ces modules ne
  # peuvent PAS être remplacés par des équivalents R.
  modules_core <- c("torch", "numpy", "rasterio",
                     "segmentation_models_pytorch", "timm")
  # Le sous-module Python `huggingface_hub` ne sert qu'au download
  # du checkpoint. `hfhub` R fait la même chose sans ce sous-module.
  has_hfhub_r <- requireNamespace("hfhub", quietly = TRUE)

  ok <- TRUE
  for (mod in modules_core) {
    avail <- reticulate::py_module_available(mod)
    message(sprintf("  Python %s: %s", mod, ifelse(avail, "OK", "MANQUANT")))
    if (!avail) ok <- FALSE
  }

  # huggingface_hub Python est requis pour le download du modèle
  # SAUF si le package R hfhub est installé (remplacement pour le
  # seul téléchargement, pas pour l'inférence).
  if (has_hfhub_r) {
    message("  T\u00e9l\u00e9chargement HF : hfhub (R) OK \u2014 remplace le sous-module Python huggingface_hub.")
  } else {
    hf_avail <- reticulate::py_module_available("huggingface_hub")
    message(sprintf("  Python huggingface_hub: %s",
                     ifelse(hf_avail, "OK", "MANQUANT")))
    if (!hf_avail) ok <- FALSE
  }

  if (!ok) {
    pip_cmd <- "  pip install torch torchvision numpy rasterio segmentation-models-pytorch timm"
    if (!has_hfhub_r) {
      pip_cmd <- paste0(pip_cmd, " huggingface_hub")
    }
    stop("Modules Python manquants pour l'inf\u00e9rence. ",
         "Installez-les dans l'env '", CONDA_ENV, "' :\n",
         "  conda activate ", CONDA_ENV, "\n", pip_cmd,
         "\n\nAstuce : `install.packages('hfhub')` c\u00f4t\u00e9 R permet de sauter ",
         "la d\u00e9pendance Python huggingface_hub (uniquement pour le ",
         "t\u00e9l\u00e9chargement du mod\u00e8le) ; torch / rasterio / smp / timm ",
         "restent indispensables pour faire tourner l'inf\u00e9rence.")
  }
}

#' Trouver le nom du fichier checkpoint dans le dataset HF via l'API
#'
#' Interroge l'API Hugging Face pour découvrir les fichiers checkpoint
#' disponibles dans le répertoire pretrained_models/ du dataset.
#'
#' @param repo_id Identifiant du dépôt HF (ex: "AI4Forest/Open-Canopy")
#' @param model_name "unet" ou "pvtv2" pour filtrer
#' @return Chemin du fichier checkpoint dans le dépôt, ou NULL
find_checkpoint_name <- function(repo_id = HF_REPO_ID,
                                  model_name = "pvtv2") {
  url <- paste0("https://huggingface.co/api/datasets/", repo_id)
  resp <- tryCatch(
    httr2::request(url) |> httr2::req_perform(),
    error = function(e) NULL
  )
  if (is.null(resp)) return(NULL)

  info <- jsonlite::fromJSON(httr2::resp_body_string(resp))
  files <- info$siblings$rfilename
  ckpt_files <- files[grepl("^pretrained_models/.*\\.ckpt$", files)]
  if (length(ckpt_files) == 0) return(NULL)

  # Filtrer par nom de modèle
  pattern <- switch(model_name,
    unet  = "unet|smp",
    pvtv2 = "pvt|pvtv2",
    model_name
  )
  matches <- ckpt_files[grep(pattern, ckpt_files, ignore.case = TRUE)]
  if (length(matches) > 0) return(matches[1])
  return(ckpt_files[1])
}

#' Résoudre le chemin réel d'un fichier HuggingFace cache
#'
#' Sur Windows, le cache HF utilise des symlinks (snapshots/ → blobs/)
#' qui ne fonctionnent pas sans le mode développeur. Cette fonction
#' résout le chemin réel ou copie le fichier blob si nécessaire.
#'
#' @param path Chemin retourné par hub_download
#' @return Chemin réel accessible
#' @keywords internal
.resolve_hf_path <- function(path) {
  path <- as.character(path)

  # Si le fichier est directement lisible, tout va bien
  # suppressWarnings : sur Windows, file.size() sur un symlink HF
  # génère un avertissement "Nom de répertoire non valide"
  readable <- suppressWarnings(
    file.exists(path) && !is.na(file.size(path)) && file.size(path) > 0
  )
  if (readable) {
    return(normalizePath(path, winslash = "/"))
  }

  # Sur Windows : le symlink snapshots/xxx/file → blobs/yyy ne marche pas
  # Chercher le fichier dans le dossier blobs/ du même repo
  if (.Platform$OS.type == "windows" && grepl("snapshots", path)) {
    repo_dir <- sub("/snapshots/.*$", "", path)
    blobs_dir <- file.path(repo_dir, "blobs")

    if (dir.exists(blobs_dir)) {
      # Les blobs sont nommés par leur hash SHA256
      # Chercher le plus gros fichier .ckpt-compatible (le checkpoint)
      blobs <- list.files(blobs_dir, full.names = TRUE)
      if (length(blobs) > 0) {
        sizes <- suppressWarnings(file.size(blobs))
        # Prendre le plus gros blob (le checkpoint est le plus volumineux)
        best <- blobs[which.max(sizes)]
        best_size <- suppressWarnings(file.size(best))
        if (!is.na(best_size) && best_size > 1e6) {
          message("  Windows: r\u00e9solution symlink HF \u2192 ", best)
          return(normalizePath(best, winslash = "/"))
        }
      }
    }

    # Alternative : lire le fichier symlink comme texte
    # (HF crée parfois un fichier texte contenant le hash du blob)
    path_size <- suppressWarnings(file.size(path))
    if (file.exists(path) && !is.na(path_size) && path_size < 200) {
      blob_hash <- trimws(readLines(path, n = 1, warn = FALSE))
      blob_path <- file.path(repo_dir, "blobs", blob_hash)
      blob_size <- suppressWarnings(file.size(blob_path))
      if (file.exists(blob_path) && !is.na(blob_size) && blob_size > 1e6) {
        message("  Windows: r\u00e9solution hash HF \u2192 ", blob_path)
        return(normalizePath(blob_path, winslash = "/"))
      }
    }

    warning("Chemin HuggingFace inaccessible: ", path, "\n",
            "  Activez le mode d\u00e9veloppeur Windows ou t\u00e9l\u00e9chargez le mod\u00e8le manuellement.")
  }

  path
}

#' Télécharger le modèle pré-entraîné depuis Hugging Face
#'
#' Pour l'étape téléchargement uniquement, utilise le package R
#' hfhub (sans passer par le sous-module Python huggingface_hub).
#' Fallback sur huggingface_hub Python si hfhub n'est pas
#' installé. L'inférence qui suit nécessite toujours Python
#' (torch, rasterio, smp, timm).
#'
#' @param model_name "unet" ou "pvtv2"
#' @return Chemin local du modèle
download_model <- function(model_name = "pvtv2") {
  message("T\u00e9l\u00e9chargement du mod\u00e8le: ", model_name)
  message("Depuis: ", HF_REPO_ID)

  # --- Méthode 1 : hfhub R natif (préféré) ---
  if (requireNamespace("hfhub", quietly = TRUE)) {
    ckpt_name <- find_checkpoint_name(HF_REPO_ID, model_name)
    if (!is.null(ckpt_name)) {
      message("  T\u00e9l\u00e9chargement via hfhub (R natif): ", ckpt_name)
      tryCatch({
        local_path <- hfhub::hub_download(HF_REPO_ID, ckpt_name,
                                            repo_type = "dataset")
        local_path <- .resolve_hf_path(local_path)
        message("  Mod\u00e8le t\u00e9l\u00e9charg\u00e9: ", local_path)
        return(local_path)
      }, error = function(e) {
        message("  hfhub \u00e9chou\u00e9: ", e$message, " \u2192 fallback Python")
      })
    }
  }

  # --- Méthode 2 : Python huggingface_hub (fallback) ---
  hf_hub <- reticulate::import("huggingface_hub")

  # Vérifier que le token HuggingFace est configuré (dataset gated)
  token <- Sys.getenv("HF_TOKEN", unset = "")
  if (token == "") {
    tryCatch({
      stored <- hf_hub$HfFolder$get_token()
      if (is.null(stored) || stored == "") stop("no token")
    }, error = function(e) {
      message("ATTENTION: Aucun token HuggingFace d\u00e9tect\u00e9.")
      message("Le dataset AI4Forest/Open-Canopy est en acc\u00e8s restreint.")
      message("Connectez-vous d'abord avec l'une de ces m\u00e9thodes :")
      message("  1. Dans R:     Sys.setenv(HF_TOKEN = 'hf_votre_token')")
      message("  2. En terminal: huggingface-cli login")
      message("  3. Cr\u00e9ez un token sur: https://huggingface.co/settings/tokens")
    })
  }

  message("Recherche des checkpoints via Python huggingface_hub...")

  tryCatch({
    api <- hf_hub$HfApi()

    all_files <- tryCatch({
      files <- api$list_repo_files(HF_REPO_ID, repo_type = "dataset")
      reticulate::iterate(files)
    }, error = function(e) {
      tree <- api$list_repo_tree(
        HF_REPO_ID,
        path_in_repo = "pretrained_models",
        repo_type = "dataset"
      )
      items <- tryCatch(reticulate::iterate(tree), error = function(e2) as.list(tree))
      paths <- character(0)
      for (item in items) {
        p <- tryCatch(item$path, error = function(e3)
          tryCatch(item$rfilename, error = function(e4)
            tryCatch(as.character(item), error = function(e5) "")))
        if (nzchar(p)) paths <- c(paths, p)
      }
      paths
    })

    ckpt_files <- character(0)
    for (f in all_files) {
      fname <- as.character(f)
      if (grepl("^pretrained_models/", fname) && grepl("\\.ckpt$", fname)) {
        ckpt_files <- c(ckpt_files, basename(fname))
      }
    }

    if (length(ckpt_files) == 0) {
      stop("Aucun fichier .ckpt trouv\u00e9 dans pretrained_models/")
    }

    message("Checkpoints disponibles:")
    for (f in ckpt_files) message("  - ", f)

    pattern <- switch(model_name,
      unet  = "unet|smp",
      pvtv2 = "pvt|pvtv2",
      model_name
    )
    match_idx <- grep(pattern, ckpt_files, ignore.case = TRUE)

    if (length(match_idx) == 0) {
      message("Aucun match pour '", model_name, "', utilisation du premier checkpoint.")
      target_file <- ckpt_files[1]
    } else {
      target_file <- ckpt_files[match_idx[1]]
    }

    message("T\u00e9l\u00e9chargement: ", target_file)
    local_path <- hf_hub$hf_hub_download(
      repo_id  = HF_REPO_ID,
      filename = paste0("pretrained_models/", target_file),
      repo_type = "dataset"
    )
    local_path <- .resolve_hf_path(local_path)
    message("Mod\u00e8le: ", local_path)
    return(local_path)

  }, error = function(e) {
    message("Impossible de lister le dataset HuggingFace: ", e$message)
    message("Le dataset est peut-\u00eatre priv\u00e9 (gated). V\u00e9rifiez votre HF_TOKEN.")
    message("")
    message("Alternatives :")
    message("  1. D\u00e9finir votre token : Sys.setenv(HF_TOKEN = 'hf_...')")
    message("  2. Se connecter via CLI : huggingface-cli login")
    message("  3. Installer hfhub R : install.packages('hfhub')")
    message("  4. Fournir le chemin manuellement :")
    message('     result <- pipeline_aoi_to_chm("data/aoi.gpkg",')
    message('       model_path = "chemin/vers/checkpoint.ckpt")')
    stop("\u00c9chec du t\u00e9l\u00e9chargement du mod\u00e8le.", call. = FALSE)
  })
}

#' Télécharger le code source Open-Canopy
#'
#' Clone le dépôt GitHub Open-Canopy dans un dossier cache local.
#' Réutilise le clone existant si déjà présent.
#'
#' @param dest Dossier de destination (NULL = cache utilisateur)
#' @param force Forcer le re-téléchargement même si déjà présent
#' @return Chemin vers le dossier Open-Canopy cloné, ou NULL en cas d'échec
#' @export
download_open_canopy_src <- function(dest = NULL, force = FALSE) {
  repo_url <- "https://github.com/fajwel/Open-Canopy.git"

  # Dossier cache par défaut
  if (is.null(dest)) {
    cache_dir <- tools::R_user_dir("opencanopy", "cache")
    dest <- file.path(cache_dir, "Open-Canopy")
  }

  # Vérifier si déjà présent
  if (dir.exists(file.path(dest, "src", "models")) && !force) {
    message("Open-Canopy source d\u00e9j\u00e0 en cache: ", dest)
    return(dest)
  }

  # Vérifier que git est disponible
  git_ok <- tryCatch({
    res <- system2("git", "--version", stdout = TRUE, stderr = TRUE)
    length(res) > 0
  }, error = function(e) FALSE)

  if (!git_ok) {
    message("git n'est pas disponible, t\u00e9l\u00e9chargement par archive ZIP")
    return(.download_open_canopy_zip(dest))
  }

  # Clone superficiel (seulement le dernier commit)
  message("Clonage d'Open-Canopy (shallow clone)...")
  dir.create(dirname(dest), recursive = TRUE, showWarnings = FALSE)

  # Supprimer le dossier incomplet si force
  if (force && dir.exists(dest)) {
    unlink(dest, recursive = TRUE)
  }

  res <- tryCatch({
    system2("git", c("clone", "--depth", "1", repo_url, dest),
            stdout = TRUE, stderr = TRUE)
  }, error = function(e) {
    message("Erreur git clone: ", e$message)
    return(NULL)
  })

  if (dir.exists(file.path(dest, "src", "models"))) {
    message("Open-Canopy source t\u00e9l\u00e9charg\u00e9: ", dest)
    return(dest)
  }

  message("Le clone git a \u00e9chou\u00e9, tentative par archive ZIP...")
  .download_open_canopy_zip(dest)
}

#' Télécharger Open-Canopy par archive ZIP (fallback sans git)
#' @param dest Dossier de destination
#' @return Chemin vers le dossier Open-Canopy, ou NULL en cas d'échec
#' @keywords internal
.download_open_canopy_zip <- function(dest) {
  zip_url <- "https://github.com/fajwel/Open-Canopy/archive/refs/heads/main.zip"
  tmp_zip <- tempfile(fileext = ".zip")

  tryCatch({
    dir.create(dirname(dest), recursive = TRUE, showWarnings = FALSE)
    message("T\u00e9l\u00e9chargement de l'archive Open-Canopy...")
    download.file(zip_url, tmp_zip, mode = "wb", quiet = TRUE)

    # Extraire dans un dossier temporaire
    tmp_dir <- tempfile("oc_extract_")
    utils::unzip(tmp_zip, exdir = tmp_dir)
    unlink(tmp_zip)

    # GitHub nomme le dossier "Open-Canopy-main"
    extracted <- list.dirs(tmp_dir, recursive = FALSE, full.names = TRUE)
    if (length(extracted) == 1) {
      if (dir.exists(dest)) unlink(dest, recursive = TRUE)
      file.rename(extracted[1], dest)
      unlink(tmp_dir, recursive = TRUE)
    }

    if (dir.exists(file.path(dest, "src", "models"))) {
      message("Open-Canopy source t\u00e9l\u00e9charg\u00e9 (ZIP): ", dest)
      return(dest)
    }

    message("Extraction r\u00e9ussie mais structure inattendue dans: ", dest)
    return(NULL)
  }, error = function(e) {
    message("\u00c9chec du t\u00e9l\u00e9chargement ZIP: ", e$message)
    return(NULL)
  })
}

#' Découper un raster en tuiles pour l'inférence
#'
#' Toutes les tuiles ont **exactement les mêmes dimensions en pixels** : la
#' dernière colonne / ligne est décalée vers l'intérieur au lieu d'être rognée.
#' Deux raisons, à l'origine de l'effet de bord observé sur la mosaïque :
#'   - le modèle PVTv2 est reconstruit avec un `img_size` déduit de la taille
#'     de la tuile ; des tuiles de tailles différentes donnaient des géométries
#'     de tête de segmentation différentes, donc des prédictions incohérentes
#'     entre le cœur et la bordure de l'AOI ;
#'   - les tuiles rognées étaient complétées côté Python par des **zéros**,
#'     c'est-à-dire une bande noire artificielle que le modèle voit comme du
#'     sol nu.
#'
#' Le chevauchement (200 m par défaut, ~133 px à 1.5 m) alimente le fondu
#' pondéré de [mosaiquer_predictions()].
#'
#' @param r SpatRaster (déjà à 1.5m)
#' @param tile_size Taille des tuiles en mètres
#' @param overlap Chevauchement en mètres
#' @return Liste nommée de SpatRasters, portant les attributs `margin_x` et
#'   `margin_y` (largeur du fondu, en pixels)
#' @keywords internal
make_inference_tiles <- function(r, tile_size = 1000, overlap = 200) {
  res_x <- res(r)[1]
  res_y <- res(r)[2]

  # Dimensions en pixels, bornées par la taille du raster
  nx <- min(ncol(r), max(32L, as.integer(round(tile_size / res_x))))
  ny <- min(nrow(r), max(32L, as.integer(round(tile_size / res_y))))

  ox <- min(nx - 1L, as.integer(round(overlap / res_x)))
  oy <- min(ny - 1L, as.integer(round(overlap / res_y)))

  col_starts <- .tile_starts(ncol(r), nx, nx - ox)
  row_starts <- .tile_starts(nrow(r), ny, ny - oy)

  tiles <- list()
  for (c0 in col_starts) {
    for (r0 in row_starts) {
      x0 <- xmin(r) + (c0 - 1) * res_x
      y1 <- ymax(r) - (r0 - 1) * res_y
      y0 <- y1 - ny * res_y
      tile <- crop(r, ext(x0, x0 + nx * res_x, y0, y1))
      tiles[[sprintf("tile_%06.0f_%07.0f", x0, y0)]] <- tile
    }
  }

  # Le fondu ne porte que sur la moitié du recouvrement de chaque côté :
  # au milieu de la zone commune, les deux tuiles pèsent le même poids.
  attr(tiles, "margin_x") <- ox %/% 2L
  attr(tiles, "margin_y") <- oy %/% 2L

  message(sprintf(
    "%d tuile(s) de %d x %d px (%.0f x %.0f m, recouvrement %.0f m) pour l'inf\u00e9rence",
    length(tiles), nx, ny, nx * res_x, ny * res_y, ox * res_x))
  return(tiles)
}

#' Positions de départ (1-based) d'un découpage régulier et couvrant
#'
#' La dernière tuile est **décalée** pour finir exactement sur le bord du
#' raster, de sorte que toutes gardent la même taille.
#'
#' @param n Nombre total de pixels sur l'axe
#' @param size Taille d'une tuile en pixels
#' @param step Pas entre deux tuiles en pixels
#' @return Vecteur entier d'indices de départ
#' @keywords internal
.tile_starts <- function(n, size, step) {
  if (n <= size) return(1L)
  last <- as.integer(n - size + 1L)
  s <- seq.int(1L, last, by = max(1L, step))
  if (s[length(s)] != last) s <- c(s, last)
  as.integer(s)
}

#' Poids de fondu (taper linéaire) d'une tuile
#'
#' Poids proche de 0 sur les `margin` pixels de bordure, 1 au cœur. Les pixels
#' de bord — les moins fiables, le modèle n'y voit qu'un contexte tronqué —
#' pèsent ainsi peu face au cœur de la tuile voisine.
#'
#' @param x SpatRaster tuile (gabarit géométrique)
#' @param margin_x,margin_y Largeur du fondu en pixels
#' @return SpatRaster mono-bande de poids dans ]0, 1]
#' @keywords internal
.feather_weights <- function(x, margin_x, margin_y) {
  taper <- function(n, m) {
    if (m < 1) return(rep(1, n))
    i <- seq_len(n)
    pmax(pmin(1, pmin(i, n - i + 1) / (m + 1)), 1e-3)
  }
  wx <- taper(ncol(x), margin_x)
  wy <- taper(nrow(x), margin_y)
  # terra remplit ligne par ligne
  setValues(rast(x[[1]]), rep(wy, each = ncol(x)) * rep(wx, times = nrow(x)))
}

#' Recoller les prédictions par moyenne pondérée (fondu sur le recouvrement)
#'
#' Remplace `terra::merge()`, qui conservait brutalement la valeur de la
#' première tuile dans la zone de recouvrement et laissait donc une couture
#' nette à chaque limite de tuile.
#'
#' Les NA sont exclus de la moyenne (poids nul) : une tuile partiellement
#' invalide n'efface plus les valeurs de ses voisines.
#'
#' @param preds Liste de SpatRasters prédits (même grille, même résolution)
#' @param margin_x,margin_y Largeur du fondu en pixels
#' @return SpatRaster mosaïqué
#' @keywords internal
mosaiquer_predictions <- function(preds, margin_x = 0L, margin_y = 0L) {
  if (length(preds) == 1) return(preds[[1]])

  num <- vector("list", length(preds))
  den <- vector("list", length(preds))
  for (i in seq_along(preds)) {
    p <- preds[[i]]
    valide <- !is.na(p)
    w <- ifel(valide, .feather_weights(p, margin_x, margin_y), 0)
    num[[i]] <- ifel(valide, p, 0) * w
    den[[i]] <- w
  }

  somme <- terra::mosaic(terra::sprc(num), fun = "sum")
  poids <- terra::mosaic(terra::sprc(den), fun = "sum")
  ifel(poids > 0, somme / poids, NA)
}

# ------------------------------------------------------------------------------
# Inférence : modèle chargé une seule fois, prédiction par tuile
# ------------------------------------------------------------------------------
#
# Le checkpoint (~520 Mo) et la reconstruction du réseau étaient payés à
# *chaque* tuile : sur un AOI de 15 tuiles, 15 lectures du checkpoint (24 Go
# d'E/S mesurés) et 15 reconstructions de PVTv2-b3. Le modèle vit désormais
# dans l'environnement `reticulate` persistant : `init_inference_model()`
# le construit une fois, `predict_tile()` ne fait plus que lire le raster,
# la passe avant et l'écriture.

# Cache R du modèle Python (clé = checkpoint + architecture + canaux + img_size)
.cache_modele_inference <- new.env(parent = emptyenv())

#' Clé d'identité du modèle d'inférence
#'
#' Deux appels qui produisent la même clé réutilisent le modèle déjà construit ;
#' toute différence force une reconstruction. `img_size` est arrondi au multiple
#' de 32 supérieur, comme l'exige la réduction ×32 du PVTv2 : deux tuiles de
#' tailles voisines partagent donc le même modèle.
#'
#' @param model_path Chemin du checkpoint, déjà résolu
#' @param model_name "unet" ou "pvtv2"
#' @param num_bands Nombre de canaux d'entrée
#' @param img_size Taille de référence, arrondie au multiple de 32 supérieur
#' @return Chaîne de caractères identifiant le modèle
#' @keywords internal
.cle_modele_inference <- function(model_path, model_name, num_bands, img_size) {
  img_size <- as.integer(ceiling(img_size / 32) * 32)
  paste(model_path, model_name, num_bands, img_size, sep = "|")
}

# Script Python d'initialisation : charge le checkpoint et construit le modèle,
# puis le laisse dans `_OC_MODEL` (environnement `__main__` de reticulate).
.PY_INIT_MODELE <- '
import sys
import os
import gc
import torch
import torch.nn as nn
import numpy as np

ckpt_path = "__MODEL_PATH__"
model_name = "__MODEL_NAME__"
oc_src = "__OC_SRC__"
embedded_py = "__EMBEDDED_PY__"
num_bands = int("__NUM_BANDS__")
_img_size = int("__IMG_SIZE__")

# Ajouter Open-Canopy au path avant chargement (le checkpoint peut
# referencer des classes du module src)
if oc_src and os.path.isdir(oc_src):
    if oc_src not in sys.path:
        sys.path.insert(0, oc_src)
        print(f"Open-Canopy source ajoute au path: {oc_src}")

# Ajouter le module embarque au path (pour PVTv2 sans repo externe)
if embedded_py and os.path.isdir(embedded_py):
    if embedded_py not in sys.path:
        sys.path.insert(0, embedded_py)
        print(f"Module timmNet embarque disponible: {embedded_py}")

import types as _types

class _Dummy:
    """Classe factice pour depickling des references manquantes."""
    def __init__(self, *a, **kw): pass
    def __setstate__(self, state):
        if isinstance(state, dict):
            self.__dict__.update(state)

class _MockMod(_types.ModuleType):
    """Module factice dont les attributs retournent _Dummy."""
    def __getattr__(self, name):
        return _Dummy

class _SrcFinder:
    """Import hook pour simuler le package src (Open-Canopy)."""
    def find_module(self, fullname, path=None):
        if fullname == "src" or fullname.startswith("src."):
            return self
        return None
    def load_module(self, fullname):
        if fullname in sys.modules:
            return sys.modules[fullname]
        mod = _MockMod(fullname)
        mod.__loader__ = self
        mod.__path__ = []
        mod.__package__ = fullname
        sys.modules[fullname] = mod
        return mod

try:
    checkpoint = torch.load(ckpt_path, map_location="cpu", weights_only=False)
except (ModuleNotFoundError, ImportError) as e:
    print(f"  Chargement direct echoue: {e}")
    print("  Simulation des modules manquants pour le depickling...")
    _finder = _SrcFinder()
    sys.meta_path.insert(0, _finder)
    try:
        checkpoint = torch.load(ckpt_path, map_location="cpu", weights_only=False)
    finally:
        sys.meta_path.remove(_finder)
        for _k in list(sys.modules):
            if _k == "src" or _k.startswith("src."):
                del sys.modules[_k]
    print("  Checkpoint charge avec modules simules")

print(f"Checkpoint cles: {list(checkpoint.keys())}")

# ======================================================================
# Extraire mean/std du checkpoint (informatif uniquement)
# ======================================================================
# IMPORTANT: Le code source Open-Canopy (canopy_datamodule.py) cree les
# datasets avec mean=0, std=1 (aucune normalisation). Les mean/std stockes
# dans datamodule_hyper_parameters sont des parametres du constructeur
# sauvegardes par save_hyperparameters() mais JAMAIS utilises dans le
# pipeline de donnees. Le modele a ete entraine sur les valeurs brutes
# des pixels. Ne PAS appliquer de normalisation !
# ======================================================================
dm_hparams = checkpoint.get("datamodule_hyper_parameters", {})
model_hparams = checkpoint.get("hyper_parameters", {})

_nc = model_hparams.get("num_channels", "?")
_mn = dm_hparams.get("mean", "?")
_sd = dm_hparams.get("std", "?")
print(f"Model hparams: num_channels={_nc}")
print(f"Datamodule hparams mean={_mn}, std={_sd} (NON utilises a l entrainement)")
print(f"  -> Pas de normalisation (le modele attend les valeurs brutes des pixels)")

state_dict = checkpoint.get("state_dict", checkpoint)
keys = list(state_dict.keys())
print(f"State dict: {len(keys)} parametres")
print(f"  Premieres cles: {keys[:5]}")

# Debug : chercher les cles seg_head dans le checkpoint
_seg_keys = [k for k in keys if "seg_head" in k]
print(f"  Cles seg_head dans checkpoint: {len(_seg_keys)}")
if _seg_keys:
    print(f"    Exemples: {_seg_keys[:5]}")
else:
    print("    AUCUNE cle seg_head trouvee dans le checkpoint!")
    print(f"  Dernieres cles: {keys[-5:]}")

# ======================================================================
# Fonction set_first_layer (reproduction du code Open-Canopy)
# Adapte la premiere couche conv de 3 a N canaux
# ======================================================================
def set_first_layer(model, n_channels):
    if n_channels == 3:
        return
    for module in model.modules():
        if isinstance(module, nn.Conv2d) and module.in_channels == 3:
            break
        if isinstance(module, nn.Linear):
            break
    previous_weight = module.weight.detach()
    if previous_weight.dim() == 4:
        # Conv2d
        n_out = previous_weight.shape[0]
        new_weight = torch.randn(
            n_out, n_channels,
            previous_weight.shape[2], previous_weight.shape[3]
        )
        new_weight[:, :3] = previous_weight
    elif previous_weight.dim() == 2:
        # Linear (ViT-style patch embedding)
        n_out = previous_weight.shape[0]
        n_elem = previous_weight.shape[1] // 3
        new_weight = torch.randn((n_out, n_channels * n_elem))
        new_weight[:, :3 * n_elem] = previous_weight
    module.weight = nn.parameter.Parameter(new_weight)
    if hasattr(module, "in_channels"):
        module.in_channels = n_channels

# ======================================================================
# Nettoyage des cles du state_dict
# ======================================================================
def clean_state_dict(state_dict, prefix_to_strip):
    """Enleve un prefixe des cles du state_dict."""
    clean = {}
    for k, v in state_dict.items():
        new_k = k
        for prefix in prefix_to_strip:
            if new_k.startswith(prefix):
                new_k = new_k[len(prefix):]
                break
        clean[new_k] = v
    return clean

def smart_load_state_dict(model, ckpt_state_dict, prefixes_to_strip):
    """Charge le state_dict en adaptant automatiquement les cles.

    Gere les differences de nommage entre versions de timm :
    - features_only=True peut renommer stages.0 en stages_0
    - Prefixes variables (net., model., net.model.)
    """
    import re

    # Etape 1 : essayer les prefixes dans l ordre
    best_missing = None
    best_dict = None
    best_prefix = None

    # Combinaisons de prefixes a essayer
    prefix_combos = [
        prefixes_to_strip,          # ["net.", "model."] -> strip "net." only
        ["net.model."],             # strip "net.model." together
        ["net."],                   # strip "net." only
        [],                         # no stripping
    ]

    for combo in prefix_combos:
        d = clean_state_dict(ckpt_state_dict, combo) if combo else dict(ckpt_state_dict)
        missing, unexpected = model.load_state_dict(d, strict=False)
        if best_missing is None or len(missing) < len(best_missing):
            best_missing = missing
            best_dict = d
            best_prefix = combo
        if len(missing) == 0:
            print(f"  Prefixe parfait: {combo}")
            return missing, unexpected

    # Etape 2 : construire mapping si beaucoup de cles manquent
    model_keys = set(model.state_dict().keys())
    ckpt_keys = set(best_dict.keys())

    if len(best_missing) > len(model_keys) * 0.1:
        print(f"  Mapping automatique ({len(best_missing)} cles manquantes sur {len(model_keys)})")

        def normalize_key(k):
            """stages_0.blocks_1 -> stages.0.blocks.1"""
            return re.sub(r"_(\\d+)", r".\\1", k)

        # Construire un index inverse : cle normalisee -> cle checkpoint
        ckpt_norm = {normalize_key(k): k for k in ckpt_keys}

        # Combiner matches directs ET normalises
        combined = {}
        matched_direct = 0
        matched_norm = 0

        for model_k in model_keys:
            # 1. Match direct : la cle existe telle quelle dans best_dict
            if model_k in best_dict:
                combined[model_k] = best_dict[model_k]
                matched_direct += 1
            else:
                # 2. Match normalise : stages_0 -> stages.0
                norm_k = normalize_key(model_k)
                if norm_k in ckpt_norm:
                    ckpt_k = ckpt_norm[norm_k]
                    combined[model_k] = best_dict[ckpt_k]
                    matched_norm += 1

        total = matched_direct + matched_norm
        print(f"  {total}/{len(model_keys)} cles trouvees ({matched_direct} directes, {matched_norm} normalisees)")

        if total > len(best_missing) * 0.5:
            missing, unexpected = model.load_state_dict(combined, strict=False)
            print(f"  Apres chargement: {len(missing)} manquantes, {len(unexpected)} inattendues")
            if 0 < len(missing) <= 10:
                for m in missing:
                    print(f"    - {m}")
            return missing, unexpected

    # Etape 3 : utiliser le meilleur resultat
    print(f"  Meilleur prefixe: {best_prefix}, {len(best_missing)} manquantes")
    model.load_state_dict(best_dict, strict=False)
    return best_missing, []

# ======================================================================
# Reconstruire le modele selon l architecture
# ======================================================================
model = None

# Detecter le type de modele depuis les cles du checkpoint
has_seg_model = any("seg_model" in k for k in keys)
has_timm_model = any("net.model." in k for k in keys)
has_seg_head = any("net.seg_head." in k for k in keys)

print(f"Detection: seg_model={has_seg_model}, timm_model={has_timm_model}, "
      f"seg_head={has_seg_head}")

# ======================================================================
# UNet (SMP)
# ======================================================================
if has_seg_model or (model_name == "unet" and not has_timm_model):
    import segmentation_models_pytorch as smp

    print("=== Reconstruction: SMP UNet (ResNet34, 4ch, 1 classe) ===")

    seg_model = smp.create_model(
        arch="unet",
        encoder_name="resnet34",
        classes=1,
        in_channels=3,
        encoder_weights=None,
    )
    set_first_layer(seg_model.encoder, num_bands)

    # Cles Lightning : "net.seg_model.encoder.conv1.weight" etc.
    clean_dict = clean_state_dict(state_dict,
        ["net.seg_model.", "model.seg_model.", "net.", "model."])

    missing, unexpected = seg_model.load_state_dict(clean_dict, strict=False)
    if missing:
        print(f"  Cles manquantes: {len(missing)}")
        for m in missing[:3]:
            print(f"    - {m}")
    if unexpected:
        print(f"  Cles inattendues: {len(unexpected)}")

    seg_model.eval()
    # Wrapper pour retourner un tensor (pas un dict)
    model = seg_model
    print("UNet SMP charge avec succes")

# ======================================================================
# PVTv2 (timm + SimpleSegmentationHead)
# ======================================================================
elif has_timm_model or has_seg_head or model_name == "pvtv2":
    print("=== Reconstruction: PVTv2 (timm pvt_v2_b3, 4ch, 1 classe) ===")

    _timmNet = None
    _import_errors = []

    # Strategie 1 : module embarque (aucune dependance externe)
    try:
        from timmnet_standalone import timmNet as _timmNet
        print("Import timmNet depuis module embarque (standalone)")
    except Exception as e:
        _import_errors.append(f"Module embarque: {e}")
        print(f"Import module embarque echoue: {e}")

    # Strategie 2 : code source Open-Canopy (si fourni)
    if _timmNet is None and oc_src and os.path.isdir(oc_src):
        try:
            from src.models.components.timmNet import timmNet as _timmNet
            print("Import timmNet depuis Open-Canopy source")
        except Exception as e:
            _import_errors.append(f"Open-Canopy source: {e}")
            print(f"Import Open-Canopy echoue: {e}")

    if _timmNet is None:
        msg = "Impossible de charger timmNet pour PVTv2.\\n"
        msg += f"  Module embarque: {embedded_py!r}\\n"
        msg += f"  Open-Canopy src: {oc_src!r}\\n"
        for err in _import_errors:
            msg += f"  - {err}\\n"
        msg += "  Verifiez que timm est installe: pip install timm"
        raise RuntimeError(msg)

    # Detecter decoder_stride depuis les cles seg_head du checkpoint
    # 2 cles (layers.0.weight/bias) = stride unique = downsample_factor
    # 50+ cles (layers.0.0.weight...) = stride=2 avec couches intermediaires
    _seg_ckpt_keys = [k for k in keys if "seg_head" in k]
    _has_nested = any(".layers.0.0." in k for k in _seg_ckpt_keys)
    if _has_nested:
        _decoder_stride = 2
    else:
        _decoder_stride = None  # sera = downsample_factor (1 seule couche)
    _ds_label = _decoder_stride if _decoder_stride else "auto(=downsample_factor)"
    print(f"  Seg head checkpoint: {len(_seg_ckpt_keys)} cles, "
          f"nested={_has_nested}, decoder_stride={_ds_label}")

    # PVTv2 reduit par facteur 32 : img_size doit etre multiple de 32.
    # Pour un backbone a sortie NCHW (pvt_v2), la structure du reseau ne
    # depend pas de img_size (downsample_factor vaut 32 quelle que soit la
    # taille) : un modele unique sert donc toutes les tuiles, y compris les
    # tuiles de bord plus petites, qui sont paddees a leur propre multiple.
    print(f"  img_size du modele: {_img_size} (multiple de 32)")

    # Creer le modele (compatible ancien et nouveau timmnet_standalone)
    try:
        pvt_model = _timmNet(
            backbone="pvt_v2_b3.in1k",
            num_classes=1,
            num_channels=num_bands,
            pretrained=False,
            pretrained_path=None,
            img_size=_img_size,
            use_FPN=False,
            decoder_stride=_decoder_stride,
        )
    except TypeError:
        # Ancienne version sans decoder_stride - on le remplace apres
        pvt_model = _timmNet(
            backbone="pvt_v2_b3.in1k",
            num_classes=1,
            num_channels=num_bands,
            pretrained=False,
            pretrained_path=None,
            img_size=_img_size,
            use_FPN=False,
        )

    # Si le checkpoint a un seg_head simple (2 cles) mais le modele en a plus,
    # reconstruire le seg_head avec le bon decoder_stride
    _model_seg_keys = [k for k in pvt_model.state_dict().keys() if "seg_head" in k]
    if len(_seg_ckpt_keys) > 0 and len(_model_seg_keys) != len(_seg_ckpt_keys):
        _dsf = pvt_model.downsample_factor
        _dsf = _dsf[-1] if isinstance(_dsf, (list, tuple)) else _dsf
        _ds = _dsf if not _has_nested else 2
        print(f"  Reconstruction seg_head: {len(_model_seg_keys)} -> {len(_seg_ckpt_keys)} cles (decoder_stride={_ds})")
        from timmnet_standalone import SimpleSegmentationHead
        pvt_model.seg_head = SimpleSegmentationHead(
            pvt_model.embed_dim,
            pvt_model.downsample_factor,
            pvt_model.remove_cls_token,
            pvt_model.features_format,
            pvt_model.feature_size,
            pvt_model.num_classes,
            decoder_stride=_ds,
        )

    # Debug : comparer les cles attendues vs fournies
    model_sample = list(pvt_model.state_dict().keys())[:5]
    ckpt_sample = list(state_dict.keys())[:5]
    print(f"  Cles modele (exemples): {model_sample}")
    print(f"  Cles checkpoint (exemples): {ckpt_sample}")

    missing, unexpected = smart_load_state_dict(
        pvt_model, state_dict, ["net.", "model."])
    if missing:
        print(f"  Cles manquantes finales: {len(missing)}")
        for m in missing[:5]:
            print(f"    - {m}")
    if unexpected:
        print(f"  Cles inattendues finales: {len(unexpected)}")

    pvt_model.eval()
    model = pvt_model
    print("PVTv2 charge avec succes")

if model is None:
    raise RuntimeError("Le modele na pas pu etre charge. Verifiez les logs ci-dessus.")

# Le checkpoint (~520 Mo) ne sert plus une fois les poids copies dans le
# modele : le liberer evite de le garder en memoire pendant toute la serie
# de tuiles.
del checkpoint, state_dict
gc.collect()

# Le modele reste dans lenvironnement persistant de reticulate : les tuiles
# suivantes le reutilisent sans relire le checkpoint ni reconstruire le reseau.
_OC_MODEL = model
_OC_NUM_BANDS = num_bands
_OC_IMG_SIZE = _img_size
print("Modele pret (reutilisable pour toutes les tuiles)")
'

# Script Python de prédiction d'une tuile : suppose `_OC_MODEL` déjà construit.
.PY_PREDICT_TUILE <- '
import numpy as np
import rasterio
import torch
import torch.nn as nn

model = _OC_MODEL

# ======================================================================
# Charger l image 4 bandes (R, G, B, PIR)
# ======================================================================
with rasterio.open("__INPUT_PATH__") as src:
    image = src.read().astype(np.float32)  # (C, H, W)
    profile = src.profile.copy()

num_bands, H, W = image.shape
print(f"Image chargee: {num_bands} bandes, {H}x{W} px")

if num_bands != _OC_NUM_BANDS:
    raise RuntimeError(
        f"Tuile a {num_bands} bandes mais le modele a ete construit pour "
        f"{_OC_NUM_BANDS}")

# ======================================================================
# Neutraliser les NA de l entree
# ======================================================================
# Un seul pixel NaN suffit a rendre NaN la prediction de TOUTE la tuile :
# l attention spatiale du PVTv2 (et les convolutions du UNet) propagent le
# NaN a l ensemble de la carte de features. C est ce qui produisait des
# tuiles entierement blanches dans la mosaique quand l ortho avait un trou
# (tuile WMS en echec, bord de mosaique RVB/IRC desaligne).
# On remplace par la mediane des pixels valides, puis on remet le masque NA
# sur la prediction finale.
nan_mask = ~np.isfinite(image).all(axis=0)  # (H, W)
n_nan = int(nan_mask.sum())
if n_nan:
    pct_nan = 100.0 * n_nan / nan_mask.size
    print(f"ATTENTION: {n_nan} pixel(s) NA/inf dans la tuile ({pct_nan:.2f}%)"
          " -> remplaces par la mediane avant inference")
    valides = image[:, ~nan_mask]
    if valides.size:
        remplissage = np.median(valides, axis=1)
    else:
        print("  Tuile entierement NA : prediction impossible, sortie NA")
        remplissage = np.zeros(num_bands, dtype=np.float32)
    for _c in range(num_bands):
        image[_c][nan_mask] = remplissage[_c]

# Tensor brut - le modele Open-Canopy attend les valeurs brutes (pas de normalisation)
tensor = torch.from_numpy(image).unsqueeze(0)  # (1, C, H, W)
print(f"Tensor: shape={tuple(tensor.shape)}, "
      f"min={tensor.min():.1f}, max={tensor.max():.1f}")
print(f"  Tensor brut: min={tensor.min():.3f}, max={tensor.max():.3f}")

# ======================================================================
# Inference
# ======================================================================
# Padding a un multiple de 32 pour PVTv2 (ou autre modele par reduction)
_pad = 32
_orig_H, _orig_W = H, W
_pad_H = ((_orig_H + _pad - 1) // _pad) * _pad
_pad_W = ((_orig_W + _pad - 1) // _pad) * _pad

if _pad_H != _orig_H or _pad_W != _orig_W:
    print(f"Padding: {_orig_H}x{_orig_W} -> {_pad_H}x{_pad_W} (replicate)")
    # Padding par replication et non par des zeros : une bande de zeros est
    # vue par le modele comme du noir / sol nu et cree un fort effet de bord
    # sur les dernieres lignes et colonnes de la tuile.
    tensor = nn.functional.pad(
        tensor, (0, _pad_W - _orig_W, 0, _pad_H - _orig_H), mode="replicate")

# Diagnostic des features du backbone SANS seconde passe : on espionne
# forward_features pendant l unique passe avant. Le backbone (attention
# spatiale du PVTv2) est la partie chere ; le rappeler juste pour un print
# doublait le cout de chaque tuile. Le diagnostic reste identique : c est lui
# qui avait revele l effondrement des activations (mean=0.0004).
_feat_capture = {}
_backbone = getattr(model, "model", None)
_espion_pose = False
if _backbone is not None and hasattr(_backbone, "forward_features"):
    _ff_origine = _backbone.forward_features
    _ff_propre = "forward_features" in _backbone.__dict__

    def _ff_espion(*args, **kwargs):
        _sortie = _ff_origine(*args, **kwargs)
        _feat_capture["features"] = _sortie
        return _sortie

    _backbone.forward_features = _ff_espion
    _espion_pose = True

with torch.no_grad():
    try:
        output = model(tensor)
    finally:
        if _espion_pose:
            if _ff_propre:
                _backbone.forward_features = _ff_origine
            else:
                del _backbone.forward_features

    _features = _feat_capture.get("features")
    if _features is None:
        print("Backbone features: non capturees (pas de forward_features expose)")
    elif isinstance(_features, (list, tuple)):
        _last_feat = _features[-1]
        print(f"Backbone features: {len(_features)} niveaux, "
              f"dernier={tuple(_last_feat.shape)}, "
              f"min={_last_feat.min():.4f}, max={_last_feat.max():.4f}, "
              f"mean={_last_feat.mean():.4f}")
    else:
        print(f"Backbone features: shape={tuple(_features.shape)}, "
              f"min={_features.min():.4f}, max={_features.max():.4f}")
    _feat_capture.clear()

    # Le modele retourne {"out": tensor} (Open-Canopy) ou tensor (SMP)
    if isinstance(output, dict):
        pred = output["out"]
    else:
        pred = output

    # Debug : valeurs brutes avant clip
    _raw = pred.squeeze().cpu().numpy()
    print(f"Prediction brute: shape={_raw.shape}, "
          f"min={_raw.min():.4f}, max={_raw.max():.4f}, "
          f"mean={_raw.mean():.4f}, std={_raw.std():.4f}")
    _neg_pct = (_raw < 0).sum() / _raw.size * 100
    print(f"  Valeurs negatives: {_neg_pct:.1f}%")

    pred = pred.squeeze().cpu().numpy()

    # Recadrer au dimensions originales (enlever le padding)
    if pred.ndim == 2:
        pred = pred[:_orig_H, :_orig_W]
    elif pred.ndim == 3:
        pred = pred[:, :_orig_H, :_orig_W]

    # Le modele predit en metres (conforme a regression_module.py)
    pred = np.clip(pred, 0, 500)
    pred = np.round(pred, 1)

    # Restaurer le masque NA de l entree (les pixels combles a la mediane
    # ne sont pas des predictions valides)
    if n_nan:
        if pred.ndim == 2:
            pred[nan_mask] = np.nan
        elif pred.ndim == 3:
            pred[:, nan_mask] = np.nan

    _fini = np.isfinite(pred)
    if not _fini.any():
        print("ATTENTION: prediction entierement NA pour cette tuile")
    else:
        print(f"CHM predit: min={np.nanmin(pred):.1f}m, max={np.nanmax(pred):.1f}m, "
              f"mean={np.nanmean(pred):.1f}m, "
              f"NA={100.0 * (~_fini).sum() / _fini.size:.2f}%")

# Liberer les tenseurs de la tuile : le modele reste en memoire dun appel a
# lautre, pas les cartes dactivation.
del tensor, output, _raw, _features, image

# ======================================================================
# Sauvegarder le resultat
# ======================================================================
profile.update(count=1, dtype="float32", compress="lzw", nodata=float("nan"))
with rasterio.open("__OUTPUT_PATH__", "w", **profile) as dst:
    dst.write(pred.astype(np.float32), 1)

del pred
print("Prediction sauvegardee")
'

#' Répertoire du module Python embarqué (timmnet_standalone)
#'
#' @return Chemin du dossier `inst/python` du package
#' @keywords internal
.repertoire_python_embarque <- function() {
  embedded_py_dir <- system.file("python", package = "opencanopy")
  if (!nzchar(embedded_py_dir)) {
    # Fallback: package non installé, utiliser le chemin source
    embedded_py_dir <- file.path(
      system.file(package = "opencanopy"),
      "python"
    )
    if (!dir.exists(embedded_py_dir)) {
      # Dernier recours : chemin relatif depuis le code source. rprojroot est
      # en Suggests : sans lui on se rabat sur le repertoire courant.
      pkg_root <- if (requireNamespace("rprojroot", quietly = TRUE)) {
        tryCatch(rprojroot::find_package_root_file(), error = function(e) getwd())
      } else {
        getwd()
      }
      embedded_py_dir <- file.path(pkg_root, "inst", "python")
    }
  }
  gsub("\\\\", "/", embedded_py_dir)
}

#' Charger le checkpoint et construire le modèle une seule fois
#'
#' Le modèle est laissé dans l'environnement Python persistant de
#' `reticulate` (`_OC_MODEL`). Les appels suivants avec les mêmes paramètres
#' ne rechargent rien : c'est ce qui évite de relire 520 Mo de checkpoint et
#' de reconstruire PVTv2-b3 à chaque tuile.
#'
#' @param model_path Chemin du modèle .ckpt (PyTorch Lightning)
#' @param model_name "unet" ou "pvtv2"
#' @param open_canopy_src Chemin vers le code source Open-Canopy (pour PVTv2)
#' @param num_bands Nombre de canaux d'entrée (4 : R, G, B, PIR)
#' @param img_size Taille de référence du modèle (multiple de 32)
#' @return TRUE si le modèle a été (re)construit, FALSE s'il était déjà chargé
#' @keywords internal
init_inference_model <- function(model_path, model_name = "pvtv2",
                                  open_canopy_src = NULL,
                                  num_bands = 4L, img_size = 640L) {

  # Résoudre le chemin modèle (symlinks HF sur Windows)
  model_path <- .resolve_hf_path(model_path)
  img_size <- as.integer(ceiling(img_size / 32) * 32)
  cle <- .cle_modele_inference(model_path, model_name, num_bands, img_size)

  # Le modèle Python survit entre deux reticulate::py_run_string() de la même session :
  # on ne reconstruit que si la clé change ou si l'interpréteur a été relancé.
  py_present <- isTRUE(tryCatch(reticulate::py_eval("'_OC_MODEL' in globals()"),
                                error = function(e) FALSE))
  if (py_present && identical(.cache_modele_inference$cle, cle)) {
    return(invisible(FALSE))
  }

  oc_src_py <- ""
  if (!is.null(open_canopy_src)) {
    oc_src_py <- gsub("\\\\", "/", open_canopy_src)
  }

  py_code <- .PY_INIT_MODELE
  py_code <- gsub("__MODEL_PATH__", gsub("\\\\", "/", model_path), py_code, fixed = TRUE)
  py_code <- gsub("__MODEL_NAME__", model_name, py_code, fixed = TRUE)
  py_code <- gsub("__OC_SRC__", oc_src_py, py_code, fixed = TRUE)
  py_code <- gsub("__EMBEDDED_PY__", .repertoire_python_embarque(), py_code, fixed = TRUE)
  py_code <- gsub("__NUM_BANDS__", as.character(num_bands), py_code, fixed = TRUE)
  py_code <- gsub("__IMG_SIZE__", as.character(img_size), py_code, fixed = TRUE)

  message("Chargement du mod\u00e8le (une seule fois pour toutes les tuiles)...")
  .cache_modele_inference$cle <- NULL
  tryCatch(
    reticulate::py_run_string(py_code),
    error = function(e) {
      stop("Erreur chargement du mod\u00e8le: ", conditionMessage(e), call. = FALSE)
    }
  )
  .cache_modele_inference$cle <- cle
  invisible(TRUE)
}

#' Exécuter l'inférence sur une tuile
#'
#' Supporte les deux architectures Open-Canopy :
#' - UNet (SMP, ResNet34) : reconstruction directe via segmentation_models_pytorch
#' - PVTv2 (timm, pvt_v2_b3) : module embarqué ou code source Open-Canopy
#'
#' Le modèle est chargé par `init_inference_model()` au premier appel puis
#' réutilisé : cette fonction ne fait plus que lire le raster, la passe avant
#' et l'écriture.
#'
#' @param tile SpatRaster (4 bandes : R, G, B, PIR à 1.5m)
#' @param model_path Chemin du modèle .ckpt (PyTorch Lightning)
#' @param model_name "unet" ou "pvtv2" pour la reconstruction
#' @param open_canopy_src Chemin vers le code source Open-Canopy (pour PVTv2)
#' @param img_size Taille de référence du modèle (NULL = déduite de la tuile).
#'   `run_inference()` passe la même valeur pour toutes les tuiles afin que le
#'   modèle ne soit construit qu'une fois.
#' @return SpatRaster CHM prédit (1 bande, en mètres)
#' @keywords internal
predict_tile <- function(tile, model_path, model_name = "pvtv2",
                          open_canopy_src = NULL, img_size = NULL) {

  if (is.null(img_size)) {
    img_size <- max(nrow(tile), ncol(tile))
  }
  init_inference_model(model_path, model_name, open_canopy_src,
                       num_bands = nlyr(tile), img_size = img_size)

  # Sauvegarder la tuile en fichier temporaire (chemin long pour Windows)
  tmp_dir <- normalizePath(tempdir(), winslash = "/")
  tmp_in <- tempfile(tmpdir = tmp_dir, fileext = ".tif")
  tmp_out <- tempfile(tmpdir = tmp_dir, fileext = ".tif")
  writeRaster(tile, tmp_in, overwrite = TRUE)

  # Normaliser les chemins pour Python sous Windows
  tmp_in_py <- gsub("\\\\", "/", tmp_in)
  tmp_out_py <- gsub("\\\\", "/", tmp_out)

  py_code <- .PY_PREDICT_TUILE
  py_code <- gsub("__INPUT_PATH__", tmp_in_py, py_code, fixed = TRUE)
  py_code <- gsub("__OUTPUT_PATH__", tmp_out_py, py_code, fixed = TRUE)

  tryCatch({
    reticulate::py_run_string(py_code)
    pred_disk <- rast(tmp_out)
    # Forcer la lecture en mémoire AVANT de supprimer le fichier temp
    pred <- setValues(rast(pred_disk), values(pred_disk))
    names(pred) <- "chm_predicted"
    rm(pred_disk)
    return(pred)
  }, error = function(e) {
    stop("Erreur inf\u00e9rence du mod\u00e8le: ", e$message, call. = FALSE)
  }, finally = {
    unlink(c(tmp_in, tmp_out))
  })
}

#' Combiner les ortho RVB et IRC en image 4 bandes (R, G, B, PIR)
#'
#' Le modèle Open-Canopy attend 4 canaux : Rouge, Vert, Bleu, PIR
#' - RVB fournit les 3 premières bandes
#' - IRC fournit le PIR (bande 1 de l'IRC = Proche Infrarouge)
#'
#' @param rvb SpatRaster ortho RVB (3 bandes : Rouge, Vert, Bleu)
#' @param irc SpatRaster ortho IRC (3 bandes : PIR, Rouge, Vert)
#' @return SpatRaster 4 bandes (Rouge, Vert, Bleu, PIR)
#' @keywords internal
combine_rvb_irc <- function(rvb, irc) {
  message("Combinaison RVB + PIR en image 4 bandes...")

  # Aligner les emprises et résolutions
  if (!compareGeom(rvb, irc, stopOnError = FALSE)) {
    message("  R\u00e9\u00e9chantillonnage IRC sur la grille RVB...")
    irc <- resample(irc, rvb, method = "bilinear")
  }

  # Extraire PIR (bande 1 de l'IRC)
  pir <- irc[[1]]
  names(pir) <- "PIR"

  # Combiner : R, G, B, PIR
  rgbn <- c(rvb[[1]], rvb[[2]], rvb[[3]], pir)
  names(rgbn) <- c("Rouge", "Vert", "Bleu", "PIR")

  message(sprintf("  Image 4 bandes: %d x %d px, %d bandes",
                   ncol(rgbn), nrow(rgbn), nlyr(rgbn)))
  return(rgbn)
}

#' Couleurs de référence des forêts sur les images SPOT d'Open-Canopy
#'
#' Moyenne et écart-type (valeurs 0-255) des pixels de plus de 8 m de hauteur
#' sur une image du jeu d'entraînement : forêt de Chaux (Jura), 25 km²,
#' `compressed_pansharpened_20230602369375.tif` (juin 2023), hauteur lue sur le
#' LiDAR HD du même jeu. Ordre des bandes : Rouge, Vert, Bleu, PIR.
#' @noRd
.COULEURS_FORET_SPOT <- list(
  moyenne    = c(16.62, 29.09, 29.81, 105.14),
  ecart_type = c(3.63, 4.01, 3.62, 12.73)
)

#' Statistiques de couleur de la végétation d'une image 4 bandes
#'
#' @param r SpatRaster 4 bandes (Rouge, Vert, Bleu, PIR), déjà à ~1.5 m
#' @param seuil_ndvi NDVI au-dessus duquel un pixel compte comme végétation
#' @return Liste `moyenne`, `ecart_type` (4 valeurs) et `part` (part des pixels
#'   valides en végétation) ; `NULL` s'il y a moins de 1000 pixels de végétation
#' @keywords internal
.couleurs_vegetation <- function(r, seuil_ndvi = 0.15) {
  ndvi <- (r[[4]] - r[[1]]) / (r[[4]] + r[[1]] + 1e-6)
  vegetation <- ndvi > seuil_ndvi
  n_veg <- as.numeric(global(vegetation, "sum", na.rm = TRUE)[1, 1])
  n_valides <- as.numeric(global(!is.na(ndvi), "sum", na.rm = TRUE)[1, 1])
  if (is.na(n_veg) || n_veg < 1000) return(NULL)

  pixels <- mask(r, vegetation, maskvalues = c(0, NA))
  list(moyenne    = as.numeric(global(pixels, "mean", na.rm = TRUE)[, 1]),
       ecart_type = as.numeric(global(pixels, "sd", na.rm = TRUE)[, 1]),
       part       = n_veg / n_valides)
}

#' Alerter quand les couleurs s'éloignent de celles des images SPOT
#'
#' Les modèles Open-Canopy lisent les valeurs brutes des pixels. Sur l'ortho
#' IGN, les forêts sont deux à quatre fois plus claires dans le visible que sur
#' SPOT : les hauteurs prédites sautent alors d'une tuile à l'autre.
#'
#' @param couleurs Résultat de [.couleurs_vegetation()]
#' @param rapport_max Rapport de clarté (rouge, vert, bleu) toléré
#' @return `TRUE` si l'alerte a été émise, `FALSE` sinon (invisible)
#' @keywords internal
.alerter_couleurs <- function(couleurs, rapport_max = 1.5) {
  if (is.null(couleurs)) return(invisible(FALSE))
  rapport <- mean(couleurs$moyenne[1:3] / .COULEURS_FORET_SPOT$moyenne[1:3])
  if (!is.finite(rapport) || rapport <= rapport_max) return(invisible(FALSE))
  warning(sprintf(paste0(
    "La v\u00e9g\u00e9tation est %.1f fois plus claire que sur les images SPOT de ",
    "l'apprentissage : les hauteurs pr\u00e9dites ne sont pas fiables en ",
    "valeur absolue. Comparez-les \u00e0 un MNH LiDAR avant usage."), rapport),
    call. = FALSE)
  invisible(TRUE)
}

#' Rapprocher les couleurs de l'ortho IGN de celles des images SPOT
#'
#' Chaque bande est décalée et mise à l'échelle pour que la végétation de la
#' zone (NDVI > `seuil_ndvi`) ait la moyenne et l'écart-type des forêts sur
#' SPOT. La même transformation vaut pour toute la zone : elle ne crée pas de
#' limite entre tuiles.
#'
#' **Ce que la correction ne fait pas** : elle améliore la structure de la carte
#' (coutures, contrastes entre peuplements), pas la hauteur absolue. À
#' Marsannay-la-Côte (forêt basse), la corrélation avec le LiDAR HD passe de 0,41
#' à 0,71 mais le biais passe de +3,3 à +7,4 m. Un recalage sur LiDAR reste
#' nécessaire.
#'
#' @param r SpatRaster 4 bandes (Rouge, Vert, Bleu, PIR), déjà à ~1.5 m
#' @param couleurs Résultat de [.couleurs_vegetation()], calculé si `NULL`
#' @return SpatRaster corrigé, borné à 0-255 ; `r` inchangé, avec un
#'   avertissement, si la végétation est insuffisante
#' @keywords internal
.corriger_couleurs_spot <- function(r, couleurs = .couleurs_vegetation(r)) {
  if (is.null(couleurs) || any(!is.finite(couleurs$ecart_type)) ||
      any(couleurs$ecart_type <= 0)) {
    warning("Correction des couleurs impossible : pas assez de ",
            "v\u00e9g\u00e9tation dans la zone. Couleurs brutes conserv\u00e9es.",
            call. = FALSE)
    return(r)
  }
  gain <- .COULEURS_FORET_SPOT$ecart_type / couleurs$ecart_type
  noms <- names(r)
  corrige <- clamp((r - couleurs$moyenne) * gain + .COULEURS_FORET_SPOT$moyenne,
                   lower = 0, upper = 255, values = TRUE)
  names(corrige) <- noms
  corrige
}

#' Pipeline d'inférence complet sur un raster
#'
#' @param rvb SpatRaster ortho RVB (0.20m, 3 bandes)
#' @param irc SpatRaster ortho IRC (0.20m, 3 bandes)
#' @param model_path Chemin du modèle .ckpt
#' @param model_name "unet" ou "pvtv2"
#' @param tile_size Taille des tuiles en mètres
#' @param overlap Chevauchement entre tuiles en mètres (fondu au recollement)
#' @param open_canopy_src Chemin vers le code source Open-Canopy (pour PVTv2)
#' @param progress_callback Fonction appelée à chaque étape ; `NULL` pour rien
#' @param couleurs `"brutes"` ou `"spot"`, voir [pipeline_aoi_to_chm()]
#' @return SpatRaster CHM prédit
#' @keywords internal
run_inference <- function(rvb, irc, model_path, model_name = "pvtv2",
                           tile_size = 1000, overlap = 200,
                           open_canopy_src = NULL,
                           progress_callback = NULL,
                           couleurs = c("brutes", "spot")) {
  couleurs <- match.arg(couleurs)
  message("\n=== Inf\u00e9rence Open-Canopy ===")

  # 1. Combiner RVB + PIR en 4 bandes
  rgbn <- combine_rvb_irc(rvb, irc)

  # 2. Rééchantillonner de 0.20m → 1.5m
  r_1_5m <- resample_to_spot(rgbn)

  # 2 bis. Couleurs : les modèles ont appris sur SPOT, bien plus sombre
  stats_couleurs <- .couleurs_vegetation(r_1_5m)
  .alerter_couleurs(stats_couleurs)
  if (couleurs == "spot") {
    message("Correction des couleurs vers SPOT")
    r_1_5m <- .corriger_couleurs_spot(r_1_5m, stats_couleurs)
  }

  .predire_raster(r_1_5m, model_path, model_name, tile_size, overlap,
                  open_canopy_src, progress_callback)
}

#' Prédire la hauteur sur un raster déjà prêt pour le modèle
#'
#' Partie commune à l'ortho IGN et aux images SPOT : tuilage, inférence, fondu.
#'
#' @param r_1_5m SpatRaster 4 bandes (Rouge, Vert, Bleu, PIR) à ~1.5 m
#' @inheritParams run_inference
#' @return SpatRaster CHM prédit
#' @keywords internal
.predire_raster <- function(r_1_5m, model_path, model_name = "pvtv2",
                            tile_size = 1000, overlap = 200,
                            open_canopy_src = NULL, progress_callback = NULL) {
  # 3. Découper en tuiles
  tiles <- make_inference_tiles(r_1_5m, tile_size = tile_size,
                                 overlap = overlap)
  margin_x <- attr(tiles, "margin_x")
  margin_y <- attr(tiles, "margin_y")
  if (is.null(margin_x)) margin_x <- 0L
  if (is.null(margin_y)) margin_y <- 0L
  if (is.function(progress_callback)) {
    progress_callback(list(type = "inference_phase_start",
                           n_tiles = length(tiles),
                           model = model_name))
  }

  # 4. Charger le modèle UNE fois pour toute la série de tuiles. La taille de
  # référence est celle de la plus grande tuile : le réseau est ainsi identique
  # pour toutes (les tuiles de bord, plus petites, sont paddées à leur propre
  # multiple de 32), et le checkpoint n'est lu qu'une seule fois.
  img_size <- max(vapply(tiles, function(tl) max(nrow(tl), ncol(tl)), numeric(1)))
  init_inference_model(model_path, model_name, open_canopy_src,
                       num_bands = nlyr(r_1_5m), img_size = img_size)

  # 5. Prédire chaque tuile. Une tuile en échec ne doit plus interrompre tout
  # le traitement : on la signale et on continue, le recouvrement des tuiles
  # voisines comble une partie du trou.
  predictions <- list()
  echecs <- character(0)
  vides <- character(0)
  for (i in seq_along(tiles)) {
    tile_name <- names(tiles)[i]
    message(sprintf("  Inf\u00e9rence tuile %d/%d: %s", i, length(tiles), tile_name))
    if (is.function(progress_callback)) {
      progress_callback(list(type = "inference_tile",
                             idx = i, n_tiles = length(tiles),
                             model = model_name,
                             tile_name = tile_name))
    }
    pred <- tryCatch(
      predict_tile(tiles[[i]], model_path, model_name, open_canopy_src,
                   img_size = img_size),
      error = function(e) {
        warning(sprintf("Tuile %s : inf\u00e9rence en \u00e9chec (%s)",
                        tile_name, conditionMessage(e)), call. = FALSE)
        NULL
      }
    )
    if (is.null(pred)) {
      echecs <- c(echecs, tile_name)
      next
    }
    n_valides <- as.numeric(global(!is.na(pred), "sum", na.rm = TRUE)[1, 1])
    if (n_valides == 0) {
      vides <- c(vides, tile_name)
      warning(sprintf("Tuile %s : pr\u00e9diction enti\u00e8rement NA (entr\u00e9e invalide ?)",
                      tile_name), call. = FALSE)
    }
    predictions[[tile_name]] <- pred
  }

  if (length(echecs) > 0 || length(vides) > 0) {
    message(sprintf("  %d tuile(s) en \u00e9chec, %d tuile(s) enti\u00e8rement NA sur %d",
                    length(echecs), length(vides), length(tiles)))
  }

  if (length(predictions) == 0) {
    stop("Aucune pr\u00e9diction r\u00e9ussie.")
  }

  # 6. Mosaïquer par moyenne pondérée sur le recouvrement. terra::merge()
  # gardait la valeur de la première tuile dans la zone commune : la couture
  # tombait donc exactement sur les pixels de bordure, les moins fiables.
  if (length(predictions) == 1) {
    chm <- predictions[[1]]
  } else {
    message("Mosa\u00efquage des pr\u00e9dictions (fondu pond\u00e9r\u00e9)...")
    chm <- mosaiquer_predictions(unname(predictions), margin_x, margin_y)
  }

  n_trous <- as.numeric(global(is.na(chm), "sum", na.rm = TRUE)[1, 1])
  if (n_trous > 0) {
    message(sprintf("  %.2f%% de la mosa\u00efque reste sans pr\u00e9diction (NA)",
                    100 * n_trous / ncell(chm)))
  }

  names(chm) <- "chm_predicted"
  return(chm)
}

# ==============================================================================
# 5. Pipeline principal
# ==============================================================================

#' Trouver, ou télécharger, le code source Open-Canopy (utile à PVTv2)
#'
#' @param open_canopy_src Chemin donné par l'utilisateur, rendu tel quel
#' @param model_name "unet" ou "pvtv2"
#' @return Chemin du code source, ou `NULL` si le modèle n'en a pas besoin
#' @keywords internal
.trouver_open_canopy_src <- function(open_canopy_src = NULL, model_name = "pvtv2") {
  if (is.null(open_canopy_src) && model_name == "pvtv2") {
    # 1. Chercher dans les emplacements courants
    candidates <- c(
      file.path(getwd(), "Open-Canopy"),
      file.path(dirname(getwd()), "Open-Canopy"),
      file.path(Sys.getenv("USERPROFILE"), "dev", "Open-Canopy"),
      file.path(Sys.getenv("HOME"), "dev", "Open-Canopy"),
      file.path(tools::R_user_dir("opencanopy", "cache"), "Open-Canopy")
    )
    for (cand in candidates) {
      if (dir.exists(file.path(cand, "src", "models"))) {
        open_canopy_src <- cand
        message("Open-Canopy source d\u00e9tect\u00e9: ", open_canopy_src)
        break
      }
    }
    # 2. Sinon, télécharger automatiquement
    if (is.null(open_canopy_src)) {
      message("Open-Canopy source non trouv\u00e9 localement, t\u00e9l\u00e9chargement...")
      open_canopy_src <- download_open_canopy_src()
    }
  }
  open_canopy_src
}

#' Préparer une image SPOT 6-7 pour les modèles Open-Canopy
#'
#' Reproduit la préparation des auteurs du modèle : fusion de la couleur (6 m)
#' et du panchromatique (1.5 m) par la méthode de Brovey à poids égaux, puis
#' passage en 8 bits (valeurs bornées à `valeur_max`, ramenées à 0-255).
#'
#' @param pan SpatRaster ou chemin, image panchromatique (1 bande, valeurs brutes)
#' @param xs SpatRaster ou chemin, image couleur : Rouge, Vert, Bleu, PIR,
#'   valeurs brutes, sans retouche
#' @param emprise Emprise à garder (`SpatExtent` ou objet accepté par
#'   `terra::ext()`), dans le CRS des images ; `NULL` pour l'image entière
#' @param valeur_max Valeur brute ramenée à 255 (2000 chez les auteurs)
#' @return SpatRaster 4 bandes (Rouge, Vert, Bleu, PIR), valeurs entières 0-255
#' @keywords internal
.preparer_spot <- function(pan, xs, emprise = NULL, valeur_max = 2000) {
  if (is.character(pan)) pan <- rast(pan)
  if (is.character(xs)) xs <- rast(xs)
  if (nlyr(pan) != 1) stop("L'image panchromatique doit avoir 1 bande, pas ", nlyr(pan))
  if (nlyr(xs) != 4) {
    stop("L'image couleur doit avoir 4 bandes (Rouge, Vert, Bleu, PIR), pas ", nlyr(xs))
  }
  if (!same.crs(pan, xs)) stop("Les deux images SPOT n'ont pas le m\u00eame CRS")

  commune <- terra::intersect(ext(pan), ext(xs))
  if (is.null(commune)) stop("Les deux images SPOT ne se recouvrent pas")
  if (!is.null(emprise)) {
    commune <- terra::intersect(commune, ext(emprise))
    if (is.null(commune)) stop("La zone demand\u00e9e est hors des images SPOT")
  }
  pan <- crop(pan, commune)
  if (max(global(pan, "max", na.rm = TRUE)[1, 1], 0, na.rm = TRUE) <= 255) {
    warning("L'image SPOT semble d\u00e9j\u00e0 en 8 bits : il faut les valeurs brutes, ",
            "sinon les hauteurs seront fausses.", call. = FALSE)
  }

  # 0 = hors image dans les produits SPOT
  xs <- resample(subst(crop(xs, extend(ext(pan), 60)), 0, NA), pan, method = "cubic")
  rapport <- subst(pan, 0, NA) / mean(xs)
  r <- floor(clamp(round(xs * rapport), 0, valeur_max) / valeur_max * 255)
  names(r) <- c("Rouge", "Vert", "Bleu", "PIR")
  r
}

# Catalogue DINAMIS des images SPOT 6-7 (licence ouverte Etalab 2.0)
.STAC_SPOT <- "https://api.stac.teledetection.fr"
.COLLECTION_SPOT <- "dinamis-openspot-6-7"

#' Chercher les images SPOT 6-7 qui couvrent une zone
#'
#' Consulte le catalogue DINAMIS, sans connexion, et classe les images :
#' année la plus récente d'abord, puis la moins nuageuse.
#'
#' @param zone Objet sf ou sfc en Lambert-93
#' @param annees Années acceptées ; `NULL` pour toutes
#' @param mois Mois acceptés
#' @param nuages_max Couverture nuageuse maximale de la scène entière, en %
#' @return data.frame : id, date, nuages, ms, pan (adresses non signées)
#' @keywords internal
.chercher_spot <- function(zone, annees = NULL, mois = 5:9, nuages_max = 20) {
  emprise <- st_as_sfc(st_bbox(zone))
  bb <- st_bbox(st_transform(emprise, 4326))
  url <- paste0(.STAC_SPOT, "/search?collections=", .COLLECTION_SPOT,
                "&bbox=", paste(sprintf("%.6f", bb), collapse = ","), "&limit=100")
  lots <- list()
  while (!is.null(url)) {
    texte <- .lire_page_stac(url)
    page <- jsonlite::fromJSON(texte, simplifyVector = FALSE)
    if (length(page$features) == 0) break
    couvre <- st_covers(
      st_transform(st_geometry(st_read(texte, quiet = TRUE)), 2154),
      emprise, sparse = FALSE)[, 1]
    lots[[length(lots) + 1]] <- data.frame(
      id = vapply(page$features, function(f) f$id, ""),
      date = as.Date(vapply(page$features, function(f) {
        substr(f$properties$datetime %||% NA_character_, 1, 10)
      }, "")),
      nuages = vapply(page$features, function(f) {
        as.numeric(f$properties[["eo:cloud_cover"]] %||% NA)
      }, 0),
      ms = vapply(page$features, function(f) f$assets$MS$href %||% NA_character_, ""),
      pan = vapply(page$features, function(f) f$assets$PAN$href %||% NA_character_, ""),
      couvre = couvre)
    suite <- Filter(function(l) identical(l$rel, "next"), page$links)
    suivante <- if (length(suite) > 0) suite[[1]]$href else NULL
    url <- if (identical(suivante, url)) NULL else suivante
  }
  vide <- data.frame(id = character(), date = as.Date(character()),
                     nuages = numeric(), ms = character(), pan = character())
  if (length(lots) == 0) return(vide)
  r <- do.call(rbind, lots)
  an <- as.integer(format(r$date, "%Y"))
  garder <- r$couvre & !is.na(r$date) & !is.na(r$ms) & !is.na(r$pan) &
    as.integer(format(r$date, "%m")) %in% mois &
    (is.na(r$nuages) | r$nuages <= nuages_max) &
    (is.null(annees) | an %in% annees)
  r <- r[garder, names(vide)]
  r <- r[order(-as.integer(format(r$date, "%Y")), r$nuages, na.last = TRUE), ]
  rownames(r) <- NULL
  r
}

# Fourni par R à partir de la version 4.4 seulement (fichier utilisable seul)
`%||%` <- function(x, y) if (is.null(x)) y else x

#' Lire une page du catalogue STAC
#' @param url Adresse de la page
#' @return Texte JSON
#' @keywords internal
.lire_page_stac <- function(url) {
  req <- httr2::request(url)
  req <- httr2::req_timeout(req, 60)
  req <- httr2::req_retry(req, max_tries = 3)
  tryCatch(httr2::resp_body_string(httr2::req_perform(req)), error = function(e) {
    stop("Le catalogue des images SPOT ne r\u00e9pond pas (", .STAC_SPOT, ") : ",
         conditionMessage(e), call. = FALSE)
  })
}

# Passerelle THEIA qui signe les adresses des images SPOT
.SIGNATURE_SPOT <- "https://signing.stac.teledetection.fr/sign_urls"

# Attente (s) avant une nouvelle demande, après un 429 ou un 5xx
.attente_reprise <- function(essai) min(2^essai, 20)

# httr2 garde les fonctions de reprise avec la requête, et donc ce qu'elles
# voient : elles sont définies ici, jamais dans une fonction qui lit la clé.
.signature_a_reprendre <- function(resp) {
  code <- httr2::resp_status(resp)
  code == 429 || code >= 500
}
.signature_attente <- function(essai) .attente_reprise(essai)
.signature_delai_demande <- function(resp) {
  s <- suppressWarnings(as.numeric(httr2::resp_header(resp, "Retry-After")))
  if (length(s) == 1 && !is.na(s)) min(s, 30) else NA_real_
}
.signature_sans_erreur <- function(resp) FALSE

#' Joindre la clé THEIA à la demande de signature
#'
#' Seule fonction qui lit la clé : aucune variable ne la garde ailleurs.
#'
#' @param req Requête httr2
#' @return La requête, avec la clé en en-têtes masqués
#' @keywords internal
.joindre_cle_theia <- function(req) {
  acces <- trimws(Sys.getenv("TLD_ACCESS_KEY"))
  secret <- trimws(Sys.getenv("TLD_SECRET_KEY"))
  if (!nzchar(acces) || !nzchar(secret)) {
    stop("Cl\u00e9 THEIA absente. Cr\u00e9ez une cl\u00e9 gratuite sur ",
         "https://gate.stac.teledetection.fr, \u00e9crivez-la dans ~/.Renviron :\n",
         "  TLD_ACCESS_KEY=...\n  TLD_SECRET_KEY=...\n",
         "puis red\u00e9marrez R.", call. = FALSE)
  }
  if (grepl("[[:cntrl:]]", paste0(acces, secret))) {
    stop("Cl\u00e9 THEIA illisible : v\u00e9rifiez TLD_ACCESS_KEY et TLD_SECRET_KEY ",
         "dans ~/.Renviron, puis red\u00e9marrez R.", call. = FALSE)
  }
  httr2::req_headers(req, `access-key` = acces, `secret-key` = secret,
                     .redact = c("access-key", "secret-key"))
}

#' Obtenir les adresses de téléchargement des images SPOT
#'
#' Demande à la passerelle THEIA de signer les adresses, avec la clé personnelle
#' lue dans `TLD_ACCESS_KEY` et `TLD_SECRET_KEY`. Tout se fait en R. La clé
#' n'est envoyée qu'en `https://`, sans suivre de redirection, et n'apparaît
#' dans aucun message.
#'
#' @param urls Adresses à signer
#' @param adresse Adresse de la passerelle de signature
#' @return Adresses signées, dans l'ordre de `urls`, valables quelques heures, à
#'   ne pas afficher
#' @keywords internal
.signer_spot <- function(urls, adresse = .SIGNATURE_SPOT) {
  if (!grepl("^https://[^/]", adresse)) {
    stop("La cl\u00e9 THEIA n'est envoy\u00e9e qu'\u00e0 une adresse en https://.",
         call. = FALSE)
  }
  req <- .joindre_cle_theia(httr2::request(adresse))
  req <- httr2::req_body_json(req, list(urls = as.list(urls)))
  req <- httr2::req_options(req, followlocation = 0L)
  req <- httr2::req_timeout(req, 30)
  req <- httr2::req_retry(req, max_tries = 4,
                          is_transient = .signature_a_reprendre,
                          backoff = .signature_attente,
                          after = .signature_delai_demande)
  req <- httr2::req_error(req, is_error = .signature_sans_erreur)

  # Les erreurs d'httr2 portent la requête : elles ne sont jamais relancées.
  # verbosity = 0 : le mode bavard d'httr2 afficherait les adresses signées.
  resp <- tryCatch(httr2::req_perform(req, verbosity = 0), error = function(e) NULL)
  if (is.null(resp)) {
    stop("La passerelle de signature THEIA ne r\u00e9pond pas (", adresse, "). ",
         "V\u00e9rifiez la connexion, puis r\u00e9essayez.", call. = FALSE)
  }
  code <- httr2::resp_status(resp)
  if (code %in% c(401, 403)) {
    stop("Cl\u00e9 THEIA refus\u00e9e (HTTP ", code, "). V\u00e9rifiez TLD_ACCESS_KEY et ",
         "TLD_SECRET_KEY dans ~/.Renviron, ou cr\u00e9ez une nouvelle cl\u00e9 sur ",
         "https://gate.stac.teledetection.fr, puis red\u00e9marrez R.", call. = FALSE)
  }
  if (code != 200) {
    conseil <- if (code == 429 || code >= 500) {
      ". R\u00e9essayez plus tard."
    } else {
      paste0(" : la demande n'est pas accept\u00e9e telle quelle. Mettez opencanopy ",
             "\u00e0 jour ou signalez-le sur ",
             "https://github.com/pobsteta/opencanopy/issues.")
    }
    stop("La passerelle de signature THEIA a r\u00e9pondu HTTP ", code, conseil,
         call. = FALSE)
  }
  # Une erreur de lecture JSON citerait la réponse : elle n'est pas reprise.
  hrefs <- tryCatch(
    jsonlite::fromJSON(httr2::resp_body_string(resp), simplifyVector = FALSE)$hrefs,
    error = function(e) NULL)
  if (!is.list(hrefs)) {
    stop("R\u00e9ponse illisible de la passerelle de signature THEIA.", call. = FALSE)
  }
  vapply(urls, function(u) {
    signee <- hrefs[[u]]
    if (!is.character(signee) || length(signee) != 1) {
      stop("La passerelle THEIA n'a pas rendu l'adresse de ",
           .masquer_signature(u), call. = FALSE)
    }
    if (identical(signee, u) || !grepl("^https://[^?]+\\?.", signee)) {
      stop("La passerelle THEIA a rendu une adresse non sign\u00e9e pour ",
           .masquer_signature(u), call. = FALSE)
    }
    signee
  }, "", USE.NAMES = FALSE)
}

#' Retirer d'un message la partie signée des adresses
#' @param x Texte
#' @return Texte sans ce qui suit le `?` des adresses
#' @keywords internal
.masquer_signature <- function(x) gsub("\\?[^[:space:]\"'<>]*", "?...", x)

#' Lire à distance la partie utile d'une image SPOT
#'
#' Seule la zone est lue, pas la scène entière. Les valeurs restent brutes.
#'
#' @param url Adresse signée
#' @param sortie Fichier GeoTIFF à écrire
#' @param emprise bbox en Lambert-93
#' @return `sortie`
#' @keywords internal
.extraire_spot <- function(url, sortie, emprise) {
  provisoire <- paste0(sortie, ".part.tif")
  on.exit(unlink(provisoire), add = TRUE)
  erreurs <- character()
  ok <- withCallingHandlers(
    tryCatch(
      sf::gdal_utils(
        "translate", paste0("/vsicurl/", url), provisoire, quiet = TRUE,
        options = c("-projwin", emprise[["xmin"]], emprise[["ymax"]],
                    emprise[["xmax"]], emprise[["ymin"]],
                    "-projwin_srs", "EPSG:2154", "-co", "COMPRESS=DEFLATE"),
        config_options = c(GDAL_DISABLE_READDIR_ON_OPEN = "EMPTY_DIR",
                           CPL_VSIL_CURL_USE_HEAD = "NO",
                           GDAL_HTTP_MAX_RETRY = "5", GDAL_HTTP_RETRY_DELAY = "3")),
      error = function(e) {
        erreurs <<- c(erreurs, conditionMessage(e))
        FALSE
      }),
    warning = function(w) {
      erreurs <<- c(erreurs, conditionMessage(w))
      invokeRestart("muffleWarning")
    })
  if (!isTRUE(ok) || !file.exists(provisoire)) {
    stop("lecture impossible : ",
         .masquer_signature(paste(unique(erreurs), collapse = " ; ")), call. = FALSE)
  }
  unlink(sortie)
  file.rename(provisoire, sortie)
  sortie
}

#' Vérifier qu'une image SPOT est lisible et remplit la zone
#' @param chemin Fichier GeoTIFF
#' @param bandes Nombre de bandes attendu
#' @param emprise bbox en Lambert-93
#' @return `TRUE`, ou le défaut constaté en texte
#' @keywords internal
.controler_spot <- function(chemin, bandes, emprise) {
  if (!file.exists(chemin)) return("fichier absent")
  r <- tryCatch(suppressWarnings(rast(chemin)), error = function(e) NULL)
  if (is.null(r)) return("fichier illisible")
  if (nlyr(r) != bandes) return(sprintf("%d bande(s) au lieu de %d", nlyr(r), bandes))
  zone <- vect(st_transform(st_as_sfc(emprise), st_crs(crs(r))))
  e <- ext(r)
  z <- ext(zone)
  if (z$xmin < e$xmin || z$xmax > e$xmax || z$ymin < e$ymin || z$ymax > e$ymax) {
    return("zone non couverte")
  }
  v <- values(crop(r[[1]], z))
  vide <- mean(is.na(v) | v == 0)
  if (vide > 0.05) return(sprintf("%.0f %% de la zone est vide", 100 * vide))
  TRUE
}

#' Télécharger l'image SPOT 6-7 d'une zone
#'
#' Cherche dans le catalogue ouvert DINAMIS une image d'été qui couvre toute
#' la zone, puis ne télécharge que la partie utile : panchromatique (1.5 m) et
#' couleur (6 m), en valeurs brutes. Par défaut, l'année la plus récente, et
#' dans cette année l'image la moins nuageuse.
#'
#' Il faut une clé d'accès THEIA, gratuite : la créer sur
#' <https://gate.stac.teledetection.fr>, l'écrire dans `~/.Renviron`
#' (`TLD_ACCESS_KEY=...` et `TLD_SECRET_KEY=...`), puis redémarrer R. Aucune
#' autre connexion n'est demandée, et Python n'est pas nécessaire au
#' téléchargement. Une image déjà téléchargée est réutilisée sans clé.
#'
#' Le taux de nuages est celui de la scène entière (60 km de côté) : vérifier
#' à l'œil qu'aucun nuage ne couvre la zone. Une zone à cheval sur deux scènes
#' n'est pas traitée.
#'
#' @param aoi_path Zone d'étude (GeoPackage)
#' @param output_dir Répertoire de sortie
#' @param annees Années acceptées, par exemple `2022:2024` ; `NULL` pour toutes
#' @param mois Mois acceptés (mai à septembre : arbres en feuilles)
#' @param nuages_max Couverture nuageuse maximale de la scène, en %
#' @param marge Largeur ajoutée autour de la zone, en mètres
#' @return Liste : `pan` et `xs` (chemins), `date`, `nuages`, `id`
#' @examples
#' \dontrun{
#' img <- download_spot_for_aoi("foret.gpkg", annees = 2024)
#' terra::plotRGB(terra::rast(img$xs), stretch = "lin")
#' }
download_spot_for_aoi <- function(aoi_path,
                                  output_dir = file.path(getwd(), "outputs"),
                                  annees = NULL,
                                  mois = 5:9,
                                  nuages_max = 20,
                                  marge = 250) {
  zone <- st_union(load_aoi(aoi_path))
  emprise <- st_bbox(zone)
  large <- st_bbox(st_buffer(st_as_sfc(emprise), marge))
  dir_create(output_dir)

  message("Recherche d'une image SPOT 6-7 (catalogue DINAMIS)")
  choix <- .chercher_spot(zone, annees, mois, nuages_max)
  if (nrow(choix) == 0) {
    stop("Aucune image SPOT ne couvre toute la zone avec ces crit\u00e8res (ann\u00e9es : ",
         if (is.null(annees)) "toutes" else paste(annees, collapse = ", "),
         " ; mois : ", paste(mois, collapse = ", "), " ; nuages : ", nuages_max,
         " % au plus).", call. = FALSE)
  }
  message(nrow(choix), " image(s) possible(s), du ", min(choix$date), " au ", max(choix$date))

  for (i in seq_len(min(nrow(choix), 5))) {
    im <- choix[i, ]
    jour <- format(im$date, "%Y%m%d")
    # L'identifiant de la scène distingue deux images du même jour
    base <- file.path(output_dir, paste0("spot_", gsub("[^A-Za-z0-9_-]", "_", im$id)))
    f <- c(pan = paste0(base, "_pan.tif"), xs = paste0(base, "_xs.tif"))
    controle <- function() {
      etats <- list(.controler_spot(f[["pan"]], 1, emprise),
                    .controler_spot(f[["xs"]], 4, emprise))
      defauts <- unlist(Filter(is.character, etats))
      if (length(defauts) > 0) paste(unique(defauts), collapse = ", ") else TRUE
    }
    message("Image du ", format(im$date, "%d/%m/%Y"), ", nuages : ",
            if (is.na(im$nuages)) "inconnus" else paste0(round(im$nuages, 1), " %"))
    resultat <- list(pan = f[["pan"]], xs = f[["xs"]], date = im$date,
                     nuages = im$nuages, id = im$id)
    if (isTRUE(controle())) {
      message("  d\u00e9j\u00e0 t\u00e9l\u00e9charg\u00e9e, r\u00e9utilis\u00e9e")
      return(resultat)
    }
    signees <- .signer_spot(c(im$pan, im$ms))
    etat <- tryCatch({
      .extraire_spot(signees[1], f[["pan"]], large)
      .extraire_spot(signees[2], f[["xs"]], large)
      controle()
    }, error = function(e) conditionMessage(e))
    if (isTRUE(etat)) {
      message("  images : ", f[["pan"]], "\n           ", f[["xs"]])
      return(resultat)
    }
    message("  \u00e9cart\u00e9e : ", etat)
    unlink(f)
  }
  stop("Aucune des images SPOT essay\u00e9es n'a pu \u00eatre utilis\u00e9e (d\u00e9tail ci-dessus).",
       call. = FALSE)
}

#' Prédire la hauteur de canopée depuis une image SPOT 6-7
#'
#' Voie à préférer à [pipeline_aoi_to_chm()] : les modèles Open-Canopy ont été
#' appris sur SPOT 6-7. À Marsannay-la-Côte, face au LiDAR HD de janvier 2025,
#' l'erreur moyenne à 10 m est de 1,8 m avec l'image SPOT d'août 2024, contre
#' 6,2 m avec l'ortho IGN. Une seule commune a été testée.
#'
#' Sans `pan` ni `xs`, l'image est cherchée et téléchargée pour la zone par
#' [download_spot_for_aoi()]. Avec ses propres images, en prendre une d'été et
#' **ne modifier ni les couleurs ni le nombre de bits**.
#'
#' La carte ne permet pas de découper les houppiers, et les peuplements de plus
#' de 20 m restent sous-estimés.
#'
#' @param pan Chemin de l'image panchromatique (1.5 m) ; `NULL` pour télécharger
#' @param xs Chemin de l'image couleur (6 m ; Rouge, Vert, Bleu, PIR) ; `NULL`
#'   pour télécharger
#' @param aoi_path Zone d'étude (GeoPackage) ; `NULL` pour l'image entière,
#'   déconseillé sur une scène complète (60 km de côté). Obligatoire pour
#'   télécharger
#' @param output_dir Répertoire de sortie
#' @param model_name "unet" ou "pvtv2"
#' @param model_path Chemin d'un modèle local ; `NULL` pour le télécharger
#' @param open_canopy_src Chemin vers le code source Open-Canopy (facultatif)
#' @param valeur_max Valeur brute ramenée à 255 (2000 chez les auteurs)
#' @param annees,mois,nuages_max Choix de l'image à télécharger, voir
#'   [download_spot_for_aoi()]
#' @param progress_callback Fonction appelée à chaque étape ; `NULL` pour rien
#' @return SpatRaster de hauteur (m) à 1.5 m, aussi écrit dans
#'   `chm_spot_1_5m.tif`
#' @examples
#' \dontrun{
#' # L'image est téléchargée
#' predict_chm_from_spot(aoi_path = "foret.gpkg", annees = 2024)
#'
#' # Avec ses propres images
#' predict_chm_from_spot("spot_20240824_pan.tif", "spot_20240824_xs.tif",
#'                       aoi_path = "foret.gpkg")
#' }
predict_chm_from_spot <- function(pan = NULL, xs = NULL, aoi_path = NULL,
                                  output_dir = file.path(getwd(), "outputs"),
                                  model_name = "pvtv2",
                                  model_path = NULL,
                                  open_canopy_src = NULL,
                                  valeur_max = 2000,
                                  annees = NULL,
                                  mois = 5:9,
                                  nuages_max = 20,
                                  progress_callback = NULL) {
  if (is.null(pan) != is.null(xs)) {
    stop("Donnez les deux images SPOT (pan et xs), ou aucune pour les t\u00e9l\u00e9charger")
  }
  telecharger <- is.null(pan)
  if (telecharger && is.null(aoi_path)) {
    stop("Sans images SPOT, il faut une zone (aoi_path) pour les t\u00e9l\u00e9charger")
  }
  manquants <- c(pan, xs, aoi_path)
  manquants <- manquants[!file.exists(manquants)]
  if (length(manquants) > 0) {
    stop("Fichier introuvable : ", paste(manquants, collapse = ", "))
  }
  if (!is.null(model_path) && !file.exists(model_path)) {
    stop("Fichier mod\u00e8le introuvable: ", model_path)
  }
  dir_create(output_dir)
  configurer_memoire_terra()

  # Vérifier Python avant de télécharger, pas après
  setup_python()
  if (telecharger) {
    images <- download_spot_for_aoi(aoi_path, output_dir, annees, mois, nuages_max)
    pan <- images$pan
    xs <- images$xs
  }

  aoi <- NULL
  emprise <- NULL
  if (!is.null(aoi_path)) {
    aoi <- vect(st_transform(st_union(load_aoi(aoi_path)), st_crs(crs(rast(pan)))))
    emprise <- extend(ext(aoi), 200)   # du contexte autour de la zone
  }
  message("Pr\u00e9paration de l'image SPOT (fusion, 8 bits)")
  image <- .preparer_spot(pan, xs, emprise, valeur_max)
  .alerter_couleurs(.couleurs_vegetation(image))

  if (is.null(model_path)) model_path <- download_model(model_name)
  open_canopy_src <- .trouver_open_canopy_src(open_canopy_src, model_name)
  chm <- .predire_raster(image, model_path, model_name,
                         open_canopy_src = open_canopy_src,
                         progress_callback = progress_callback)
  crs(chm) <- crs(image)
  if (!is.null(aoi)) chm <- crop(chm, aoi)

  chemin <- file.path(output_dir, "chm_spot_1_5m.tif")
  chm <- writeRaster(chm, chemin, overwrite = TRUE, gdal = c("COMPRESS=LZW"))
  message("CHM SPOT 1.5m: ", chemin)
  chm
}

#' Pipeline complet : AOI → Ortho IGN → CHM prédit
#'
#' @param aoi_path Chemin vers le fichier aoi.gpkg
#' @param output_dir Répertoire de sortie
#' @param model_name "unet" ou "pvtv2"
#' @param model_path Chemin local vers un checkpoint .ckpt (optionnel,
#'   sinon téléchargé depuis HuggingFace)
#' @param open_canopy_src Chemin vers le code source Open-Canopy (optionnel,
#'   le module embarqué timmnet_standalone est utilisé par défaut)
#' @param res_m Résolution de téléchargement IGN (0.2m par défaut)
#' @param millesime_ortho Millésime ortho RVB (NULL = plus récent)
#' @param millesime_irc Millésime IRC (NULL = plus récent)
#' @param ndvi_threshold Seuil NDVI au-dessus duquel une cellule est végétale
#' @param ndwi_threshold Seuil NDWI au-dessous duquel une cellule n'est pas de l'eau
#' @param progress_callback Fonction appelée à chaque étape avec une liste
#'   décrivant l'avancement ; `NULL` pour ne rien émettre
#' @param reutiliser_tuiles Par défaut (`TRUE`), une relance garde les ortho et
#'   les tuiles WMS déjà présentes dans `output_dir` ; `FALSE` retélécharge tout
#' @param couleurs `"brutes"` (défaut) donne l'ortho telle quelle au modèle ;
#'   `"spot"` rapproche ses couleurs de celles des images SPOT, ce qui supprime
#'   les sauts entre tuiles mais surestime les hauteurs (à recaler sur LiDAR)
#' @return Liste avec tous les résultats
pipeline_aoi_to_chm <- function(aoi_path,
                                  output_dir = file.path(getwd(), "outputs"),
                                  model_name = "pvtv2",
                                  model_path = NULL,
                                  open_canopy_src = NULL,
                                  res_m = RES_IGN,
                                  millesime_ortho = MILLESIME_ORTHO,
                                  millesime_irc = MILLESIME_IRC,
                                  ndvi_threshold = 0.25,
                                  ndwi_threshold = 0.20,
                                  progress_callback = NULL,
                                  reutiliser_tuiles = TRUE,
                                  couleurs = c("brutes", "spot")) {
  couleurs <- match.arg(couleurs)
  dir_create(output_dir)
  t0 <- Sys.time()

  # Contournement Windows : les chemins courts 8.3 (ex. PASCAL~1.OBS)
  # provoquent des erreurs terra/GDAL. On normalise le tempdir.
  if (.Platform$OS.type == "windows") {
    long_tmpdir <- normalizePath(tempdir(), winslash = "/")
    terraOptions(tempdir = long_tmpdir)
  }

  # Aligner terra sur le plafond mémoire réel (cgroup) : sinon il croit tenir
  # en RAM et se fait tuer par le cgroup au milieu du calcul des indices.
  configurer_memoire_terra()

  message("##############################################################")
  message("#  Pipeline Open-Canopy : AOI \u2192 Ortho IGN \u2192 CHM pr\u00e9dit       #")
  message("##############################################################\n")

  # Helper: notify outer callback of a phase boundary. Kept inline
  # so a NULL callback is a no-op with zero overhead.
  emit_phase <- function(step, total = 5L, model = NULL) {
    if (!is.function(progress_callback)) return(invisible())
    progress_callback(list(type = "phase", step = step, total = total,
                           model = model))
  }

  # --- Étape 1 : Charger l'AOI ---
  message(">>> \u00c9TAPE 1/5 : Chargement de l'AOI")
  emit_phase("load_aoi")
  aoi <- load_aoi(aoi_path)

  # --- Étape 2 : Télécharger les ortho IGN ---
  message("\n>>> \u00c9TAPE 2/5 : T\u00e9l\u00e9chargement des ortho IGN (RVB + IRC)")
  emit_phase("download_ortho")
  ortho <- download_ortho_for_aoi(aoi, output_dir = output_dir, res_m = res_m,
                                   millesime_ortho = millesime_ortho,
                                   millesime_irc = millesime_irc,
                                   progress_callback = progress_callback,
                                   reutiliser_tuiles = reutiliser_tuiles)

  # --- Étape 3 : Configurer Python ---
  message("\n>>> \u00c9TAPE 3/5 : Configuration Python + t\u00e9l\u00e9chargement mod\u00e8le")
  emit_phase("setup_python")
  setup_python()
  if (is.null(model_path)) {
    emit_phase("download_model", model = model_name)
    model_path <- download_model(model_name)
  } else {
    message("Utilisation du mod\u00e8le local: ", model_path)
    if (!file.exists(model_path)) {
      stop("Fichier mod\u00e8le introuvable: ", model_path)
    }
  }

  # --- Étape 4 : Inférence ---
  message("\n>>> \u00c9TAPE 4/5 : Inf\u00e9rence du mod\u00e8le ", model_name)
  emit_phase("inference", model = model_name)

  open_canopy_src <- .trouver_open_canopy_src(open_canopy_src, model_name)

  # Combiner RVB + IRC (PIR) en 4 bandes, puis inférence
  chm <- run_inference(ortho$rvb, ortho$irc, model_path, model_name,
                        open_canopy_src = open_canopy_src,
                        progress_callback = progress_callback,
                        couleurs = couleurs)
  # L'aller-retour par rasterio recopie le CRS de l'entrée : le rattacher ici
  # couvre d'un coup chm_predicted_1_5m / _0_2m et chm_vegetation_0_2m.
  chm <- ancrer_crs_l93(chm)

  # --- Étape 5 : Export ---
  message("\n>>> \u00c9TAPE 5/5 : Export des r\u00e9sultats")
  emit_phase("export")

  # CHM à la résolution du modèle (1.5m)
  chm_path <- file.path(output_dir, "chm_predicted_1_5m.tif")
  if (file.exists(chm_path)) file.remove(chm_path)
  writeRaster(chm, chm_path, gdal = c("COMPRESS=LZW"))
  message("CHM 1.5m: ", chm_path)

  # Suréchantillonner le CHM vers la résolution IGN (0.20m)
  message("Sur\u00e9chantillonnage CHM vers 0.20m...")
  disagg_factor <- round(RES_SPOT / RES_IGN)
  chm_hr_path <- file.path(output_dir, "chm_predicted_0_2m.tif")
  if (file.exists(chm_hr_path)) file.remove(chm_hr_path)
  chm_hr <- disagg(chm, fact = disagg_factor, method = "bilinear")
  chm_hr <- crop(chm_hr, vect(st_union(aoi)),
                 filename = chm_hr_path, overwrite = TRUE,
                 gdal = c("COMPRESS=LZW"))
  message("CHM 0.2m: ", chm_hr_path)

  # --- Indices spectraux depuis IRC ---
  # Calcul en flux, jamais en mémoire : l'ortho IRC pleine résolution fait
  # ~233 millions de cellules, et l'algèbre raster « ordinaire » tient
  # plusieurs couches pleine taille à la fois. Le `filename=` de lapp() force
  # l'écriture bloc par bloc et rend le pic mémoire indépendant de
  # l'heuristique de terra (qui, sans configurer_memoire_terra(), croit
  # disposer de toute la RAM de la machine).
  pir   <- ortho$irc[["PIR"]]
  rouge <- ortho$irc[["Rouge"]]
  vert  <- ortho$irc[["Vert"]]

  ecrire_indice <- function(couches, fonction, chemin, nom) {
    if (file.exists(chemin)) file.remove(chemin)
    lapp(couches, fun = fonction, filename = chemin, overwrite = TRUE,
         wopt = list(names = nom, gdal = c("COMPRESS=LZW")))
  }

  # NDVI = (PIR - Rouge) / (PIR + Rouge) — activite vegetative
  ndvi_path <- file.path(output_dir, "ndvi.tif")
  ndvi <- ecrire_indice(c(pir, rouge),
                        function(p, r) (p - r) / (p + r),
                        ndvi_path, "NDVI")
  message("NDVI:     ", ndvi_path)

  # GNDVI = (PIR - Vert) / (PIR + Vert) — chlorophylle
  gndvi_path <- file.path(output_dir, "gndvi.tif")
  gndvi <- ecrire_indice(c(pir, vert),
                         function(p, v) (p - v) / (p + v),
                         gndvi_path, "GNDVI")
  message("GNDVI:    ", gndvi_path)

  # SAVI = ((PIR-R)/(PIR+R+L))*(1+L) avec L=0.5 — ajuste sol nu
  L_savi <- 0.5
  savi_path <- file.path(output_dir, "savi.tif")
  savi <- ecrire_indice(c(pir, rouge),
                        function(p, r) ((p - r) / (p + r + L_savi)) * (1 + L_savi),
                        savi_path, "SAVI")
  message("SAVI:     ", savi_path)

  # NDWI (McFeeters) = (Vert - PIR) / (Vert + PIR) — detection eau
  ndwi_path <- file.path(output_dir, "ndwi.tif")
  ndwi <- ecrire_indice(c(vert, pir),
                        function(v, p) (v - p) / (v + p),
                        ndwi_path, "NDWI")
  message("NDWI:     ", ndwi_path)

  # --- CHM masque : vegetation uniquement, pas d'eau ---
  # Aligner NDVI/NDWI sur la grille du CHM 0.20m (disaggregation bilineaire
  # peut produire un leger decalage de grille vs ortho IRC natif)
  # Ces deux rééchantillonnages sont eux aussi pleine résolution : les écrire
  # explicitement évite de dépendre de l'heuristique mémoire de terra.
  ndvi_on_chm <- resample(ndvi, chm_hr, method = "near",
                          filename = tempfile(fileext = ".tif"),
                          overwrite = TRUE)
  ndwi_on_chm <- resample(ndwi, chm_hr, method = "near",
                          filename = tempfile(fileext = ".tif"),
                          overwrite = TRUE)
  clean_mask <- (ndvi_on_chm > ndvi_threshold) & (ndwi_on_chm <= ndwi_threshold)
  names(clean_mask) <- "mask_vegetation"

  chm_veg_path <- file.path(output_dir, "chm_vegetation_0_2m.tif")
  if (file.exists(chm_veg_path)) file.remove(chm_veg_path)
  chm_veg <- mask(chm_hr, clean_mask, maskvalues = c(FALSE, NA),
                  filename = chm_veg_path, overwrite = TRUE,
                  gdal = c("COMPRESS=LZW"))
  # global() streame par blocs : ne jamais rapatrier le masque entier en memoire
  # (a 0.20 m, values() sur 4e8 cellules coute plusieurs Go et tuait le pipeline).
  # Sur un masque logique, mean(na.rm) == sum(TRUE) / sum(!is.na()), a l'identique.
  pct_veg <- as.numeric(global(clean_mask, "mean", na.rm = TRUE)) * 100
  message(sprintf("CHM veg:  %s  (vegetation: %.1f%%, seuils NDVI>%.2f, NDWI<=%.2f)",
                  chm_veg_path, pct_veg, ndvi_threshold, ndwi_threshold))

  # Statistiques du CHM calculees une seule fois, en streaming (cf. pct_veg) :
  # values() rapatriait la couche entiere, trois fois de suite, pour un message.
  chm_stats <- global(chm, c("min", "max", "mean"), na.rm = TRUE)
  chm_min  <- as.numeric(chm_stats[1, "min"])
  chm_max  <- as.numeric(chm_stats[1, "max"])
  chm_mean <- as.numeric(chm_stats[1, "mean"])

  # --- Visualisation récapitulative (3x3, 9 panneaux) ---
  pdf_path <- file.path(output_dir, "resultats_aoi.pdf")
  pdf(pdf_path, width = 18, height = 16)

  par(mfrow = c(3, 3), mar = c(2, 2, 3, 4))

  label_ortho <- if (is.null(ortho$millesime_ortho)) "plus r\u00e9cent" else ortho$millesime_ortho
  label_irc   <- if (is.null(ortho$millesime_irc))   "plus r\u00e9cent" else ortho$millesime_irc

  # Palettes
  col_veg <- colorRampPalette(
    c("#d73027", "#fc8d59", "#fee08b", "#ffffbf",
      "#d9ef8b", "#91cf60", "#1a9850", "#006837")
  )(100)
  col_water <- colorRampPalette(
    c("#8c510a", "#d8b365", "#f6e8c3", "#c7eae5", "#5ab4ac", "#01665e")
  )(100)
  col_chm <- colorRampPalette(
    c("#f7fcb9", "#addd8e", "#41ab5d", "#006837", "#004529")
  )(100)

  # Ligne 1 : ortho brutes + CHM brut
  plotRGB(ortho$rvb, r = 1, g = 2, b = 3, stretch = "lin",
          main = sprintf("Ortho RVB 0.20m (%s)", label_ortho))
  plotRGB(ortho$irc, r = 1, g = 2, b = 3, stretch = "lin",
          main = sprintf("Ortho IRC 0.20m (%s)", label_irc))
  plot(chm, main = paste("CHM brut -", model_name),
       col = col_chm, plg = list(title = "Hauteur (m)"))

  # Ligne 2 : indices de vegetation
  plot(ndvi, main = "NDVI (activite vegetative)", col = col_veg,
       range = c(-0.2, 1), plg = list(title = "NDVI"))
  plot(gndvi, main = "GNDVI (chlorophylle)", col = col_veg,
       range = c(-0.2, 1), plg = list(title = "GNDVI"))
  plot(savi, main = "SAVI (ajuste sol, L=0.5)", col = col_veg,
       range = c(-0.3, 1.5), plg = list(title = "SAVI"))

  # Ligne 3 : NDWI + masque + CHM nettoye
  plot(ndwi, main = "NDWI (detection eau)", col = col_water,
       range = c(-1, 1), plg = list(title = "NDWI"))
  plot(clean_mask, main = sprintf("Masque vegetation (NDVI>%.2f & NDWI<=%.2f)",
                                   ndvi_threshold, ndwi_threshold),
       col = c("grey80", "#1a9850"),
       plg = list(legend = c("exclu", "vegetation")))
  plot(chm_veg, main = "CHM masque (vegetation uniquement)",
       col = col_chm, plg = list(title = "Hauteur (m)"))

  dev.off()
  message("PDF:      ", pdf_path)

  # --- Visualisation interactive (RStudio) avec ggplot2 + patchwork ---
  p_combined <- NULL
  if (requireNamespace("ggplot2", quietly = TRUE) &&
      requireNamespace("patchwork", quietly = TRUE) &&
      requireNamespace("tidyterra", quietly = TRUE)) {


    # Sous-échantillonnage pour affichage interactif (max ~800x800 px)
    max_dim <- 800
    agg_factor <- max(1, ceiling(max(nrow(chm), ncol(chm)) / max_dim))
    if (agg_factor > 1) {
      message("Sous-\u00e9chantillonnage x", agg_factor, " pour affichage RStudio")
      agg_mean <- function(r) aggregate(r, fact = agg_factor, fun = "mean")
      rvb_disp     <- agg_mean(ortho$rvb)
      irc_disp     <- agg_mean(ortho$irc)
      ndvi_disp    <- agg_mean(ndvi)
      gndvi_disp   <- agg_mean(gndvi)
      savi_disp    <- agg_mean(savi)
      ndwi_disp    <- agg_mean(ndwi)
      chm_disp     <- agg_mean(chm)
      chm_veg_disp <- agg_mean(chm_veg)
    } else {
      rvb_disp     <- ortho$rvb
      irc_disp     <- ortho$irc
      ndvi_disp    <- ndvi
      gndvi_disp   <- gndvi
      savi_disp    <- savi
      ndwi_disp    <- ndwi
      chm_disp     <- chm
      chm_veg_disp <- chm_veg
    }

    # Palettes communes
    veg_cols   <- c("#d73027", "#fc8d59", "#fee08b", "#ffffbf",
                    "#d9ef8b", "#91cf60", "#1a9850", "#006837")
    water_cols <- c("#8c510a", "#d8b365", "#f6e8c3",
                    "#c7eae5", "#5ab4ac", "#01665e")
    chm_cols   <- c("#f7fcb9", "#addd8e", "#41ab5d", "#006837", "#004529")

    base_theme <- ggplot2::theme_minimal() +
      ggplot2::theme(axis.text = ggplot2::element_blank(),
            axis.title = ggplot2::element_blank(),
            axis.ticks = ggplot2::element_blank(),
            plot.title = ggplot2::element_text(size = 9, face = "bold"))

    # Ligne 1 : orthos + CHM brut
    p_rvb <- ggplot2::ggplot() +
      tidyterra::geom_spatraster_rgb(data = rvb_disp, r = 1, g = 2, b = 3,
                          max_col_value = 255) +
      ggplot2::labs(title = sprintf("Ortho RVB 0.20m (%s)", label_ortho)) +
      base_theme

    p_irc <- ggplot2::ggplot() +
      tidyterra::geom_spatraster_rgb(data = irc_disp, r = 1, g = 2, b = 3,
                          max_col_value = 255) +
      ggplot2::labs(title = sprintf("Ortho IRC 0.20m (%s)", label_irc)) +
      base_theme

    p_chm <- ggplot2::ggplot() +
      tidyterra::geom_spatraster(data = chm_disp) +
      ggplot2::scale_fill_gradientn(colours = chm_cols, na.value = "transparent",
                           name = "m") +
      ggplot2::labs(title = paste("CHM brut -", model_name)) + base_theme

    # Ligne 2 : indices de vegetation
    p_ndvi <- ggplot2::ggplot() +
      tidyterra::geom_spatraster(data = ndvi_disp) +
      ggplot2::scale_fill_gradientn(colours = veg_cols, limits = c(-0.2, 1),
                           na.value = "transparent", name = "NDVI") +
      ggplot2::labs(title = "NDVI (activite vegetative)") + base_theme

    p_gndvi <- ggplot2::ggplot() +
      tidyterra::geom_spatraster(data = gndvi_disp) +
      ggplot2::scale_fill_gradientn(colours = veg_cols, limits = c(-0.2, 1),
                           na.value = "transparent", name = "GNDVI") +
      ggplot2::labs(title = "GNDVI (chlorophylle)") + base_theme

    p_savi <- ggplot2::ggplot() +
      tidyterra::geom_spatraster(data = savi_disp) +
      ggplot2::scale_fill_gradientn(colours = veg_cols, limits = c(-0.3, 1.5),
                           na.value = "transparent", name = "SAVI") +
      ggplot2::labs(title = "SAVI (ajuste sol, L=0.5)") + base_theme

    # Ligne 3 : NDWI, masque, CHM nettoye
    p_ndwi <- ggplot2::ggplot() +
      tidyterra::geom_spatraster(data = ndwi_disp) +
      ggplot2::scale_fill_gradientn(colours = water_cols, limits = c(-1, 1),
                           na.value = "transparent", name = "NDWI") +
      ggplot2::labs(title = "NDWI (detection eau)") + base_theme

    p_mask <- ggplot2::ggplot() +
      tidyterra::geom_spatraster(data = as.numeric(clean_mask)) +
      ggplot2::scale_fill_gradientn(colours = c("grey80", "#1a9850"),
                           limits = c(0, 1), na.value = "transparent",
                           name = "mask", breaks = c(0, 1),
                           labels = c("exclu", "vegetation")) +
      ggplot2::labs(title = sprintf("Masque (NDVI>%.2f & NDWI<=%.2f)",
                           ndvi_threshold, ndwi_threshold)) + base_theme

    p_chm_veg <- ggplot2::ggplot() +
      tidyterra::geom_spatraster(data = chm_veg_disp) +
      ggplot2::scale_fill_gradientn(colours = chm_cols, na.value = "transparent",
                           name = "m") +
      ggplot2::labs(title = "CHM masque (vegetation)") + base_theme

    p_combined <- (p_rvb | p_irc | p_chm) /
                  (p_ndvi | p_gndvi | p_savi) /
                  (p_ndwi | p_mask | p_chm_veg) +
      patchwork::plot_annotation(
        title = "Pipeline Open-Canopy : ortho IGN \u2192 indices + CHM",
        subtitle = sprintf("AOI: %s | CHM brut: min=%.1fm, max=%.1fm, moy=%.1fm | Vegetation: %.1f%%",
                           basename(aoi_path),
                           chm_min, chm_max, chm_mean,
                           pct_veg),
        theme = ggplot2::theme(
          plot.title = ggplot2::element_text(size = 14, face = "bold"),
          plot.subtitle = ggplot2::element_text(size = 10, color = "grey40")
        )
      )

    print(p_combined)
    message("Plot patchwork affich\u00e9 dans RStudio")
  }

  # --- Résumé ---
  dt <- round(difftime(Sys.time(), t0, units = "mins"), 1)

  message("\n##############################################################")
  message("#  Pipeline termin\u00e9 en ", dt, " minutes")
  message("#")
  message(sprintf("#  CHM : min=%.1fm, max=%.1fm, moy=%.1fm",
                   chm_min, chm_max, chm_mean))
  message(sprintf("#  Fichiers dans: %s", output_dir))
  message("##############################################################")

  return(list(
    aoi       = aoi,
    ortho_rvb = ortho$rvb,
    ortho_irc = ortho$irc,
    millesime_ortho = ortho$millesime_ortho,
    millesime_irc   = ortho$millesime_irc,
    layer_ortho     = ortho$layer_ortho,
    layer_irc       = ortho$layer_irc,
    ndvi            = ndvi,
    gndvi           = gndvi,
    savi            = savi,
    ndwi            = ndwi,
    mask_vegetation = clean_mask,
    chm_1_5m        = chm,
    chm_0_2m        = chm_hr,
    chm_vegetation  = chm_veg,
    plot            = p_combined,
    output_dir      = output_dir
  ))
}

# ==============================================================================
# Point d'entrée
# ==============================================================================

if (sys.nframe() == 0) {
  message("=== Pipeline AOI \u2192 CHM ===\n")

  # Chemin par défaut vers le fichier AOI
  aoi_path <- file.path(getwd(), "data", "aoi.gpkg")

  if (!file.exists(aoi_path)) {
    message("Fichier AOI non trouv\u00e9: ", aoi_path)
    message("\nUtilisation:")
    message('  # Option 1 : placer votre fichier aoi.gpkg dans data/')
    message('  # Option 2 : appeler directement la fonction :')
    message('  source("R/pipeline_aoi_to_chm.R")')
    message('  result <- pipeline_aoi_to_chm("chemin/vers/aoi.gpkg")')
    message("")
    message("  # Avec un checkpoint local :")
    message('  result <- pipeline_aoi_to_chm("data/aoi.gpkg",')
    message('    model_path = "chemin/vers/checkpoint.ckpt")')
    message("")
    message("Le fichier aoi.gpkg doit contenir un polygone d\u00e9finissant")
    message("votre zone d'int\u00e9r\u00eat (n'importe quel CRS, sera reprojet\u00e9")
    message("en Lambert-93 automatiquement).")
  } else {
    result <- pipeline_aoi_to_chm(aoi_path)
  }
}
