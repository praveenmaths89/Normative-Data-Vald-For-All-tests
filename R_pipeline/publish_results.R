# -----------------------------------------------------------------------------
# publish_results.R -- copy the shareable outputs into results/ for the repository
#
# outputs/ is not tracked by git: it holds files that carry athlete-level records
# (profile identifiers, ages, sports and individual test values), which the
# data-sharing agreement does not allow us to publish. This script copies
# everything that is aggregate -- the centile tables, the diagnostics and the
# figures -- into results/, which is tracked, and leaves the rest behind.
#
# Usage: run after analysis.R and catalogue_figures.R.
# -----------------------------------------------------------------------------

suppressMessages({library(tidyverse); library(here)})

from <- here("outputs")
to   <- here("results")
if (!dir.exists(from)) stop("Run analysis.R first: ", from, " does not exist")

# Files that contain athlete-level records and are therefore never published.
# flagged_outliers.csv lists individual tests with their profile identifiers;
# the two .rds files embed the analysis data and the identifiers of the athletes
# predicted worst in cross-validation.
withheld <- c("flagged_outliers.csv", "main_models.rds", "cross_validation_scores.rds",
              "penalty_cross_validation_scores.rds", "catalogue.rds", "run_settings.rds")

unlink(to, recursive = TRUE)
files <- list.files(from, recursive = TRUE, full.names = FALSE)
keep  <- files[!basename(files) %in% withheld]

walk(keep, \(f) {
  dir.create(file.path(to, dirname(f)), recursive = TRUE, showWarnings = FALSE)
  file.copy(file.path(from, f), file.path(to, f), overwrite = TRUE)
})

# a note travelling with the results, so the omission is explicit
writeLines(c(
  "# Results",
  "",
  "Everything in this folder is produced by `analysis.R` and `catalogue_figures.R`.",
  "",
  "- `tables/main` and `tables/supplementary`: the paper's tables and the full centile grids",
  "- `figures/main` and `figures/supplementary`: the paper's figures (EPS, TIFF, PDF, PNG)",
  "- `figures/catalogue`: a centile figure for each of the 935 models, with `index.csv`",
  "- `diagnostics`: worm plots and the empirical-versus-fitted centile values",
  "- `sensitivity`: centiles under the alternative analyses",
  "- `session_info.txt`: the package versions used",
  "",
  "## Not published here",
  "",
  "The athlete test records, and the output files derived from them that retain",
  "athlete-level detail, are not included: they were obtained under a data-sharing",
  "agreement and contain information that could identify individual athletes.",
  "These are the flagged-outlier listing and the saved model objects, which embed",
  "the analysis data. Requests may be directed to the corresponding author.",
  "",
  paste("Generated", format(Sys.Date()))
), file.path(to, "README.md"))

sizes <- sum(file.size(list.files(to, recursive = TRUE, full.names = TRUE))) / 1e6
message("Published ", length(keep), " files (", round(sizes), " MB) to ", to)
message("Withheld: ", paste(intersect(basename(files), withheld), collapse = ", "))
