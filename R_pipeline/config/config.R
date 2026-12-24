# =============================================================================
# config/config.R -- single configuration point for the JSS normative-data pipeline
# -----------------------------------------------------------------------------
# Paper: "Age- and Sex-Specific Centile References for Force-Platform Jump Tests
#         in Athletes" (P. D. Chougale, U. Ananthakumar, H. Thakker),
#         submitted to the Journal of Sports Sciences.
#
# Every analysis constant below is copied from section 0 / section 4 of the
# original R_pipeline/analysis.R (repository commit 75bb6ec) and keeps its
# original name, so the analysis code in R/01-R/05 runs unchanged.
# DO NOT change a value here without re-running and re-checking every table:
# the manuscript numbers were produced with exactly these values.
#
# Run-time options (mode, output folder, bootstrap count for smoke tests, ...)
# are held in the list `opts`, which run_all.R fills from the command line.
# =============================================================================

# ---- Project root -----------------------------------------------------------
# run_all.R sets `project_root`; when a module is sourced on its own, look for
# the folder that holds config/config.R.
if (!exists("project_root")) {
  project_root <- normalizePath(getwd())
  if (!file.exists(file.path(project_root, "config", "config.R")) &&
      file.exists(file.path(project_root, "..", "config", "config.R"))) {
    project_root <- normalizePath(file.path(project_root, ".."))
  }
}

# ---- Run-time options (defaults; run_all.R overrides from the CLI) ----------
if (!exists("opts")) opts <- list()
opt_defaults <- list(
  mode          = "offline",  # live | offline | smoke
  data_dir      = file.path(project_root, "data"),
  output_dir    = file.path(project_root, "outputs"),
  skip_fetch    = FALSE,      # offline/smoke: never contact VALD
  n_boot        = NULL,       # NULL = analysis default (1000)
  run_catalogue = TRUE,       # FALSE = fit only the eight headline models
  resume        = FALSE,      # TRUE = reuse saved CV / main models / bootstrap
  run_figures   = TRUE,
  run_excel     = TRUE,
  plot_all_935  = FALSE,      # catalogue figure per model (slow)
  figure_style  = "original", # original (as published) | mono (greyscale)
  cores         = "1"         # recorded only: the analysis runs sequentially
)
for (nm in names(opt_defaults)) if (is.null(opts[[nm]])) opts[[nm]] <- opt_defaults[[nm]]

# ---- Data folders (same layout as R_pipeline/data) --------------------------
# VALD_RAW_DIR keeps the meaning it had in analysis.R (override the raw folder).
data_dir      <- opts$data_dir
dir_raw       <- Sys.getenv("VALD_RAW_DIR", file.path(data_dir, "raw"))   # API downloads, untouched
dir_interim   <- file.path(data_dir, "interim")      # merged test-level table
dir_processed <- file.path(data_dir, "processed")    # final analysis tables
dir_reference <- file.path(data_dir, "reference")    # club mapping file (and checks)

# TRUE: ask VALD for new or changed tests and add them to data/raw.
# FALSE: work offline with the files already in data/raw.
check_vald_for_new_data <- identical(opts$mode, "live") && !isTRUE(opts$skip_fetch)

# ---- VALD credentials and endpoints ------------------------------------------
# VALD credentials are read from .Renviron (copy .Renviron.example); never type them here
vald_region     <- Sys.getenv("VALD_REGION", "aue")
vald_start_date <- Sys.getenv("VALD_START_DATE", "2020-01-01T00:00:00.000Z")

# VALD web addresses for the Australia-East region used by this club.
# (analysis.R hard-codes the "aue" hosts; VALD_REGION is read but not used.
#  The same behaviour is kept. Override the hosts with the variables below
#  only if the club's tenant lives in another region.)
vald_token_url    <- Sys.getenv("VALD_TOKEN_URL",    "https://auth.prd.vald.com/oauth/token")
vald_forcedecks   <- Sys.getenv("VALD_FORCEDECKS_URL", "https://prd-aue-api-extforcedecks.valdperformance.com")
vald_profiles_url <- Sys.getenv("VALD_PROFILES_URL",   "https://prd-aue-api-externalprofile.valdperformance.com")

# Sport and gender come from the club's own file, not from VALD
mapping_file <- file.path(dir_reference, "03_athlete_sports_gender_mapping.csv")

# ---- Cleaning rules (same values as the original Databricks pipeline) -------
sport_aliases <- c("Weightlifters" = "Weightlifting", "Skaters" = "Skating",
                   "Endurance Runners" = "Endurance Running",
                   "Lawn Tennis" = "Tennis", "Track and Field" = "Track & Field")
test_type_names <- c(CMJ = "CMJ", ABT = "ABT", HJ = "Hop Jump", IMTP = "IMTP",
                     DJ = "Drop Jump", SJ = "Squat Jump",
                     SLCMJ = "Single-Leg CMJ", SLJ = "Single-Leg Jump")
default_offset_min <- 330            # India (+05:30) when VALD gives no time-zone offset

# ---- Output folders ----------------------------------------------------------
dir_out <- opts$output_dir
out <- list(
  tables_main  = file.path(dir_out, "tables", "main"),
  tables_supp  = file.path(dir_out, "tables", "supplementary"),
  figures_main = file.path(dir_out, "figures", "main"),
  figures_supp = file.path(dir_out, "figures", "supplementary"),
  worm_plots   = file.path(dir_out, "diagnostics", "worm_plots"),
  diagnostics  = file.path(dir_out, "diagnostics"),
  sensitivity  = file.path(dir_out, "sensitivity"),
  models       = file.path(dir_out, "models"),
  csv          = file.path(dir_out, "csv"),
  excel        = file.path(dir_out, "excel"),
  figures      = file.path(dir_out, "figures"),
  logs         = file.path(dir_out, "logs"),
  qa           = file.path(dir_out, "qa"))

# ---- Analysis settings (study-defined; reported in the Methods) -------------
jump_tests       <- c("CMJ", "Drop Jump", "Single-Leg Jump", "Squat Jump", "SLLAH", "SLHAR", "SLDJ")
centile_levels   <- c(0.03, 0.10, 0.25, 0.50, 0.75, 0.90, 0.97)
centile_labels   <- c("P3", "P10", "P25", "P50", "P75", "P90", "P97")
families         <- c(NO = "NO", GA = "GA", LN = "LOGNO", WEI = "WEI",
                      BCCG = "BCCG", BCT = "BCT", BCPE = "BCPE")
age_power        <- 0.5      # models use age^0.5 (as SLOfit); age^1 is a sensitivity check
age_grid_step    <- 0.5      # 0.5-year reporting grid (see age_grid())
# Family and nu df are chosen by SBC (GAIC with penalty log n; Schwarz, 1978),
# as SLOfit (Blagus et al., 2023). Section 5a cross-validates eleven penalties
# from AIC to 12 and reports how little the choice matters (Table S11); AIC,
# GAIC(3) (as WHO, 2009) and the best penalty in that cross-validation are
# sensitivity analyses.
selection_k      <- "log n"
sensitivity_k    <- list(aic = 2, gaic3 = 3)
# AIC through SBC (log n is 4.5-6.3 for our samples) and beyond, so that the
# chosen penalty lies inside the candidate set rather than at its edge
k_candidates     <- list("2 (AIC)" = 2, "2.5" = 2.5, "3" = 3, "3.5" = 3.5, "4" = 4, "5" = 5, "6" = 6,
                         "8" = 8, "10" = 10, "12" = 12, "log n (SBC)" = "log n")
# Number of intervals (knots) of the penalised B-spline basis. pb()'s default of
# 20 is meant for large samples; with ours it let the smoother run to its
# maximum flexibility (24 effective df on 135 observations) and sometimes fail.
# The number is chosen by cross-validation in section 5a, like the penalty.
knot_candidates  <- c(5, 8, 12, 20)
selected_knots   <- max(knot_candidates)     # replaced by the cross-validated choice in 5a
n_k_repeats      <- 3        # repeats of the 5-fold split (the penalty comparison is evidence,
                             #   not the selection rule, so 5 repeats suffice for its SE)
alpha            <- 0.05     # significance level of every test (Q statistics, coverage test)
# Precision benchmark. Every centile is reported over the observed ages with its
# measured precision (bootstrap SE on the z-score scale; Cole, 2021). Ages where
# P3 and P97 are at least as precise as the CLSI/IFCC minimum reference sample of
# 120 people (Horn & Pesce, 2003; CLSI EP28-A3c) are flagged as meeting it,
# using Cole's formula SE = sqrt((1 + z^2/2) / n) at the same centile (P3/P97):
reference_sample_n <- 120
target_se_z      <- sqrt((1 + qnorm(0.97)^2 / 2) / reference_sample_n)    # = 0.152
# Resampling sizes. Monte Carlo error of each is reported with the results.
n_bootstrap      <- 1000     # percentile intervals need about 1000 (Efron & Tibshirani, 1993)
n_folds          <- 5        # 5-fold cross-validation (Hastie et al., 2009, section 7.10)
n_one_per_athlete <- 20      # random draws for the one-test-per-athlete check
run_catalogue    <- TRUE     # FALSE = fit only the eight main-figure models
# TRUE reuses the cross-validation, the eight main models and their bootstrap if
# a previous run already saved them (outputs/models/), instead of repeating
# hours of work. Set FALSE, or delete outputs/models/, to redo everything.
resume_from_saved <- FALSE   # TRUE reuses a previous run's saved stages
analysis_seed    <- 20260922

# Run-time overrides (smoke tests only change n_bootstrap / catalogue / resume)
if (!is.null(opts$n_boot)) n_bootstrap <- as.integer(opts$n_boot)
run_catalogue     <- isTRUE(opts$run_catalogue)
resume_from_saved <- isTRUE(opts$resume)

# The eight main-figure models (manuscript Figure 3, panels a-d)
main_models <- tribble(
  ~figure, ~construct,                 ~y_label,                          ~test_type,        ~variable,
  3,       "CMJ jump height",          "Jump height (cm)",                "CMJ",             "Jump_Height_Imp-Mom_",
  4,       "Drop-jump RSI",            "Reactive strength index",         "Drop Jump",       "RSI_Flight_Time/Contact_Time_",
  5,       "Single-leg peak power",    "Peak power (W·kg⁻¹)", "Single-Leg Jump", "Peak_Power_/_BM",
  6,       "SLDJ peak landing force",  "Peak landing force (N)",          "SLDJ",            "Peak_Drop_Landing_Force") |>
  crossing(gender = c("Female", "Male")) |>
  mutate(model_id = paste(test_type, gender, variable, sep = " | "))

# ---- Figure style constants --------------------------------------------------
okabe_ito   <- c("#0072B2", "#D55E00", "#009E73", "#CC79A7", "#E69F00", "#56B4E9", "#000000")
sex_colours <- c(Female = "#E69F00", Male = "#0072B2")        # light vs dark: distinct in greyscale
# Greyscale palette used only when opts$figure_style == "mono"
mono_fills  <- c("#4D4D4D", "#8C8C8C", "#BFBFBF", "#666666", "#A6A6A6", "#D9D9D9", "#000000")
mono_sex    <- c(Female = "#BFBFBF", Male = "#4D4D4D")
figure_dpi_tiff <- 1200      # Taylor & Francis line art: 1200 dpi TIFF
figure_dpi_png  <- 300

# Figure file formats. All figures are written as JPEG, as requested by the authors.
# Default: JPEG only, 600 dpi (suitable for colour and greyscale journal artwork),
# quality 100 (minimal compression artefacts on lines and text), white background.
# Other formats can be added here,
# e.g. figure_formats <- c("jpg", "tiff") to also write the 1200 dpi TIFF. PDF is not written
# unless "pdf" is listed explicitly.
figure_formats      <- c("jpg")
figure_dpi_jpg      <- 600
figure_jpeg_quality <- 100

# ---- Excel styling -----------------------------------------------------------
xl_header_fill <- "#1F3864"   # navy
xl_header_font <- "#FFFFFF"
xl_band_fill   <- "#EEF2F7"   # light slate band

# ---- Smoke-test overrides (ONLY when --mode=smoke) ---------------------------
# Synthetic smoke runs use a smaller cross-validation grid and fewer repeats so
# the whole pipeline finishes in a few minutes. The live/offline paper modes
# never enter this block, so they use exactly the analysis.R settings above.
if (identical(opts$mode, "smoke")) {
  knot_candidates   <- 8       # single basis: the CV code path still runs
  selected_knots    <- max(knot_candidates)
  n_k_repeats       <- 1
  n_folds           <- 2
  n_one_per_athlete <- 3
  k_candidates      <- k_candidates[c("2 (AIC)", "3", "8", "log n (SBC)")]
}
