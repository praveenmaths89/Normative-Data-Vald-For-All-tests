# -----------------------------------------------------------------------------
# swap_model.R -- put a different metric in place of one of the paper's figures
#
# The eight headline models (Figures 3-6, Tables 3 and 4) are listed in
# `main_models` in analysis.R. If one of them turns out to be a poor choice, this
# script refits a replacement on its own, with exactly the settings the full run
# chose (spline knots, selection penalty, seeds), and writes its figure and its
# table rows in the same format. Nothing else has to be re-run: the catalogue,
# the cross-validation and the sample tables do not depend on which metrics are
# featured.
#
# Usage: edit the block below, then run this file top to bottom.
#        Candidate metrics can be browsed in outputs/tables/supplementary/
#        Table_S1 (fit quality) and Table_S5 (the centiles themselves).
#
# Cost: about 10-15 minutes per model, most of it the 1,000 bootstrap refits.
# -----------------------------------------------------------------------------

# ---- what to fit -------------------------------------------------------------
swap <- list(
  figure    = 6,                            # which figure number it replaces
  construct = "SLDJ peak landing force",    # label used in tables and captions
  y_label   = "Peak landing force (N)",     # y-axis label, with units
  test_type = "SLDJ",                       # as in tests_clean$test_type
  variable  = "Peak_Drop_Landing_Force"     # column name in tests_clean
)                                           # both sexes are fitted

# ---- set-up: reuse the pipeline's own functions and settings -----------------
# Sections 0-4 of analysis.R (packages, settings, helpers, cleaning, model data)
# are sourced; the modelling sections are not, so nothing is re-fitted here.
library(here)
source_upto <- function(file, marker) {
  lines <- readLines(file)
  stop_at <- grep(marker, lines, fixed = TRUE)[1] - 1
  code <- sub("^check_vald_for_new_data <- TRUE", "check_vald_for_new_data <- FALSE", lines[seq_len(stop_at)])
  eval(parse(text = code), envir = globalenv())
}
source_upto(here("analysis.R"), "# 5a. Choose the spline basis")

settings <- readRDS(file.path(out$models, "run_settings.rds"))
selected_knots <- settings$selected_knots     # as chosen by the full run's cross-validation
selection_k    <- settings$selection_k
n_bootstrap    <- settings$n_bootstrap
set.seed(settings$seed)
message("Refitting with the full run's settings: ", selected_knots, " knots, penalty ", selection_k)

dir_swap <- file.path(dir_out, "swap"); dir.create(dir_swap, recursive = TRUE, showWarnings = FALSE)

# ---- fit the replacement, both sexes -----------------------------------------
replacement <- as_tibble(swap) |>
  crossing(gender = c("Female", "Male")) |>
  mutate(model_id = paste(test_type, gender, variable, sep = " | "),
         result   = pmap(list(test_type, gender, variable), run_model, .progress = TRUE)) |>
  filter(!map_lgl(result, is.null))
if (nrow(replacement) == 0) stop("Neither sex could be fitted for ", swap$variable)

# ---- precision: the same athlete-level bootstrap as the main models ----------
plan(multisession, workers = max(1, parallelly::availableCores() - 1))
bootstrap <- replacement |>
  mutate(boot = map(result, \(r) {
    athletes <- unique(r$data$profile_id)
    future_map(seq_len(n_bootstrap), \(b) {
      pick <- tibble(profile_id = sample(athletes, replace = TRUE))
      d_b  <- inner_join(pick, r$data, by = "profile_id", relationship = "many-to-many")
      m <- refit_main(d_b, r)
      ages <- r$centiles$age[r$centiles$age >= min(d_b$age) & r$centiles$age <= max(d_b$age)]
      if (is.null(m) || !length(ages)) NULL else mutate(centiles_at(m, d_b, ages), replicate = b)
    }, .options = furrr_options(seed = TRUE, packages = c("gamlss", "tidyverse"))) |> list_rbind()
  }))
plan(sequential)

bootstrap_precision <- bootstrap |>
  mutate(precision = map2(result, boot, \(r, boot) {
    main_pars <- as_tibble(predict_parameters(r$fit$model, r$data, r$centiles$age)) |> mutate(age = r$centiles$age)
    p_fun <- get(paste0("p", r$fit$model$family[1]))
    boot |>
      pivot_longer(all_of(centile_labels), names_to = "centile", values_to = "value") |>
      left_join(main_pars, by = "age") |>
      mutate(z = qnorm(pmin(pmax(do.call(p_fun, c(list(q = value), as.list(pick(any_of(c("mu", "sigma", "nu", "tau")))))),
                                 1e-6), 1 - 1e-6))) |>
      summarise(lower_95 = quantile(value, 0.025), upper_95 = quantile(value, 0.975),
                se_z = sd(z), successful_refits = n(), .by = c(age, centile))
  })) |>
  select(figure, construct, test_type, gender, precision) |>
  unnest(precision) |>
  mutate(half_width_95 = (upper_95 - lower_95) / 2, meets_target = se_z <= target_se_z)

main_ok <- replacement |>
  mutate(precise_ages = map2(figure, gender, \(fig, g) {
    bootstrap_precision |> filter(figure == fig, gender == g, centile %in% c("P3", "P97")) |>
      summarise(ok = all(meets_target), .by = age) |> filter(ok) |> pull(age)
  }))

# ---- outputs in the same format as the paper's ------------------------------
# diagnostics row (as Table 3)
diagnostics <- main_ok |>
  mutate(family = map_chr(result, \(r) r$fit$family), shape = map_chr(result, \(r) r$fit$shape),
         diag = map(result, "diagnostics"),
         ages_meeting_benchmark = lengths(precise_ages)) |>
  unnest(diag) |>
  mutate(pass_all = pass_q & pass_coverage) |>
  select(-result, -coverage, -precise_ages)
write_csv(diagnostics, file.path(dir_swap, "diagnostics_row.csv"))

# look-up centiles (as Table 4)
reference_centiles <- main_ok |>
  mutate(ref = map(result, \(r) centiles_at(r$fit$model, r$data, all_ages(r)))) |>
  select(figure, construct, test_type, gender, ref) |> unnest(ref)
write_csv(reference_centiles, file.path(dir_swap, "all_centiles.csv"))
write_csv(bootstrap_precision, file.path(dir_swap, "bootstrap_precision.csv"))

# the figure, drawn by the same code as Figures 3-6
source_figure <- function(file) {
  lines <- readLines(file)
  from <- grep("^# Figures 3-6", lines)[1]
  to   <- grep("^# Figure 1: validation summary", lines)[1] - 1
  eval(parse(text = lines[from:to]), envir = globalenv())
}
out$figures_main <- dir_swap          # write the replacement figure next to its tables
source_figure(here("analysis.R"))

message("Replacement written to ", dir_swap,
        " -- check the figure, then update `main_models` in analysis.R if you keep it.")
