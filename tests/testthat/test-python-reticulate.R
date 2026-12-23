# Dans une session neuve, le paquet doit choisir son Python avant que
# reticulate n'en lance un autre : ce premier choix est definitif.

test_that("chercher Python n'en demarre aucun", {
  appels <- 0
  testthat::local_mocked_bindings(
    py_available = function(initialize = FALSE) {
      expect_false(initialize)
      FALSE
    },
    py_config = function() {
      appels <<- appels + 1
      list(python = "/autre/bin/python")
    }, .package = "reticulate")
  expect_identical(opencanopy:::.python_deja_lance(), "")
  racine <- withr::local_tempdir()
  py <- file.path(racine, "envs", "open_canopy",
                  if (.Platform$OS.type == "windows") "Scripts/python.exe" else "bin/python")
  dir.create(dirname(py), recursive = TRUE)
  file.create(py)
  withr::local_envvar(RETICULATE_PYTHON = "", CONDA_PREFIX_1 = racine)
  expect_identical(opencanopy:::.find_open_canopy_python(), py)
  expect_equal(appels, 0)
})

test_that("un autre Python deja lance reste signale", {
  testthat::local_mocked_bindings(
    .python_deja_lance = function() "/autre/bin/python",
    .find_open_canopy_python = function() "/envs/open_canopy/bin/python",
    .package = "opencanopy")
  expect_error(setup_python(), "already bound to a different Python")
})
