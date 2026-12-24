#!/usr/bin/env Rscript
# =============================================================================
# run_all.R -- master orchestrator for the JSS normative-data pipeline
# -----------------------------------------------------------------------------
# Usage (from the pipeline folder):
#   Rscript run_all.R --mode=offline                 # cached VALD download in data/raw
#   Rscript run_all.R --mode=live                    # contact VALD (needs .Renviron)
#   Rscript run_all.R --mode=smoke                   # synthetic data (see tests/)
#
# Options:
#   --mode=live|offline|smoke   default offline ("api" = live)
#   --data-dir=PATH             default data/ (smoke default tests/synthetic_data)
#   --output-dir=PATH           default outputs/ (smoke default outputs_smoke)
#   --skip-fetch=true|false     never contact VALD even in live mode
#   --n-boot=N                  bootstrap resamples (default 1000; smoke uses 10)
#   --run-catalogue=true|false  fit all catalogue models (default true)
#   --resume=true|false         reuse saved CV / main models / bootstrap
#   --run-figures=true|false    assemble the combined Figure 3 (default true)
#   --run-excel=true|false      write Excel workbooks (default true)
#   --plot-all-935=true|false   catalogue figure per model (default false)
#   --figure-style=original|mono
#   --cores=auto|N              recorded only; fitting is sequential, as in
#                               analysis.R (workers were 50-100x slower)
#   --stages=1,2,3,4,5,6,7,8    run only these stages (later stages need the
#                               objects of earlier ones in the same session,
#                               so skipping is only for 1 and for 7-8)
# =============================================================================

args <- commandArgs(trailingOnly = TRUE)
parse_args <- function(args) {
  out <- list()
  for (a in args) {
    if (!grepl("^--", a)) next
    kv <- strsplit(sub("^--", "", a), "=", fixed = TRUE)[[1]]
    out[[gsub("-", "_", kv[1])]] <- if (length(kv) > 1) kv[2] else "true"
  }
  out
}
cli <- parse_args(args)
as_flag <- function(x, default) if (is.null(x)) default else tolower(x) %in% c("true", "t", "1", "yes")

# project root = folder containing this script
file_arg <- grep("^--file=", commandArgs(trailingOnly = FALSE), value = TRUE)
project_root <- if (length(file_arg)) dirname(normalizePath(sub("^--file=", "", file_arg[1]))) else normalizePath(getwd())

mode <- if (is.null(cli$mode)) "offline" else tolower(cli$mode)
if (mode == "api") mode <- "live"   # "api" is accepted as another name for live
if (!mode %in% c("live", "offline", "smoke")) stop("--mode must be live, offline or smoke", call. = FALSE)

opts <- list(
  mode          = mode,
  data_dir      = if (!is.null(cli$data_dir)) cli$data_dir else
                    if (mode == "smoke") file.path(project_root, "tests", "synthetic_data") else file.path(project_root, "data"),
  output_dir    = if (!is.null(cli$output_dir)) cli$output_dir else
                    if (mode == "smoke") file.path(project_root, "outputs_smoke") else file.path(project_root, "outputs"),
  skip_fetch    = as_flag(cli$skip_fetch, mode != "live"),
  n_boot        = if (!is.null(cli$n_boot)) as.integer(cli$n_boot) else if (mode == "smoke") 10L else NULL,
  run_catalogue = as_flag(cli$run_catalogue, mode != "smoke"),
  resume        = as_flag(cli$resume, FALSE),
  run_figures   = as_flag(cli$run_figures, TRUE),
  run_excel     = as_flag(cli$run_excel, TRUE),
  plot_all_935  = as_flag(cli$plot_all_935, FALSE),
  figure_style  = if (is.null(cli$figure_style)) "original" else cli$figure_style,
  cores         = if (is.null(cli$cores)) "1" else cli$cores
)
stages <- if (is.null(cli$stages)) 1:8 else as.integer(strsplit(cli$stages, ",", fixed = TRUE)[[1]])

suppressPackageStartupMessages({
  library(tidyverse)
  library(lubridate)
  library(httr2)
})

source(file.path(project_root, "config", "config.R"))
source(file.path(project_root, "R", "00_utils.R"))

dir_create_safe(c(dir_raw, dir_interim, dir_processed, dir_reference, unlist(out)))
start_log(out$logs)
log_msg("Pipeline start | mode = ", opts$mode, " | data = ", data_dir, " | output = ", dir_out,
        " | bootstrap = ", n_bootstrap, " | catalogue = ", run_catalogue, " | resume = ", resume_from_saved)
if (mode == "smoke") log_msg("SMOKE MODE: synthetic data only; results are not study results.", level = "WARN")

check_packages(c("tidyverse", "lubridate", "httr2", "gamlss", "gamlss.dist", "patchwork", "furrr", "ragg"))
suppressPackageStartupMessages({
  library(gamlss)
  library(patchwork)
  library(furrr)
})
plan(sequential)

set.seed(analysis_seed)   # analysis.R line 637

t_start <- Sys.time()
stage_files <- c("1" = "R/01_fetch_vald_data.R", "2" = "R/02_prepare_and_qc.R",
                 "3" = "R/03_sample_size_precision.R", "4" = "R/04_fit_gamlss_models.R",
                 "5" = "R/05_diagnostics_and_bootstrap.R", "6" = "R/06_export_tables.R",
                 "7" = "R/07_generate_figures.R", "8" = "R/08_validate_outputs.R")

for (s in stages) {
  if (s == 3) {
    # analysis.R section 4: free the large raw tables before modelling
    rm(list = intersect(c("trials_raw", "trials_old", "trial_metrics", "trial_means", "merged",
                          "tests_matched", "tests_raw", "tests_old", "tests", "profiles_raw", "profiles",
                          "tests_clean", "tests_by_day", "mapping"), ls()))
    invisible(gc())
  }
  f <- file.path(project_root, stage_files[[as.character(s)]])
  run_stage(paste0("stage ", s, ": ", basename(f)), parse(f), env = globalenv())
}

writeLines(capture.output(sessionInfo()), file.path(dir_out, "sessionInfo.txt"))
log_msg(sprintf("Pipeline finished in %.1f min. Outputs in %s",
                as.numeric(difftime(Sys.time(), t_start, units = "mins")), dir_out))
