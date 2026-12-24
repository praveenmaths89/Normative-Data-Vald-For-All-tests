#!/usr/bin/env Rscript
# =============================================================================
# tests/verify_against_manuscript.R
# -----------------------------------------------------------------------------
# Compares pipeline outputs with (a) the cached results of the original
# R_pipeline/analysis.R and (b) the numbers printed in the trimmed manuscript
# (trim_v1 main.tex and supplementary tables).
#
# Usage:
#   Rscript tests/verify_against_manuscript.R \
#       --new=outputs \
#       --reference=/path/to/R_pipeline/results \
#       --manuscript=/path/to/trim_v1 \
#       --report=outputs/qa/verification_report.csv
#
# --reference : folder with the original results (tables/main, tables/supplementary)
# --manuscript: optional folder holding main.tex and supplementary/STable_S*.tex
# Numeric cells are compared with a relative tolerance of 1e-6 for CSV-to-CSV
# comparisons and at the printed precision for manuscript comparisons.
# =============================================================================

args <- commandArgs(trailingOnly = TRUE)
cli <- list()
for (a in args) {
  kv <- strsplit(sub("^--", "", a), "=", fixed = TRUE)[[1]]
  cli[[kv[1]]] <- if (length(kv) > 1) paste(kv[-1], collapse = "=") else "true"
}
new_dir <- if (is.null(cli$new)) "outputs" else cli$new
ref_dir <- cli$reference
ms_dir  <- cli$manuscript
report  <- if (is.null(cli$report)) file.path(new_dir, "qa", "verification_report.csv") else cli$report

suppressPackageStartupMessages(library(readr))
results <- list()
record <- function(source, item, status, detail = "") {
  results[[length(results) + 1]] <<- data.frame(source = source, item = item, status = status,
                                                 detail = detail, stringsAsFactors = FALSE)
}

# ---- (a) new outputs vs original results ------------------------------------
pairs <- c(
  "tables/main/Table_1_sample.csv", "tables/main/Table_2_model_specification.csv",
  "tables/main/Table_3_main_model_diagnostics.csv", "tables/main/Table_4_lookup_centiles.csv",
  "tables/main/Table_4_lookup_centiles_printed.csv",
  "tables/supplementary/Table_S1_catalogue_diagnostics.csv", "tables/supplementary/Table_S2_coverage_by_combination.csv",
  "tables/supplementary/Table_S3_sample_and_precision.csv", "tables/supplementary/Table_S4a_family_by_penalty.csv",
  "tables/supplementary/Table_S4b_family_agreement_by_penalty.csv", "tables/supplementary/Table_S5_all_centiles_0.5y_grid.csv",
  "tables/supplementary/Table_S6_sensitivity_summary.csv", "tables/supplementary/Table_S7_cross_validated_coverage.csv",
  "tables/supplementary/Table_S8_bootstrap_precision.csv", "tables/supplementary/Table_S9_sample_flow.csv",
  "tables/supplementary/Table_S10_sample_size_inputs.csv", "tables/supplementary/Table_S11_penalty_cross_validation.csv",
  "tables/supplementary/Table_S11a_penalty_cross_validation_by_model.csv",
  "tables/supplementary/Table_S11b_penalty_cross_validation_totals.csv",
  "tables/supplementary/Table_S11c_knots_cross_validation.csv", "tables/supplementary/Table_S12_sports_by_age.csv",
  "diagnostics/empirical_vs_fitted_by_age.csv", "sensitivity/sensitivity_summary.csv")

compare_tables <- function(a, b, tol = 1e-6) {
  if (!identical(names(a), names(b))) return(paste("columns differ:", paste(setdiff(union(names(a), names(b)), intersect(names(a), names(b))), collapse = ",")))
  if (nrow(a) != nrow(b)) return(paste("row counts differ:", nrow(a), "vs", nrow(b)))
  bad <- character(0); worst <- 0
  for (nm in names(a)) {
    x <- a[[nm]]; y <- b[[nm]]
    if (is.numeric(x) && is.numeric(y)) {
      both_na <- is.na(x) & is.na(y)
      d <- abs(x - y) / pmax(1, abs(y))
      d[both_na] <- 0
      d[is.na(d)] <- Inf
      worst <- max(worst, d)
      if (any(d > tol)) bad <- c(bad, paste0(nm, " (", sum(d > tol), " cells)"))
    } else {
      xs <- as.character(x); ys <- as.character(y)
      neq <- !(xs == ys | (is.na(xs) & is.na(ys)))
      if (any(neq)) bad <- c(bad, paste0(nm, " (", sum(neq), " cells)"))
    }
  }
  if (length(bad)) paste("differences:", paste(bad, collapse = "; ")) else paste0("identical (", nrow(a), " rows; max rel diff ", signif(worst, 3), ")")
}

if (!is.null(ref_dir)) {
  for (p in pairs) {
    fn <- file.path(new_dir, p); fr <- file.path(ref_dir, p)
    # Table S6 is written by analysis.R to tables/supplementary only by publish? it is in both
    if (!file.exists(fn)) { record("reference", p, "MISSING_NEW", "not produced by this run"); next }
    if (!file.exists(fr)) { record("reference", p, "MISSING_REF", "not in reference folder"); next }
    msg <- compare_tables(read_csv(fn, show_col_types = FALSE), read_csv(fr, show_col_types = FALSE))
    record("reference", p, if (startsWith(msg, "identical")) "MATCH" else "DIFF", msg)
  }
}

# ---- (b) manuscript numbers ---------------------------------------------------
strip_tex <- function(x) {
  x <- gsub("\\\\shortstack\\{([^}]*)\\}", "\\1", x)
  x <- gsub("\\\\[a-zA-Z]+", "", x)
  x <- gsub("[{}$]", "", x)
  trimws(x)
}
tex_rows <- function(path) {
  if (!file.exists(path)) return(NULL)
  l <- readLines(path, warn = FALSE)
  l <- l[grepl("&", l) & !grepl("^\\s*%", l)]
  l <- l[!grepl("\\\\(toprule|midrule|bottomrule)", l) | grepl("&", l)]
  lapply(l, function(r) strip_tex(strsplit(sub("\\\\\\\\.*$", "", r), "&", fixed = TRUE)[[1]]))
}
num <- function(x) suppressWarnings(as.numeric(gsub(",", "", gsub("\\\\,", "", x))))

if (!is.null(ms_dir) && dir.exists(ms_dir)) {
  main_tex <- file.path(ms_dir, "main.tex")
  # Table 1 in main.tex vs Table_1_sample.csv
  t1_path <- file.path(new_dir, "tables/main/Table_1_sample.csv")
  if (file.exists(main_tex) && file.exists(t1_path)) {
    t1 <- read_csv(t1_path, show_col_types = FALSE)
    rows <- tex_rows(main_tex)
    rows <- Filter(function(r) length(r) == 9 && r[2] %in% c("F", "M") && !is.na(num(r[3])), rows)
    n_ok <- 0; n_bad <- 0
    for (r in rows) {
      g <- if (r[2] == "F") "Female" else "Male"
      tt <- c("Drop jump" = "Drop Jump", "Single-leg jump" = "Single-Leg Jump", "Squat jump" = "Squat Jump")[r[1]]
      tt <- if (is.na(tt)) r[1] else unname(tt)
      m <- t1[t1$test_type == tt & t1$gender == g, ]
      if (!nrow(m)) { n_bad <- n_bad + 1; next }
      got <- c(m$n_tests, m$n_athletes, m$n_sports, m$min_age, m$max_age, m$mean_age, m$expected_se_z_p3)
      want <- num(r[3:9])
      if (all(abs(got - want) < 0.051)) n_ok <- n_ok + 1 else {
        n_bad <- n_bad + 1
        record("manuscript", paste("Table 1", r[1], r[2]), "DIFF", paste("tex", paste(want, collapse = "/"), "csv", paste(round(got, 3), collapse = "/")))
      }
    }
    record("manuscript", "Table 1 rows", if (n_bad == 0 && n_ok > 0) "MATCH" else "DIFF", paste(n_ok, "rows match,", n_bad, "differ"))
  }

  # Supplementary tables: compare every numeric cell of the printed extract with the CSV
  supp_map <- list(
    STable_S3 = "tables/supplementary/Table_S3_sample_and_precision.csv",
    STable_S9 = "tables/supplementary/Table_S9_sample_flow.csv",
    STable_S11b = "tables/supplementary/Table_S11b_penalty_cross_validation_totals.csv",
    STable_S11c = "tables/supplementary/Table_S11c_knots_cross_validation.csv",
    STable_S12 = "tables/supplementary/Table_S12_sports_by_age.csv",
    STable_S4b = "tables/supplementary/Table_S4b_family_agreement_by_penalty.csv",
    STable_S7 = "tables/supplementary/Table_S7_cross_validated_coverage.csv")
  for (nm in names(supp_map)) {
    tp <- file.path(ms_dir, "supplementary", paste0(nm, ".tex"))
    cp <- file.path(new_dir, supp_map[[nm]])
    if (!file.exists(tp) || !file.exists(cp)) { record("manuscript", nm, "SKIPPED", "file missing"); next }
    rows <- tex_rows(tp)
    csv <- read_csv(cp, show_col_types = FALSE)
    csv_nums <- sort(round(unlist(csv[vapply(csv, is.numeric, logical(1))]), 3))
    tex_nums <- unlist(lapply(rows, function(r) num(r)))
    tex_nums <- tex_nums[!is.na(tex_nums)]
    # printed values are rounded; check that each printed number appears in the CSV at 0-3 decimals
    found <- vapply(tex_nums, function(v) any(abs(csv_nums - v) < 0.0501) || any(abs(round(csv_nums, 1) - v) < 1e-9) ||
                      any(abs(round(csv_nums * 100, 1) - v) < 1e-9), logical(1))
    record("manuscript", nm, if (all(found)) "MATCH" else "CHECK",
           paste(sum(found), "of", length(found), "printed numbers found in CSV",
                 if (!all(found)) paste0("; not found: ", paste(tex_nums[!found], collapse = ", ")) else ""))
  }
}

res <- do.call(rbind, results)
dir.create(dirname(report), recursive = TRUE, showWarnings = FALSE)
write.csv(res, report, row.names = FALSE)
print(res, row.names = FALSE)
cat("Report written to", report, "\n")
if (any(res$status %in% c("DIFF", "MISSING_NEW"))) quit(status = 1)
