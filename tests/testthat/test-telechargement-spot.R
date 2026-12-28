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

# Signature des adresses : fausses clés, aucun appel au réseau.
CLE_A <- "fausse-cle-acces-7f3a"
CLE_S <- "fausse-cle-secrete-91bd"
PAN <- "https://x/scene/pan.tif"
MS <- "https://x/scene/ms.tif"

fausses_cles <- function(env = parent.frame()) {
  withr::local_envvar(TLD_ACCESS_KEY = CLE_A, TLD_SECRET_KEY = CLE_S,
                      .local_envir = env)
}
reponse <- function(code = 200, hrefs = NULL, corps = NULL) {
  if (is.null(corps)) {
    corps <- as.character(jsonlite::toJSON(
      list(hrefs = hrefs, expiry = "2030-01-01T00:00:00Z"), auto_unbox = TRUE))
  }
  httr2::response(status_code = code,
                  headers = list(`Content-Type` = "application/json"),
                  body = charToRaw(corps))
}
signees <- function(...) {
  u <- c(...)
  stats::setNames(as.list(paste0(u, "?X-Amz-Signature=SIGNATURE")), u)
}
# Simule l'envoi sous la boucle de reprise d'httr2, qui reste la vraie
passerelle <- function(repondre, env = parent.frame()) {
  vu <- new.env()
  vu$n <- 0
  testthat::local_mocked_bindings(
    req_perform1 = function(req, ...) {
      vu$n <- vu$n + 1
      vu$req <- req
      repondre(vu$n)
    }, .package = "httr2", .env = env)
  testthat::local_mocked_bindings(.attente_reprise = function(essai) 0,
                                  .package = "opencanopy", .env = env)
  vu
}
# Tout ce qu'une erreur montre ou transporte
tout_voir <- function(code) {
  vus <- character()
  e <- tryCatch(
    withCallingHandlers(code,
      message = function(m) vus <<- c(vus, conditionMessage(m)),
      warning = function(w) vus <<- c(vus, conditionMessage(w))),
    error = function(e) e)
  stopifnot(inherits(e, "error"))
  c(vus, conditionMessage(e), utils::capture.output(print(e), utils::str(unclass(e))))
}
sans_secret <- function(texte) {
  for (s in c(CLE_A, CLE_S, "SIGNATURE")) expect_false(any(grepl(s, texte, fixed = TRUE)))
}

test_that("la demande de signature est conforme et garde l'ordre", {
  fausses_cles()
  # La passerelle répond dans l'ordre inverse
  vu <- passerelle(function(n) reponse(hrefs = signees(MS, PAN)))
  r <- opencanopy:::.signer_spot(c(PAN, MS))
  expect_identical(r, paste0(c(PAN, MS), "?X-Amz-Signature=SIGNATURE"))
  expect_identical(vu$req$url, "https://signing.stac.teledetection.fr/sign_urls")
  expect_identical(vu$req$body$data, list(urls = list(PAN, MS)))
  expect_identical(vu$req$options$followlocation, 0L)
  expect_false(is.null(vu$req$options$timeout_ms))
  expect_setequal(names(vu$req$headers), c("access-key", "secret-key"))
  h <- httr2::req_get_headers
  expect_identical(h(vu$req, "reveal")[["access-key"]], CLE_A)
  expect_identical(h(vu$req, "reveal")[["secret-key"]], CLE_S)
})

test_that("la requete affichee ne montre pas la cle", {
  fausses_cles()
  vu <- passerelle(function(n) reponse(hrefs = signees(PAN)))
  opencanopy:::.signer_spot(PAN)
  sans_secret(utils::capture.output(print(vu$req), utils::str(vu$req$headers)))
})

test_that("sans cle, le message dit comment l'obtenir et rien n'est envoye", {
  withr::local_envvar(TLD_ACCESS_KEY = CLE_A, TLD_SECRET_KEY = "")
  vu <- passerelle(function(n) reponse())
  t <- tout_voir(opencanopy:::.signer_spot(PAN))
  expect_match(t, "gate.stac.teledetection.fr", all = FALSE, fixed = TRUE)
  expect_match(t, "Renviron", all = FALSE)
  expect_match(t, "arrez R", all = FALSE)
  sans_secret(t)
  expect_equal(vu$n, 0)
})

test_that("une adresse en http:// est refusee avant tout envoi", {
  fausses_cles()
  vu <- passerelle(function(n) reponse())
  t <- tout_voir(opencanopy:::.signer_spot(PAN, "http://exemple.fr/sign_urls"))
  expect_match(t, "https", all = FALSE)
  sans_secret(t)
  expect_equal(vu$n, 0)
})

test_that("une cle refusee est dite, sans reprise", {
  fausses_cles()
  for (code in c(401, 403)) {
    vu <- passerelle(function(n) reponse(code, corps = '{"detail":"Wrong API Key"}'))
    t <- tout_voir(opencanopy:::.signer_spot(PAN))
    expect_match(t, "refus", all = FALSE)
    sans_secret(t)
    expect_equal(vu$n, 1)
  }
})

test_that("429 et 5xx sont repris, puis abandonnes", {
  fausses_cles()
  vu <- passerelle(function(n) reponse(503, corps = "panne"))
  t <- tout_voir(opencanopy:::.signer_spot(PAN))
  expect_match(t, "HTTP 503", all = FALSE)
  sans_secret(t)
  expect_equal(vu$n, 4)
  vu <- passerelle(function(n) {
    if (n < 3) reponse(429, corps = "") else reponse(hrefs = signees(PAN))
  })
  r <- opencanopy:::.signer_spot(PAN)
  expect_match(r, "?X-Amz", fixed = TRUE)
  expect_equal(vu$n, 3)
})

test_that("une passerelle muette donne une erreur sans la requete", {
  fausses_cles()
  passerelle(function(n) stop("delai depasse ", CLE_A))
  t <- tout_voir(opencanopy:::.signer_spot(PAN))
  expect_match(t, "ne r.pond pas", all = FALSE)
  sans_secret(t)
})

test_that("une adresse manquante, non signee ou illisible est une erreur", {
  fausses_cles()
  cas <- list(
    "n'a pas rendu" = reponse(hrefs = signees(PAN)),
    "non sign" = reponse(hrefs = c(signees(PAN), stats::setNames(list(MS), MS))),
    "illisible" = reponse(corps = paste0('{"hrefs": "', PAN, "?SIGNATURE")))
  for (attendu in names(cas)) {
    passerelle(function(n) cas[[attendu]])
    t <- tout_voir(opencanopy:::.signer_spot(c(PAN, MS)))
    expect_match(t, attendu, all = FALSE)
    sans_secret(t)
  }
})

test_that("le telechargement n'appelle jamais reticulate", {
  fausses_cles()
  faux_reseau()
  interdit <- function(...) stop("reticulate appele")
  testthat::local_mocked_bindings(
    import = interdit, use_python = interdit, use_condaenv = interdit,
    py_available = interdit, py_module_available = interdit,
    py_config = interdit, conda_list = interdit, py_run_string = interdit,
    .package = "reticulate")
  testthat::local_mocked_bindings(.find_open_canopy_python = interdit,
                                  .package = "opencanopy")
  passerelle(function(n) {
    reponse(hrefs = signees("https://x/ete24_claire/pan.tif",
                            "https://x/ete24_claire/ms.tif"))
  })
  testthat::local_mocked_bindings(
    .extraire_spot = function(url, sortie, emprise) {
      pan <- grepl("pan.tif", url)
      ecrire_image(sortie, if (pan) 1.5 else 6, if (pan) 1 else 4)
    }, .package = "opencanopy")
  d <- withr::local_tempdir()
  dit <- character()
  r <- withCallingHandlers(
    download_spot_for_aoi(zone_l93(d), d),
    message = function(m) {
      dit <<- c(dit, conditionMessage(m))
      invokeRestart("muffleMessage")
    })
  expect_identical(r$id, "ete24_claire")
  sans_secret(c(dit, unlist(lapply(r, format))))
})

# Simule curl seul : httr2 garde alors sa dernière requête et sa dernière réponse
faux_curl <- function(code, corps, env = parent.frame()) {
  testthat::local_mocked_bindings(
    curl_fetch = function(handle, url, path) {
      if (is.null(code)) stop("reseau coupe")
      list(curl_data = list(method = "POST", url = url, status_code = code,
                            headers = "Content-Type: application/json"),
           body = charToRaw(corps))
    }, .package = "httr2", .env = env)
  testthat::local_mocked_bindings(.attente_reprise = function(essai) 0,
                                  .package = "opencanopy", .env = env)
}

test_that("la cle n'est pas dans ce qu'httr2 garde, meme serialise", {
  fausses_cles()
  contient <- function(x, motif) {
    length(grepRaw(motif, serialize(x, NULL), fixed = TRUE)) > 0
  }
  ok <- as.character(jsonlite::toJSON(list(hrefs = signees(PAN)), auto_unbox = TRUE))
  cas <- list(succes = list(200, ok), refus = list(403, "{}"),
              panne = list(503, ""), coupure = list(NULL, ""))
  for (nom in names(cas)) {
    faux_curl(cas[[nom]][[1]], cas[[nom]][[2]])
    try(opencanopy:::.signer_spot(PAN), silent = TRUE)
    garde <- list(httr2::last_request(), httr2::last_response())
    expect_identical(garde[[1]]$url, opencanopy:::.SIGNATURE_SPOT, info = nom)
    expect_identical(is.null(garde[[2]]), nom == "coupure", info = nom)
    for (cle in c(CLE_A, CLE_S)) expect_false(contient(garde, cle), info = nom)
  }
})

test_that("un 400, un 404 ou une redirection ne disent pas de reessayer", {
  fausses_cles()
  for (code in c(302, 400, 404)) {
    passerelle(function(n) reponse(code, corps = ""))
    t <- tout_voir(opencanopy:::.signer_spot(PAN))
    expect_match(t, paste("HTTP", code), all = FALSE)
    expect_false(any(grepl("plus tard", t)))
    sans_secret(t)
  }
})

test_that("les messages de GDAL sortent sans signature", {
  testthat::local_mocked_bindings(
    gdal_utils = function(...) {
      warning("AVERTI https://x/a.tif?X-Amz-Signature=SIGNATURE")
      stop("ECHEC /vsicurl/https://x/a.tif?X-Amz-Signature=SIGNATURE")
    }, .package = "sf")
  d <- withr::local_tempdir()
  bb <- sf::st_bbox(c(xmin = 0, ymin = 0, xmax = 9, ymax = 9), crs = 2154)
  t <- tout_voir(opencanopy:::.extraire_spot(PAN, file.path(d, "a.tif"), bb))
  expect_match(t, "AVERTI", all = FALSE)
  expect_match(t, "ECHEC", all = FALSE)
  sans_secret(t)
})
