# Noms de secours des fichiers de poids : ils servent quand l'API Hugging Face
# ne répond pas, et doivent être ceux du dépôt AI4Forest/Open-Canopy. Les
# téléchargements sont mockés : ni réseau, ni Python, ni checkpoint.
test_that("sans l'API, on demande les fichiers de poids réellement publiés", {
  local_mocked_bindings(find_checkpoint_name = function(...) NULL,
                        .package = "opencanopy")
  local_mocked_bindings(
    import = function(...) {
      list(hf_hub_download = function(repo_id, filename, repo_type) filename)
    },
    .package = "reticulate")
  if (requireNamespace("hfhub", quietly = TRUE)) {
    local_mocked_bindings(
      hub_download = function(repo_id, filename, ...) filename,
      .package = "hfhub")
  }

  nom <- function(modele) {
    suppressMessages(opencanopy:::download_pretrained_model(modele))
  }
  expect_identical(nom("pvtv2"), "pretrained_models/pvtv2.ckpt")
  expect_identical(nom("unet"), "pretrained_models/unet.ckpt")
})
