# =============================================================================
# R/06_export_tables.R -- Stage 8: paper tables and figures, tidy CSV copies,
#                         publication-formatted Excel workbooks
# -----------------------------------------------------------------------------
# Source: R_pipeline/analysis.R section 8 (lines 1538-1718), logic unchanged.
# It writes Tables 1, 2, 4, S10, Figures 1, 3-6 (separate files as in
# analysis.R) and Figure S1, and session_info.txt.
# Added after it (new outputs only):
#   * outputs/csv/        tidy copies of every table, with manuscript names;
#   * precision summaries for the outer centiles under BOTH definitions
#     (average of the P3 and P97 median SEs, and the larger of the two), per
#     model, to settle review item S6;
#   * Table S8 summary, Table S14 (selected ages), S13 (= Table 2);
#   * outputs/excel/      three styled workbooks.
# =============================================================================

# >>> analysis.R lines 1538-1718 (verbatim) >>>
# ---- 8. Paper outputs --------------------------------------------------------------------

# Table 1: sample, with the expected precision of the extreme centiles
table_1 <- combinations |>
  select(test_type, gender, n_tests, n_athletes, n_sports, min_age, max_age, mean_age, expected_se_z_p3) |>
  mutate(across(c(min_age, max_age, mean_age), \(x) round(x, 1)), expected_se_z_p3 = round(expected_se_z_p3, 3))
write_csv(table_1, file.path(out$tables_main, "Table_1_sample.csv"))

# Table 2: model specification (fixed text)
table_2 <- tribble(
  ~component,           ~specification,
  "Response",           "One ForceDecks metric per model, original scale (trial mean; same-day tests averaged)",
  "Stratification",     "Sex-specific; sports pooled within test type and sex",
  "Age scale",          "age^0.5 (age^1 as sensitivity analysis)",
  "Candidate families", "NO, GA, LN, WEI (2 parameters); BCCG (3); BCT, BCPE (4)",
  "Parameters",         paste0("mu, sigma penalised B-splines of age^0.5 (", selected_knots,
                                " intervals, chosen by cross-validation; smoothness by local GAIC, penalty log n); nu with 1-5 df (constant, linear or fixed-df spline); tau constant (WHO, 2009)"),
  "Outlier screening",  "Box-Cox transform, robust loess age trend, Tukey fences (1.5 IQR) on residuals (Horn et al., 2001); flagged values listed and excluded only in a sensitivity analysis",
  "Model selection",    "Family and nu df with the lowest SBC (Schwarz, 1978), as SLOfit (Blagus et al., 2023); eleven penalties from AIC to 12 cross-validated (Table S11) differ by ~2% in held-out quantile loss; AIC, GAIC(3) (WHO, 2009) and the cross-validation's best penalty as sensitivity analyses",
  "Calibration",        paste0("Q statistics (Royston & Wright, 2000) and chi-square test of centile-band counts adjusted by the design effect (Rao & Scott, 1981), each p > ", alpha, "; per-centile coverage shown against 95% binomial intervals"),
  "Reported range",     sprintf("All observed ages; ages where bootstrap SE (z scale) of P3 and P97 <= %.3f (precision of the CLSI/IFCC minimum reference sample of %d; Cole, 2021; Horn & Pesce, 2003) are flagged as meeting the benchmark", target_se_z, reference_sample_n),
  "Uncertainty",        paste0("Athlete-level bootstrap (", n_bootstrap, " resamples): 95% percentile intervals and SE on the z scale"),
  "Software",           paste0("R ", getRversion(), "; gamlss ", packageVersion("gamlss")))
write_csv(table_2, file.path(out$tables_main, "Table_2_model_specification.csv"))

# Sample size estimation and justification: every input, as JSS requires
# (Abt et al., 2025, elements 1-9). The study is retrospective and exploratory,
# so precision is assessed a posteriori (Ditroilo et al., 2025).
sample_size_inputs <- tribble(
  ~element,                     ~value,
  "Purpose",                    "Precision of the estimated centiles (accuracy in parameter estimation)",
  "Timing",                     "A posteriori: retrospective data, sample size not under the investigators' control; not preregistered",
  "Outcome",                    "P3 and P97 (least precise centiles) of the four headline constructs, by sex",
  "Method (expected)",          "Cole (2021): SE on the z scale = sqrt((1 + z^2 / 2) / n), n = athletes, no credit for smoothing",
  "Method (achieved)",          paste0("Athlete-level bootstrap, ", n_bootstrap, " resamples; SD of the resampled centiles on the main model's z scale"),
  "z for P3 / P97",             sprintf("%.3f", qnorm(0.97)),
  "Benchmark sample",           paste0(reference_sample_n, " individuals: CLSI/IFCC minimum for a reference interval (Horn & Pesce, 2003; CLSI EP28-A3c)"),
  "Benchmark centile z",        sprintf("%.3f (P3 / P97, the centiles being assessed)", qnorm(0.97)),
  "Target SE (z scale)",        sprintf("%.3f", target_se_z),
  "Type of effect",             "Standard error on the z-score scale (dimensionless); also 95% half-width in the metric's units",
  "Hypothesis tests",           "None: the study estimates centiles; no effect is tested, so no power calculation applies",
  "Exclusions",                 "See Table S9 (flow from VALD download to analysis data)",
  "Random seed",                "20260922",
  "Software",                   paste0("R ", getRversion(), "; gamlss ", packageVersion("gamlss"), "; gamlss.dist ",
                                       packageVersion("gamlss.dist"), "; stats (qnorm)"))
write_csv(sample_size_inputs, file.path(out$tables_supp, "Table_S10_sample_size_inputs.csv"))
writeLines(capture.output(sessionInfo()), file.path(dir_out, "session_info.txt"))   # every package version

# Table 4: look-up centiles at representative ages, with 95% intervals for P50
# Table 4: look-up centiles at representative ages, each with its athlete-level
# bootstrap 95% interval; P3/P97 also carry the SE on the z scale and the
# precision flag. Intervals for all seven centiles are in Table S8.
band_columns <- bootstrap_precision |>
  filter(centile %in% c("P3", "P50", "P97")) |>
  select(figure, gender, age, centile, lower_95, upper_95, se_z) |>
  pivot_wider(names_from = centile, values_from = c(lower_95, upper_95, se_z), names_glue = "{centile}_{.value}")

table_4 <- main_ok |>
  mutate(printed = map(result, \(r) tibble(age = lookup_in(r)))) |>
  select(figure, gender, printed) |> unnest(printed) |>
  inner_join(reference_centiles, by = c("figure", "gender", "age")) |>
  left_join(band_columns, by = c("figure", "gender", "age")) |>
  mutate(precision = if_else(P3_se_z <= target_se_z & P97_se_z <= target_se_z,
                             "meets benchmark", "lower precision"),
         across(where(is.double) & !age, \(x) signif(x, 4))) |>
  select(figure, construct, test_type, gender, age,
         P3, P3_lower_95, P3_upper_95, P10, P25, P50, P50_lower_95, P50_upper_95, P75, P90,
         P97, P97_lower_95, P97_upper_95, P3_se_z, P97_se_z, precision)
write_csv(table_4, file.path(out$tables_main, "Table_4_lookup_centiles.csv"))

# Print-ready version: P3, P50 and P97 as "value (lower-upper)", one block per
# model, as the table appears in the paper (all seven centiles are in Table S5)
digits_for <- function(x) max(0, 3 - ceiling(log10(max(abs(x), na.rm = TRUE))))   # ~3 significant digits
table_4_printed <- table_4 |>
  mutate(across(c(P3, P50, P97, ends_with("_95")), \(x) round(x, digits_for(P50))), .by = c(construct, gender)) |>
  transmute(construct, gender, age,
            P3  = sprintf("%s (%s-%s)", P3,  P3_lower_95,  P3_upper_95),
            P50 = sprintf("%s (%s-%s)", P50, P50_lower_95, P50_upper_95),
            P97 = sprintf("%s (%s-%s)", P97, P97_lower_95, P97_upper_95),
            precision)
write_csv(table_4_printed, file.path(out$tables_main, "Table_4_lookup_centiles_printed.csv"))

# Figures 3-6: centile curves with observed tests and 95% bands for P3, P50, P97
centile_style <- tibble(centile = centile_labels,
                        linetype = c("dotted", "dashed", "solid", "solid", "solid", "dashed", "dotted"),
                        linewidth = c(0.4, 0.4, 0.3, 0.8, 0.3, 0.4, 0.4))
# y-axis range for a centile panel: the observations and the fitted centiles
figure_y_limits <- function(r) range(c(r$data$y, unlist(r$centiles[centile_labels])), na.rm = TRUE)
walk(unique(main_ok$figure), \(fig) {
  rows <- filter(main_ok, figure == fig)
  panels <- map(seq_len(nrow(rows)), \(i) {
    r <- rows$result[[i]]
    curves <- pivot_longer(r$centiles, all_of(centile_labels), names_to = "centile", values_to = "value") |>
      left_join(centile_style, by = "centile") |> mutate(centile = factor(centile, centile_labels))
    bands <- filter(bootstrap_precision, figure == fig, gender == rows$gender[i], centile %in% c("P3", "P50", "P97"))
    # each grid age owns the stretch of curve half-way to its neighbours; it is
    # black if that age meets the precision benchmark, grey otherwise
    step <- diff(r$centiles$age[1:2]) / 2
    segments <- curves |>
      mutate(x0 = pmax(age - step, min(age)), x1 = pmin(age + step, max(age)),
             y0 = approx(age, value, x0)$y, y1 = approx(age, value, x1)$y,
             precision = factor(if_else(age %in% rows$precise_ages[[i]], "Meets precision benchmark", "Below precision benchmark"),
                                levels = c("Meets precision benchmark", "Below precision benchmark")),
             .by = centile)
    ggplot() +
      # 95% bootstrap bands (opaque, no transparency): P3/P97 light, P50 darker
      geom_ribbon(data = filter(bands, centile != "P50"), aes(age, ymin = lower_95, ymax = upper_95, group = centile),
                  fill = "#CFE0EE") +
      geom_ribbon(data = filter(bands, centile == "P50"), aes(age, ymin = lower_95, ymax = upper_95), fill = "#9DC3E0") +
      geom_point(data = r$data, aes(age, y), colour = "grey45", size = 0.45, shape = 16) +
      geom_segment(data = segments, aes(x0, y0, xend = x1, yend = y1, linetype = centile, linewidth = centile,
                                        colour = precision)) +
      # zero-length (invisible) segment of each precision level, so the legend
      # shows both levels even when a panel has only one
      geom_segment(data = tibble(precision = factor(levels(segments$precision), levels(segments$precision)),
                                 x = min(segments$x0), y = segments$y0[1]),
                   aes(x, y, xend = x, yend = y, colour = precision)) +
      scale_colour_manual(values = c("Meets precision benchmark" = "black", "Below precision benchmark" = "grey60"),
                          limits = levels(segments$precision), name = NULL,
                          # shown once (last panel): patchwork does not merge it reliably
                          guide = if (i == nrow(rows)) guide_legend(order = 2, nrow = 2,
                                    override.aes = list(linetype = "solid", linewidth = 0.8)) else "none") +
      scale_linetype_manual(values = set_names(centile_style$linetype, centile_labels), name = "Centile",
                            guide = guide_legend(order = 1, nrow = 2)) +
      scale_linewidth_manual(values = set_names(centile_style$linewidth, centile_labels), name = "Centile",
                             guide = guide_legend(order = 1, nrow = 2)) +
      # axes span the observations and the fitted centiles; where a 95% band is
      # wider (sparse ages) it is clipped at the axis (stated in the caption;
      # full values in Table S8)
      coord_cartesian(ylim = figure_y_limits(r)) +
      labs(x = "Age (years)", y = rows$y_label[i], subtitle = rows$gender[i]) +
      theme_jss() + theme(plot.subtitle = element_text(size = 9, face = "bold"))
  })
  figure_plot <- wrap_plots(panels, ncol = 2, guides = "collect") + plot_annotation(tag_levels = "A", tag_prefix = "(", tag_suffix = ")") &
    theme(legend.position = "bottom")
  save_figure(figure_plot, out$figures_main, sprintf("Figure_%d_%s", fig, str_replace_all(tolower(rows$construct[1]), "[^a-z]+", "_")), height = 95)
})

# Figure 1: validation summary across the catalogue
if (run_catalogue) {
  fig1a <- ggplot(count(catalogue_summary, family), aes(fct_relevel(family, names(families)), n)) +
    geom_col(fill = okabe_ito[1], width = 0.7) + geom_text(aes(label = n), vjust = -0.3, size = 2.6) +
    labs(x = "Selected family", y = "Models") + theme_jss()
  fig1b <- ggplot(catalogue_summary, aes(mean_z, sd_z)) +
    geom_vline(xintercept = 0, linetype = "dotted", linewidth = 0.3) +        # targets of a calibrated model
    geom_hline(yintercept = 1, linetype = "dotted", linewidth = 0.3) +
    geom_point(size = 0.5, shape = 16, colour = okabe_ito[1]) +
    labs(x = "Mean of quantile residuals", y = "SD of quantile residuals") + theme_jss()
  fig1c <- ggplot(catalogue_summary, aes(pmin(q1_p, q2_p, q3_p, q4_p, na.rm = TRUE))) +
    geom_histogram(breaks = seq(0, 1, 0.05), fill = okabe_ito[1], colour = "white") +
    geom_vline(xintercept = alpha, linetype = "dashed") +
    labs(x = "Smallest Q-statistic p-value", y = "Models") + theme_jss()
  fig1d <- ggplot(catalogue_summary, aes(coverage_chisq_p)) +
    geom_histogram(breaks = seq(0, 1, 0.05), fill = okabe_ito[1], colour = "white") +
    geom_vline(xintercept = alpha, linetype = "dashed") +
    labs(x = "Coverage test p-value (design-effect adjusted)", y = "Models") + theme_jss()
  figure_1 <- (fig1a + fig1b) / (fig1c + fig1d) + plot_annotation(tag_levels = "A", tag_prefix = "(", tag_suffix = ")")
  save_figure(figure_1, out$figures_main, "Figure_1_validation_summary", height = 125)
}

# Figure S1: cohort (age by sex, sports, test sessions by age band, tests per athlete)
cohort_age <- ggplot(analysis_data, aes(age_at_test, fill = gender)) +
  geom_histogram(binwidth = 1, position = "stack", colour = "white", linewidth = 0.2) +
  scale_fill_manual(values = sex_colours, name = NULL) +
  labs(x = "Age at test (years)", y = "Test sessions") + theme_jss()
cohort_sport <- analysis_data |> distinct(profile_id, sport, gender) |>
  ggplot(aes(fct_rev(fct_infreq(sport)), fill = gender)) + geom_bar(width = 0.7) + coord_flip() +
  scale_fill_manual(values = sex_colours, name = NULL) + labs(x = NULL, y = "Athletes") + theme_jss()
cohort_band <- analysis_data |> count(test_type, age_band) |>
  mutate(age_band = factor(age_band, c("<12", "12-14", "15-17", "18-20", "21-24", "25+", "Unknown"))) |>
  ggplot(aes(age_band, fct_rev(factor(test_type, jump_tests)), fill = n)) + geom_tile(colour = "white") +
  geom_text(aes(label = n), size = 2.4) + scale_fill_gradient(low = "grey95", high = okabe_ito[6], name = "Sessions") +
  labs(x = "Age band (years)", y = NULL) + theme_jss()
cohort_per_athlete <- analysis_data |> count(profile_id, name = "sessions") |>
  ggplot(aes(sessions)) + geom_histogram(binwidth = 1, fill = okabe_ito[1], colour = "white") +
  labs(x = "Test sessions per athlete", y = "Athletes") + theme_jss()
figure_s1 <- (cohort_age + cohort_sport) / (cohort_band + cohort_per_athlete) +
  plot_annotation(tag_levels = "A", tag_prefix = "(", tag_suffix = ")")
save_figure(figure_s1, out$figures_supp, "Figure_S1_cohort", height = 140)

message("All tables and figures written to ", dir_out)

# <<< analysis.R lines 1538-1718 <<<


# =============================================================================
# Added exports (do not change any analysis result)
# =============================================================================

read_if <- function(path) if (file.exists(path)) read_csv(path, show_col_types = FALSE) else NULL

# ---- Precision of the outer centiles, summarised two ways (review item S6) ---
# For each headline model and over all ages of its grid:
#   median_se_P3, median_se_P97 : as printed in Supplementary Table S8
#   avg_of_medians              : (median SE P3 + median SE P97) / 2
#   larger_of_medians           : max(median SE P3, median SE P97)
#   median_of_age_average       : median over ages of (SE P3 + SE P97) / 2
#   median_of_age_larger        : median over ages of max(SE P3, SE P97)
precision_definitions <- function(bp) {
  bp |>
    filter(centile %in% c("P3", "P97")) |>
    select(figure, construct, gender, age, centile, se_z) |>
    pivot_wider(names_from = centile, values_from = se_z) |>
    summarise(n_ages = n(),
              median_se_P3 = median(P3, na.rm = TRUE),
              median_se_P97 = median(P97, na.rm = TRUE),
              avg_of_medians = (median(P3, na.rm = TRUE) + median(P97, na.rm = TRUE)) / 2,
              larger_of_medians = max(median(P3, na.rm = TRUE), median(P97, na.rm = TRUE)),
              median_of_age_average = median((P3 + P97) / 2, na.rm = TRUE),
              median_of_age_larger = median(pmax(P3, P97), na.rm = TRUE),
              .by = c(figure, construct, gender)) |>
    arrange(figure, desc(gender))
}

precision_ranges <- function(pd) {
  pd |>
    summarise(across(c(avg_of_medians, larger_of_medians, median_of_age_average, median_of_age_larger),
                     list(min = min, max = max)), .by = gender) |>
    arrange(desc(gender))
}

bp_file <- file.path(out$tables_supp, "Table_S8_bootstrap_precision.csv")
if (file.exists(bp_file)) {
  precision_defs <- precision_definitions(read_csv(bp_file, show_col_types = FALSE))
  write_csv(precision_defs, file.path(out$tables_supp, "Table_S8_precision_summary_by_model.csv"))
  write_csv(precision_ranges(precision_defs), file.path(out$tables_supp, "Table_S8_precision_ranges_by_sex.csv"))
}

# ---- Table S8 printed summary (as in the supplement) ------------------------
if (file.exists(bp_file)) {
  bp <- read_csv(bp_file, show_col_types = FALSE)
  table_s8_summary <- bp |>
    filter(centile %in% c("P3", "P97")) |>
    summarise(ages = n_distinct(age),
              ages_meeting = n_distinct(age[centile == "P3" & meets_target &
                                              age %in% age[centile == "P97" & meets_target]]),
              .by = c(figure, construct, gender)) |>
    left_join(bp |> filter(centile == "P3") |> summarise(median_se_P3 = median(se_z), hw_P3 = median(half_width_95), .by = c(figure, gender)),
              by = c("figure", "gender")) |>
    left_join(bp |> filter(centile == "P97") |> summarise(median_se_P97 = median(se_z), hw_P97 = median(half_width_95), .by = c(figure, gender)),
              by = c("figure", "gender"))
  write_csv(table_s8_summary, file.path(out$tables_supp, "Table_S8_printed_summary.csv"))
}

# ---- Supplementary Table S14 = printed look-up centiles at selected ages ----
lk <- file.path(out$tables_main, "Table_4_lookup_centiles_printed.csv")
if (file.exists(lk)) file.copy(lk, file.path(out$tables_supp, "Table_S14_lookup_centiles_printed.csv"), overwrite = TRUE)
t2 <- file.path(out$tables_main, "Table_2_model_specification.csv")
if (file.exists(t2)) file.copy(t2, file.path(out$tables_supp, "Table_S13_model_specification.csv"), overwrite = TRUE)

# ---- Tidy CSV copies under outputs/csv ---------------------------------------
csv_sources <- list(
  "Table_1_sample.csv"                         = file.path(out$tables_main, "Table_1_sample.csv"),
  "Table_2_model_specification.csv"            = file.path(out$tables_main, "Table_2_model_specification.csv"),
  "Table_3_main_model_diagnostics.csv"         = file.path(out$tables_main, "Table_3_main_model_diagnostics.csv"),
  "Table_4_lookup_centiles.csv"                = file.path(out$tables_main, "Table_4_lookup_centiles.csv"),
  "Table_S14_lookup_centiles_printed.csv"      = file.path(out$tables_main, "Table_4_lookup_centiles_printed.csv"),
  "Table_S1_catalogue_diagnostics.csv"         = file.path(out$tables_supp, "Table_S1_catalogue_diagnostics.csv"),
  "Table_S2_coverage_by_combination.csv"       = file.path(out$tables_supp, "Table_S2_coverage_by_combination.csv"),
  "Table_S3_sample_and_precision.csv"          = file.path(out$tables_supp, "Table_S3_sample_and_precision.csv"),
  "Table_S4a_family_by_penalty.csv"            = file.path(out$tables_supp, "Table_S4a_family_by_penalty.csv"),
  "Table_S4b_family_agreement_by_penalty.csv"  = file.path(out$tables_supp, "Table_S4b_family_agreement_by_penalty.csv"),
  "Table_S5_all_centiles_0.5y_grid.csv"        = file.path(out$tables_supp, "Table_S5_all_centiles_0.5y_grid.csv"),
  "Table_S6_sensitivity_summary.csv"           = file.path(out$tables_supp, "Table_S6_sensitivity_summary.csv"),
  "Table_S7_cross_validated_coverage.csv"      = file.path(out$tables_supp, "Table_S7_cross_validated_coverage.csv"),
  "Table_S8_bootstrap_precision.csv"           = file.path(out$tables_supp, "Table_S8_bootstrap_precision.csv"),
  "Table_S8_precision_summary_by_model.csv"    = file.path(out$tables_supp, "Table_S8_precision_summary_by_model.csv"),
  "Table_S8_precision_ranges_by_sex.csv"       = file.path(out$tables_supp, "Table_S8_precision_ranges_by_sex.csv"),
  "Table_S9_sample_flow.csv"                   = file.path(out$tables_supp, "Table_S9_sample_flow.csv"),
  "Table_S10_sample_size_inputs.csv"           = file.path(out$tables_supp, "Table_S10_sample_size_inputs.csv"),
  "Table_S11_penalty_cross_validation.csv"     = file.path(out$tables_supp, "Table_S11_penalty_cross_validation.csv"),
  "Table_S11a_penalty_cross_validation_by_model.csv" = file.path(out$tables_supp, "Table_S11a_penalty_cross_validation_by_model.csv"),
  "Table_S11b_penalty_cross_validation_totals.csv"   = file.path(out$tables_supp, "Table_S11b_penalty_cross_validation_totals.csv"),
  "Table_S11c_knots_cross_validation.csv"      = file.path(out$tables_supp, "Table_S11c_knots_cross_validation.csv"),
  "Table_S12_sports_by_age.csv"                = file.path(out$tables_supp, "Table_S12_sports_by_age.csv"),
  "Table_S13_model_specification.csv"          = file.path(out$tables_supp, "Table_S13_model_specification.csv"),
  "empirical_vs_fitted_by_age.csv"             = file.path(out$diagnostics, "empirical_vs_fitted_by_age.csv"),
  "sensitivity_centiles.csv"                   = file.path(out$sensitivity, "sensitivity_centiles.csv"),
  "sensitivity_summary.csv"                    = file.path(out$sensitivity, "sensitivity_summary.csv")
)
dir_create_safe(out$csv)
for (nm in names(csv_sources)) {
  src <- csv_sources[[nm]]
  if (!file.exists(src)) next
  d <- read_csv(src, show_col_types = FALSE)
  assert_no_pii(d, nm)
  write_csv(d, file.path(out$csv, nm))
}
log_msg("Tidy CSV copies written to ", out$csv)

# ---- Excel workbooks ---------------------------------------------------------
if (isTRUE(opts$run_excel)) {
  check_packages("openxlsx")
  dir_create_safe(out$excel)
  meta <- c(
    paste("Generated:", format(Sys.time(), "%Y-%m-%d %H:%M %Z")),
    paste("Mode:", opts$mode),
    paste("R:", R.version.string, "| gamlss:", as.character(packageVersion("gamlss"))),
    paste("Random seed:", analysis_seed, "| bootstrap resamples:", n_bootstrap),
    "Source: modular R pipeline refactored from R_pipeline/analysis.R (commit 75bb6ec).",
    "Individual-level athlete records are not included.",
    "")
  sheet_notes <- list(
    "Table_1"  = "Age in years. Expected SE: Cole (2021) SE of P3/P97 on the z scale from the number of athletes.",
    "Table_4"  = "Bootstrap 95% intervals for P3, P50 and P97. Precision: 'meets benchmark' when SE_z of both P3 and P97 <= 0.152.",
    "Table_S8" = "Bootstrap SE on the z scale and 95% percentile intervals at every grid age and centile.")

  add_csv_sheet <- function(wb, sheet, file, title, notes = character()) {
    p <- file.path(out$csv, file)
    if (!file.exists(p)) return(invisible(NULL))
    xl_add_table(wb, sheet, read_csv(p, show_col_types = FALSE), title = title, notes = notes)
  }

  # Main tables
  wb <- xl_new_workbook("JSS main tables: Age- and Sex-Specific Centile References for Force-Platform Jump Tests in Athletes",
                        c(meta, "Sheets: Table 1 (sample), Table 2 (Table 3 in the pipeline output: main-model diagnostics), Table 3 (look-up centiles, Supplementary Table S14)."))
  add_csv_sheet(wb, "Table_1_sample", "Table_1_sample.csv", "Table 1. Sample characteristics and expected precision", sheet_notes$Table_1)
  add_csv_sheet(wb, "Table_2_specification", "Table_2_model_specification.csv", "Model specification (Supplementary Table S13)")
  add_csv_sheet(wb, "Table_2_main_diagnostics", "Table_3_main_model_diagnostics.csv", "Table 2 (pipeline file Table_3). Fitted models, calibration and precision for the eight main models")
  add_csv_sheet(wb, "Table_S14_lookup", "Table_S14_lookup_centiles_printed.csv", "Supplementary Table S14. Centiles at selected ages", sheet_notes$Table_4)
  add_csv_sheet(wb, "Lookup_full", "Table_4_lookup_centiles.csv", "Look-up centiles, all columns", sheet_notes$Table_4)
  xl_save(wb, file.path(out$excel, "JSS_Main_Tables.xlsx"))

  # Supplementary tables
  wb <- xl_new_workbook("JSS supplementary tables S1-S14", c(meta,
    "Printed supplementary tables are extracts; S1, S5, S8 and S11a are complete only as CSV files."))
  supp_sheets <- list(
    S1 = c("Table_S1_catalogue_diagnostics.csv", "Table S1. Catalogue diagnostics (all models)"),
    S2 = c("Table_S2_coverage_by_combination.csv", "Table S2. Empirical coverage by combination"),
    S3 = c("Table_S3_sample_and_precision.csv", "Table S3. Sample and expected precision"),
    S4a = c("Table_S4a_family_by_penalty.csv", "Table S4a. Family by penalty"),
    S4b = c("Table_S4b_family_agreement_by_penalty.csv", "Table S4b. Family agreement by penalty"),
    S5 = c("Table_S5_all_centiles_0.5y_grid.csv", "Table S5. All centiles on the 0.5-year grid"),
    S6 = c("Table_S6_sensitivity_summary.csv", "Table S6. Sensitivity analyses"),
    S7 = c("Table_S7_cross_validated_coverage.csv", "Table S7. Cross-validated coverage"),
    S8 = c("Table_S8_bootstrap_precision.csv", "Table S8. Bootstrap precision"),
    S8_summary = c("Table_S8_precision_summary_by_model.csv", "Table S8 summary and outer-centile definitions (review item S6)"),
    S9 = c("Table_S9_sample_flow.csv", "Table S9. Flow from download to analysis data"),
    S10 = c("Table_S10_sample_size_inputs.csv", "Table S10. Sample size inputs"),
    S11 = c("Table_S11_penalty_cross_validation.csv", "Table S11. Penalty cross-validation"),
    S11a = c("Table_S11a_penalty_cross_validation_by_model.csv", "Table S11a. Penalty cross-validation by model"),
    S11b = c("Table_S11b_penalty_cross_validation_totals.csv", "Table S11b. Penalty totals"),
    S11c = c("Table_S11c_knots_cross_validation.csv", "Table S11c. Basis cross-validation"),
    S12 = c("Table_S12_sports_by_age.csv", "Table S12. Sport mix by age band"),
    S13 = c("Table_S13_model_specification.csv", "Table S13. Model specification"),
    S14 = c("Table_S14_lookup_centiles_printed.csv", "Table S14. Centiles at selected ages"))
  for (sh in names(supp_sheets)) add_csv_sheet(wb, sh, supp_sheets[[sh]][1], supp_sheets[[sh]][2])
  xl_save(wb, file.path(out$excel, "JSS_Supplementary_Tables.xlsx"))

  # Full catalogue
  wb <- xl_new_workbook("JSS full catalogue of fitted models", c(meta,
    "Model summary and diagnostics (S1), centile grids (S5), sensitivity, precision."))
  add_csv_sheet(wb, "Catalogue_diagnostics", "Table_S1_catalogue_diagnostics.csv", "Diagnostics of every fitted model")
  add_csv_sheet(wb, "Centile_grids_0.5y", "Table_S5_all_centiles_0.5y_grid.csv", "Centiles on the 0.5-year grid, every model")
  add_csv_sheet(wb, "Coverage_by_combination", "Table_S2_coverage_by_combination.csv", "Mean coverage by combination")
  add_csv_sheet(wb, "Family_by_penalty", "Table_S4a_family_by_penalty.csv", "Family by penalty")
  add_csv_sheet(wb, "Sensitivity_summary", "sensitivity_summary.csv", "Sensitivity summary, eight main models")
  add_csv_sheet(wb, "Bootstrap_precision", "Table_S8_bootstrap_precision.csv", "Bootstrap precision, eight main models")
  add_csv_sheet(wb, "Precision_definitions", "Table_S8_precision_summary_by_model.csv", "Outer-centile precision under both definitions")
  if (file.exists(file.path(out$csv, "variable_screening.csv")))
    add_csv_sheet(wb, "Variable_screening", "variable_screening.csv", "Candidate variables and screening outcome")
  xl_save(wb, file.path(out$excel, "JSS_Full_Catalogue_935_Models.xlsx"))
}
