# =============================================================================
# R/08_validate_outputs.R -- Stage 9: automated QA of the outputs
# -----------------------------------------------------------------------------
# Checks (results written to outputs/qa/qa_checks.csv; failures are reported,
# and the stage stops at the end if any check failed):
#   * expected tables exist;
#   * centiles are monotone: P3 <= P10 <= ... <= P97;
#   * no missing centile values;
#   * centile columns and key schemas;
#   * sparse ages: female grid ages above 30 years (review item S11) listed;
#   * privacy: no identifying column in outputs/csv or outputs/excel inputs;
#   * SHA-256 manifest outputs/MANIFEST_checksums.csv.
# =============================================================================

qa <- list()
add_check <- function(check, passed, detail = "") {
  qa[[length(qa) + 1]] <<- tibble(check = check, passed = isTRUE(passed), detail = as.character(detail))
}

expected <- c(
  file.path(out$tables_main, c("Table_1_sample.csv", "Table_2_model_specification.csv",
                               "Table_3_main_model_diagnostics.csv", "Table_4_lookup_centiles.csv")),
  file.path(out$tables_supp, c("Table_S3_sample_and_precision.csv", "Table_S9_sample_flow.csv",
                               "Table_S10_sample_size_inputs.csv", "Table_S12_sports_by_age.csv")))
if (run_catalogue) expected <- c(expected, file.path(out$tables_supp, c("Table_S1_catalogue_diagnostics.csv",
                                                                        "Table_S5_all_centiles_0.5y_grid.csv")))
missing_files <- expected[!file.exists(expected)]
add_check("expected tables exist", length(missing_files) == 0,
          if (length(missing_files)) paste(basename(missing_files), collapse = "; ") else paste(length(expected), "files"))

monotone_check <- function(path, label) {
  if (!file.exists(path)) { add_check(paste(label, "monotonicity"), FALSE, "file missing"); return(invisible()) }
  d <- read_csv(path, show_col_types = FALSE)
  have <- intersect(centile_labels, names(d))
  if (length(have) < 2) { add_check(paste(label, "monotonicity"), FALSE, "centile columns missing"); return(invisible()) }
  m <- as.matrix(d[have])
  bad_na <- sum(!is.finite(m))
  diffs <- m[, -1, drop = FALSE] - m[, -ncol(m), drop = FALSE]
  bad_mono <- sum(diffs < -1e-9, na.rm = TRUE)
  add_check(paste(label, "centiles finite"), bad_na == 0, paste(bad_na, "missing/non-finite values"))
  add_check(paste(label, "P3 <= P10 <= ... <= P97"), bad_mono == 0, paste(bad_mono, "decreasing steps;", nrow(d), "rows"))
  add_check(paste(label, "centile columns"), identical(have, centile_labels), paste(have, collapse = ","))
}
monotone_check(file.path(out$tables_main, "Table_4_lookup_centiles.csv"), "Table 4")
if (run_catalogue) monotone_check(file.path(out$tables_supp, "Table_S5_all_centiles_0.5y_grid.csv"), "Table S5")

# Row counts against the published analysis (only meaningful on the study data)
s1_path <- file.path(out$tables_supp, "Table_S1_catalogue_diagnostics.csv")
if (file.exists(s1_path)) {
  s1 <- read_csv(s1_path, show_col_types = FALSE)
  add_check("catalogue model count", TRUE, paste(nrow(s1), "fitted models"))
  if (!identical(opts$mode, "smoke")) {
    add_check("catalogue has 935 models (study data)", nrow(s1) == 935, paste(nrow(s1)))
    add_check("coverage test passed in 863 models (study data)", sum(s1$pass_coverage) == 863, paste(sum(s1$pass_coverage)))
  }
}

# Sparse female ages (review item S11): grid ages above 30 years in female headline models
t4_path <- file.path(out$tables_main, "Table_4_lookup_centiles.csv")
if (file.exists(t4_path)) {
  t4 <- read_csv(t4_path, show_col_types = FALSE)
  sparse <- t4 |> filter(gender == "Female", age > 30) |>
    transmute(construct, gender, age, P3, P3_lower_95, P3_upper_95, P97, P97_lower_95, P97_upper_95,
              P97_interval_ratio = P97_upper_95 / P97_lower_95)
  dir_create_safe(out$qa)
  write_csv(sparse, file.path(out$qa, "female_lookup_ages_over_30.csv"))
  add_check("female look-up rows above 30 years listed (S11)", TRUE, paste(nrow(sparse), "rows; see qa/female_lookup_ages_over_30.csv"))
}

# Privacy: shared CSV copies must not carry identifying columns
csv_files <- list.files(out$csv, pattern = "\\.csv$", full.names = TRUE)
pii_hits <- unlist(lapply(csv_files, function(f) {
  hit <- intersect(names(read_csv(f, show_col_types = FALSE, n_max = 1)), pii_columns)
  if (length(hit)) paste0(basename(f), ": ", paste(hit, collapse = ","))
}))
add_check("no identifying columns in outputs/csv", length(pii_hits) == 0,
          if (length(pii_hits)) paste(pii_hits, collapse = "; ") else paste(length(csv_files), "files checked"))

qa_table <- bind_rows(qa)
dir_create_safe(out$qa)
write_csv(qa_table, file.path(out$qa, "qa_checks.csv"))
print(qa_table, n = Inf)

# ---- SHA-256 manifest --------------------------------------------------------
all_files <- list.files(dir_out, recursive = TRUE, full.names = TRUE)
all_files <- all_files[!grepl("/models/|flagged_outliers|/logs/|MANIFEST_checksums", all_files)]
manifest <- tibble(file = substring(all_files, nchar(dir_out) + 2),
                   bytes = file.size(all_files),
                   sha256 = vapply(all_files, sha256_file, character(1)))
write_csv(manifest, file.path(dir_out, "MANIFEST_checksums.csv"))
log_msg("Manifest written for ", nrow(manifest), " files")

if (any(!qa_table$passed)) {
  stop("QA checks failed: ", paste(qa_table$check[!qa_table$passed], collapse = "; "), call. = FALSE)
}
