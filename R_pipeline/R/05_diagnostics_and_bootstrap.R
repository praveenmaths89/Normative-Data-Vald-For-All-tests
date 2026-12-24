# =============================================================================
# R/05_diagnostics_and_bootstrap.R -- Stages 6-7: calibration, cross-validated
#                                     coverage, sensitivity analyses
# -----------------------------------------------------------------------------
# Source: R_pipeline/analysis.R sections 6 and 7 (lines 1308-1536), logic
# unchanged. Writes Table 3, Tables S1, S2, S4a, S4b, S5, S6, S7, the worm
# plots, empirical_vs_fitted_by_age.csv, Figure 2, Figure S2 and the
# sensitivity outputs. (The athlete-level bootstrap itself is part of stage 5c
# in R/04_fit_gamlss_models.R, as in analysis.R.)
# The flagged-outlier listing (outputs/diagnostics/flagged_outliers.csv) holds
# profile identifiers: it is private and never copied to csv/, excel/ or a
# public release.
# =============================================================================

# >>> analysis.R lines 1308-1536 (verbatim) >>>
# ---- 6. Validate -----------------------------------------------------------------------
# Calibration of every model: residual moments, coverage, Q statistics; for the
# main models also worm plots, empirical-versus-fitted centiles by age and
# cross-validated coverage (athletes held out).

# 6a. Diagnostics table for the main models (manuscript Table 3)
main_summary <- main_fits |>
  filter(!map_lgl(result, is.null)) |>
  mutate(family = map_chr(result, \(r) r$fit$family),
         nu  = map_dbl(result, \(r) if ("nu"  %in% r$fit$model$parameters) mean(fitted(r$fit$model, "nu"))  else NA),
         tau = map_dbl(result, \(r) if ("tau" %in% r$fit$model$parameters) mean(fitted(r$fit$model, "tau")) else NA),
         diag = map(result, "diagnostics"),
         precise_from = map_dbl(precise_ages, \(a) if (length(a)) min(a) else NA),
         precise_to   = map_dbl(precise_ages, \(a) if (length(a)) max(a) else NA),
         ages_meeting_benchmark = lengths(precise_ages)) |>
  unnest(diag) |>
  mutate(pass_all = pass_q & pass_coverage)
main_summary <- mutate(main_summary, shape = map_chr(result, \(r) r$fit$shape), .after = family)
write_csv(select(main_summary, -result, -coverage, -precise_ages), file.path(out$tables_main, "Table_3_main_model_diagnostics.csv"))

# 6b. Catalogue diagnostics (Supplementary Table S1) and family agreement (S4)
if (run_catalogue) {
  catalogue_summary <- catalogue |>
    filter(!map_lgl(result, is.null)) |>
    mutate(family = map_chr(result, "family"), family_aic = map_chr(result, "family_aic"),
           family_gaic3 = map_chr(result, "family_gaic3"),
           diag = map(result, "diagnostics")) |>
    unnest(diag) |>
    mutate(pass_all = pass_q & pass_coverage, sample_label = reference_grade(n_athletes))
  write_csv(select(catalogue_summary, -result, -coverage), file.path(out$tables_supp, "Table_S1_catalogue_diagnostics.csv"))
  message("Catalogue models meeting the CLSI minimum of ", reference_sample_n, " athletes: ",
          sum(catalogue_summary$sample_label == "meets CLSI minimum"), " of ", nrow(catalogue_summary))
  # Families chosen by the main penalty against those SBC and GAIC(3) would choose
  write_csv(count(catalogue_summary, family, family_aic, family_gaic3),
            file.path(out$tables_supp, "Table_S4a_family_by_penalty.csv"))
  write_csv(summarise(catalogue_summary, models = n(),
                      pct_agree_aic = 100 * mean(family == family_aic),
                      pct_agree_gaic3 = 100 * mean(family == family_gaic3), .by = c(test_type, gender)),
            file.path(out$tables_supp, "Table_S4b_family_agreement_by_penalty.csv"))
  write_csv(catalogue_summary |> select(test_type, gender, variable, coverage) |> unnest(coverage) |>
              summarise(mean_empirical = mean(empirical), pct_within_interval = 100 * mean(empirical >= lower_95 & empirical <= upper_95),
                        .by = c(test_type, gender, centile, nominal)),
            file.path(out$tables_supp, "Table_S2_coverage_by_combination.csv"))
  # Full grid for every catalogue model. Each row carries the model's sample size,
  # its expected precision (Cole formula, no smoothing credit) and whether it
  # meets the CLSI minimum, so no curve can be read without its sample behind it.
  write_csv(catalogue |> filter(!map_lgl(result, is.null)) |>
              mutate(centiles = map(result, "centiles")) |> select(test_type, gender, variable, centiles) |> unnest(centiles) |>
              left_join(select(catalogue_summary, test_type, gender, variable, n_tests, n_athletes, sample_label),
                        by = c("test_type", "gender", "variable")) |>
              left_join(select(combinations, test_type, gender, expected_se_z_p3),
                        by = c("test_type", "gender")),
            file.path(out$tables_supp, "Table_S5_all_centiles_0.5y_grid.csv"))
  message("Catalogue: ", nrow(catalogue_summary), " models; passing every check: ", sum(catalogue_summary$pass_all, na.rm = TRUE))
}

# 6c. Worm plots for the main models (van Buuren & Fredriks, 2001)
walk(seq_len(nrow(main_fits)), \(i) {
  r <- main_fits$result[[i]]
  if (is.null(r)) return()
  name <- sprintf("Worm_plot_Figure%d_%s_%s", main_fits$figure[i], str_replace_all(main_fits$test_type[i], " ", "_"), main_fits$gender[i])
  # JPEG output (figure_formats, default "jpg"); the drawing call is the analysis.R call
  for (fmt in open_figure_devices(out$worm_plots, name, 6.85, 5.5, pointsize = 9)) {
    wp(r$fit$model, xvar = r$data$age)                    # gamlss default age groups
    dev.off()
  }
})

# 6d. Empirical versus fitted centiles by age group (as SLOfit). Age groups hold
#     equal numbers of tests, using the same number of groups as the Q
#     statistics (gamlss default, 10), so no group is too small to have centiles
n_age_groups <- eval(formals(Q.stats)$n.inter)
empirical_vs_fitted <- main_fits |>
  filter(!map_lgl(result, is.null)) |>
  mutate(points = map(result, \(r) {
    empirical <- r$data |>
      mutate(age_group = ntile(age, n_age_groups)) |>
      reframe(age = median(age), centile = centile_labels, empirical = quantile(y, centile_levels), n = n(),
              .by = age_group)
    # model centiles at the median age of each group
    fitted <- centiles_at(r$fit$model, r$data, unique(empirical$age)) |>
      pivot_longer(all_of(centile_labels), names_to = "centile", values_to = "fitted")
    left_join(empirical, fitted, by = c("age", "centile"))
  })) |>
  select(figure, construct, y_label, gender, points) |>
  unnest(points)
write_csv(empirical_vs_fitted, file.path(out$diagnostics, "empirical_vs_fitted_by_age.csv"))

plot_empirical_vs_fitted <- empirical_vs_fitted |>
  mutate(panel = paste0(construct, ", ", tolower(gender)), centile = factor(centile, centile_labels)) |>
  ggplot(aes(age, colour = centile)) +
  geom_line(aes(y = fitted)) +
  geom_point(aes(y = empirical, shape = centile), size = 1.3) +
  facet_wrap(~panel, scales = "free", ncol = 2) +
  scale_colour_manual(values = okabe_ito, name = "Centile") +
  scale_shape_manual(values = c(16, 17, 15, 3, 4, 8, 1), name = "Centile") +
  labs(x = "Age (years)", y = "Value (units as in Figures 3–6)") +
  theme_jss()
save_figure(plot_empirical_vs_fitted, out$figures_supp, "Figure_S2_empirical_vs_fitted_centiles", height = 215)

# 6e. Cross-validated coverage: fit on 4/5 of athletes, check the held-out 1/5.
#     Only held-out tests inside the training age range are scored (see
#     in_training_range, section 5).
cv_coverage <- main_fits |>
  filter(!map_lgl(result, is.null)) |>
  mutate(cv = map(result, \(r) {
    athletes <- unique(r$data$profile_id)
    # Athlete-level folds, as in the cross-validation of stage 4 (no athlete in both sets)
    fold_of  <- set_names(sample(rep_len(seq_len(n_folds), length(athletes))), athletes)
    d <- mutate(r$data, fold = fold_of[profile_id])
    u <- map(seq_len(n_folds), \(k) {
      train <- filter(d, fold != k); test <- in_training_range(filter(d, fold == k), train)
      m <- refit_main(train, r)
      if (is.null(m)) return(NULL)
      pars <- predict_parameters(m, train, test$age)
      do.call(get(paste0("p", m$family[1])), c(list(q = test$y), pars))       # probability integral transform
    }) |> unlist()
    tibble(centile = centile_labels, nominal = 100 * centile_levels,
           cv_empirical = map_dbl(centile_levels, \(p) 100 * mean(u <= p)), n_held_out = length(u))
  })) |>
  select(figure, construct, test_type, gender, cv) |>
  unnest(cv)
write_csv(cv_coverage, file.path(out$tables_supp, "Table_S7_cross_validated_coverage.csv"))

# 6f. Figure 2: in-sample and cross-validated coverage for the main models
plot_coverage <- main_summary |>
  select(figure, construct, gender, coverage) |>
  unnest(coverage) |>
  left_join(cv_coverage, by = c("figure", "construct", "gender", "centile", "nominal")) |>
  mutate(panel = paste0(construct, "\n", gender)) |>
  pivot_longer(c(empirical, cv_empirical), names_to = "fit", values_to = "observed") |>
  mutate(fit = if_else(fit == "empirical", "In-sample", "Cross-validated (athletes held out)")) |>
  ggplot(aes(nominal, observed, colour = fit, linetype = fit, shape = fit)) +
  geom_ribbon(aes(x = nominal, ymin = lower_95, ymax = upper_95), fill = "grey88",           # 95% binomial interval
              colour = NA, inherit.aes = FALSE, data = \(d) distinct(d, panel, nominal, lower_95, upper_95)) +
  geom_abline(linetype = "dotted", linewidth = 0.3) +
  geom_line(linewidth = 0.5) + geom_point(size = 1.2) +
  facet_wrap(~panel, ncol = 4) +
  scale_colour_manual(values = okabe_ito[1:2], name = NULL) +
  scale_linetype_manual(values = c("solid", "dashed"), name = NULL) +
  scale_shape_manual(values = c(16, 1), name = NULL) +
  scale_x_continuous(breaks = 100 * centile_levels) +
  labs(x = "Nominal centile (%)", y = "Observations below centile (%)") +
  theme_jss() + theme(axis.text.x = element_text(angle = 90, vjust = 0.5, size = 7))
save_figure(plot_coverage, out$figures_main, "Figure_2_main_model_coverage", height = 105)




# ---- 7. Sensitivity analyses (main eight models) -----------------------------------------
# How much do the centiles move under reasonable alternative choices?

# Printed look-up ages for Table 4: round years across the model's own age
# range, at the smallest of these steps that keeps the block readable. This is a
# table-length choice only; every age of the 0.5-year grid is in Table S5.
lookup_steps <- c(1, 2, 5, 10)
lookup_rows  <- 12
lookup_in <- function(r) {
  rng  <- range(r$centiles$age)
  fits <- map_lgl(lookup_steps, \(s) length(seq(ceiling(rng[1] / s) * s, floor(rng[2] / s) * s, s)) <= lookup_rows)
  step <- lookup_steps[which(fits)[1]]
  seq(ceiling(rng[1] / step) * step, floor(rng[2] / step) * step, step)
}

# Centiles at the given ages from a refit on changed data / settings (NULL if it
# fails); only ages inside the refitted data's age range
refit_centiles <- function(d, r, ages, power = age_power) {
  ages <- ages[ages >= min(d$age) & ages <= max(d$age)]
  if (length(ages) == 0) return(NULL)
  m <- refit_main(d, r)
  if (is.null(m)) return(NULL)
  centiles_at(m, d, ages, power = power)
}
# Sensitivity analyses compare centiles at every age of the model's grid
all_ages <- function(r) r$centiles$age

# 7a. Each alternative analysis, compared with the main model at every age
reference_centiles <- main_ok |>
  mutate(ref = map(result, \(r) if (length(all_ages(r))) centiles_at(r$fit$model, r$data, all_ages(r)) else NULL)) |>
  select(figure, construct, test_type, gender, ref) |>
  unnest(ref)

# Centiles of the model a sensitivity penalty chose (NULL if it chose the main model)
alternative_centiles <- function(r, which) {
  a <- r$fit$alternatives[[which]]
  same <- a$family == r$fit$family && identical(a$nu_df, r$fit$nu_df)
  if (same || !length(all_ages(r))) NULL else centiles_at(a$model, r$data, all_ages(r))
}

sensitivity_runs <- main_ok |>
  mutate(
    # one randomly chosen test per athlete, repeated 20 times and averaged
    one_per_athlete = map(result, \(r) map(seq_len(n_one_per_athlete), \(i)
        refit_centiles(slice_sample(r$data, n = 1, by = profile_id), r, all_ages(r))) |>
        list_rbind() |> (\(x) if (nrow(x)) summarise(x, across(all_of(centile_labels), mean), .by = age) else NULL)()),
    # age on its original scale instead of age^0.5
    untransformed_age = map(result, \(r) refit_centiles(mutate(r$data, t_age = age), r, all_ages(r), power = 1)),
    # values flagged by the outlier screen removed
    without_outliers = map(result, \(r) refit_centiles(filter(r$data, !screened_outlier), r, all_ages(r))),
    # the model AIC, GAIC(3) (as WHO) or the cross-validation's best penalty would have chosen
    aic_choice     = map(result, \(r) alternative_centiles(r, "aic")),
    gaic3_choice   = map(result, \(r) alternative_centiles(r, "gaic3")),
    cv_best_choice = map(result, \(r) alternative_centiles(r, "cv_best")))

sensitivity <- sensitivity_runs |>
  select(figure, construct, test_type, gender, one_per_athlete, untransformed_age, without_outliers, aic_choice, gaic3_choice, cv_best_choice) |>
  pivot_longer(c(one_per_athlete, untransformed_age, without_outliers, aic_choice, gaic3_choice, cv_best_choice), names_to = "analysis", values_to = "cent") |>
  filter(!map_lgl(cent, is.null)) |>
  unnest(cent) |>
  pivot_longer(all_of(centile_labels), names_to = "centile", values_to = "alternative") |>
  left_join(pivot_longer(reference_centiles, all_of(centile_labels), names_to = "centile", values_to = "main"),
            by = c("figure", "construct", "test_type", "gender", "age", "centile")) |>
  mutate(pct_difference = 100 * (alternative - main) / main)
write_csv(sensitivity, file.path(out$sensitivity, "sensitivity_centiles.csv"))
sensitivity_summary <- summarise(sensitivity, median_abs_pct_diff = median(abs(pct_difference), na.rm = TRUE),
                                 max_abs_pct_diff = max(abs(pct_difference), na.rm = TRUE), .by = c(figure, construct, gender, analysis))
write_csv(sensitivity_summary, file.path(out$sensitivity, "sensitivity_summary.csv"))
write_csv(sensitivity_summary, file.path(out$tables_supp, "Table_S6_sensitivity_summary.csv"))   # Supplementary Table S6

# Values flagged by the outlier screen in the main models (reported, not deleted),
# with their model residual, for checking against the VALD records
outliers <- main_ok |>
  mutate(o = map(result, \(r) mutate(r$data, z = resid(r$fit$model)) |>
                   filter(screened_outlier) |>
                   select(profile_id, sport, age, y, z, screened_outlier))) |>
  select(construct, gender, o) |>
  unnest(o)
write_csv(outliers, file.path(out$diagnostics, "flagged_outliers.csv"))

# <<< analysis.R lines 1308-1536 <<<
