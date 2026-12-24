#!/usr/bin/env Rscript
# Install and check the packages used by the pipeline.
# Usage: Rscript install_packages.R
required <- c(
  tidyverse = "2.0.0",   # dplyr, tidyr, readr, purrr, stringr, ggplot2
  lubridate = "1.9.0",
  httr2     = "1.0.0",
  gamlss    = "5.4.0",   # the paper used gamlss 5.5.0
  patchwork = "1.2.0",
  furrr     = "0.3.0",
  openxlsx  = "4.2.5",
  digest    = "0.6.30",
  ragg      = "1.2.0"    # JPEG figure output
)
missing <- names(required)[!vapply(names(required), requireNamespace, logical(1), quietly = TRUE)]
if (length(missing)) {
  install.packages(missing, repos = "https://cloud.r-project.org")
}
status <- data.frame(
  package = names(required),
  installed = vapply(names(required), requireNamespace, logical(1), quietly = TRUE),
  version = vapply(names(required), function(p) as.character(tryCatch(packageVersion(p), error = function(e) NA)), character(1)),
  minimum_tested = unname(required))
print(status, row.names = FALSE)
if (!all(status$installed)) quit(status = 1)
cat("R", as.character(getRversion()), "- the study was run with R 4.5.2 and gamlss 5.5.0.\n")
