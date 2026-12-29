test_that("les règles de version et de publication tiennent", {
  script <- test_path("..", "..", ".github", "scripts", "test-version.sh")
  # .github est absent du paquet construit (.Rbuildignore).
  skip_if_not(file.exists(script))
  skip_on_os("windows")
  sortie <- suppressWarnings(system2("sh", shQuote(script), stdout = TRUE, stderr = TRUE))
  expect_null(attr(sortie, "status"), info = paste(sortie, collapse = "\n"))
})
