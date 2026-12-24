# =============================================================================
# R/04_fit_gamlss_models.R -- Stage 5: GAMLSS centile models
# -----------------------------------------------------------------------------
# Source: R_pipeline/analysis.R section 5 (lines 809-1306), logic unchanged:
#   * seven families (NO, GA, LOGNO, WEI, BCCG, BCT, BCPE); age entered as
#     age^0.5 (t_age);
#   * mu and sigma as penalised B-splines (pb, `selected_knots` intervals,
#     smoothness by local GAIC with penalty log n);
#   * nu with 1-5 df (constant, linear, spline), tau constant (WHO, 2009);
#   * family and nu df chosen by SBC (GAIC, k = log n);
#   * 5a: athlete-level 5-fold CV x 3 repeats choosing the basis (1-SE rule)
#     and comparing eleven penalties; CV-best penalty kept for sensitivity;
#   * 5b/5c: eight headline models and their 1,000-resample athlete bootstrap;
#   * 5d: full catalogue.
# Checkpoints: outputs/models/{run_settings,cross_validation_scores,
# main_models,catalogue}.rds; resume with --resume=true.
# =============================================================================

# >>> analysis.R lines 809-1306 (verbatim) >>>
# ---- 5. Fit centile models (GAMLSS) -------------------------------------------------
# For every variable: fit seven families, with median and spread as penalised
# splines of age^0.5 whose smoothness is chosen by the same criterion as the
# model itself, and skewness / tails as set out below; select the model with the lowest GAIC(k), where k = 4
# is the penalty whose selected models best predicted held-out athletes (section
# 6g). The conventional penalties, SBC (k = log n, as SLOfit; Blagus et al.,
# 2023) and GAIC(3) (as WHO, 2009), are sensitivity analyses: in cross-validation
# SBC under-fitted male single-leg peak power and GAIC(3) over-fitted female CMJ.

# Parameters used by each family
family_parameters <- list(NO = c("mu", "sigma"), GA = c("mu", "sigma"), LOGNO = c("mu", "sigma"),
                          WEI = c("mu", "sigma"), BCCG = c("mu", "sigma", "nu"),
                          BCT = c("mu", "sigma", "nu", "tau"), BCPE = c("mu", "sigma", "nu", "tau"))

# gamlss refuses tables with any missing value, so give it only the model columns
# (a test with missing body mass must not be dropped from a jump-height model)
model_columns <- function(d) select(d, any_of(c("y", "t_age")))

# Shape parameters follow the WHO growth standards (WHO, 2009, pp. 31-32): the
# tail parameter (tau) is not modelled against age, and the degrees of freedom
# for skewness (nu) are chosen from a fixed grid by an information criterion
# (WHO: GAIC(3), df 1-5; here the same GAIC(k) as for the family). Automatic smoothing of nu is not used: with
# few observations at the ends of the age range it bent the female curves.
nu_df_grid <- 1:5   # total df for nu: 1 = constant, 2 = linear, 3-5 = spline

nu_formula <- function(nu_df) {
  if (nu_df == 1) {
    ~ 1
  } else if (nu_df == 2) {
    ~ t_age
  } else {
    as.formula(paste0("~ pb(t_age, df = ", nu_df - 2, ")"))     # pb df counts beyond the linear part
  }
}

# Fit one family; returns NULL if it fails or does not converge.
# The spline term for the median and spread: `knots` intervals. Smoothness is
# selected by local GAIC with the selection penalty, unless `lambda` is given, in
# which case that smoothing is held fixed (used when refitting an already chosen
# model to resampled or altered data; see refit_main).
smooth_term <- function(n, knots, lambda = NULL) {
  if (is.null(lambda) || !is.finite(lambda)) {
    sprintf("pb(t_age, control = pb.control(inter = %d, method = 'GAIC', k = %.6f))",
            knots, penalty_value(selection_k, n))
  } else {
    sprintf("pb(t_age, lambda = %.8g, control = pb.control(inter = %d))", lambda, knots)
  }
}

# The smoothing actually used by a fitted model, so a refit can reproduce it
fitted_lambdas <- function(m) {
  one <- function(part) tryCatch(m[[part]][[1]]$lambda, error = \(e) NULL)
  list(mu = one("mu.coefSmo"), sigma = one("sigma.coefSmo"))
}

# Iterations: the package default while searching candidates (a candidate that
# needs more rarely converges at all, and waiting for it made the catalogue
# several times slower); ten times that when refitting a model already known to
# fit the full data, where converged fits stop early and only the slow ones use
# the allowance (female SLDJ bootstrap: 6/20 converged at 20 cycles, 20/20 at 200).
search_cycles   <- eval(formals(gamlss.control)$n.cyc)
refit_cycles  <- 10 * search_cycles

fit_family <- function(d, family, nu_df = 1, knots = selected_knots, lambdas = NULL, n_cyc = search_cycles) {
  # The smoothness of the median and spread curves is selected by the same
  # criterion as the family and nu df (local GAIC, penalty log n = SBC), as WHO
  # (2009) chose their degrees of freedom by information criterion. pb()'s
  # default (maximum likelihood) is not used: for a small sample it ran away
  # (female drop-jump RSI: effective df ~ 1e265, a degenerate fit).
  args <- list(formula = as.formula(paste("y ~", smooth_term(nrow(d), knots, lambdas$mu))),
               sigma.formula = as.formula(paste("~", smooth_term(nrow(d), knots, lambdas$sigma))),
               family = family, data = model_columns(d),
               # gamlss's default number of iterations: fits that need more rarely
               # converge at all, and raising it made the catalogue several times
               # slower for almost no change in what converged
               control = gamlss.control(n.cyc = n_cyc, trace = FALSE))
  if ("nu"  %in% family_parameters[[family]]) args$nu.formula  <- nu_formula(nu_df)
  if ("tau" %in% family_parameters[[family]]) args$tau.formula <- ~ 1
  m <- tryCatch(suppressWarnings(do.call(gamlss, args)), error = \(e) NULL)
  if (is.null(m) || !isTRUE(m$converged)) return(NULL)
  # A fit whose quantile residuals are not all finite has given some observation
  # essentially zero probability: the centiles it implies are meaningless, so it
  # is discarded like any other fit that failed (one BCPE fit reached 188 of 191
  # infinite residuals and stopped the whole catalogue).
  if (!all(is.finite(tryCatch(resid(m), error = \(e) Inf)))) return(NULL)
  m
}

# Every candidate model: each family, and for families with nu each nu df
# (two-parameter families have no nu: nu_df is NA)
# Every candidate: each family, and for families with a skewness parameter each
# nu df. The smoothness of the median and spread is selected once per variable,
# from the normal model, and then held fixed while families and nu df are
# compared -- the order WHO (2009) used, where the degrees of freedom for the
# median and spread were fixed before the skewness parameter was chosen. It also
# keeps the catalogue tractable: a search costs seconds, a fixed-smoothing fit
# costs a fraction of one.
fit_candidates <- function(d, knots = selected_knots) {
  # the search runs once per variable, so it is given the longer iteration
  # allowance; if no simple family will carry it, each candidate searches for
  # its own smoothing, as before (slower, but nothing is lost)
  base <- NULL
  for (f in c("NO", "LOGNO", "GA")) {
    base <- fit_family(d, f, knots = knots, n_cyc = refit_cycles)
    if (!is.null(base)) break
  }
  lambdas <- if (is.null(base)) NULL else fitted_lambdas(base)
  bind_rows(tibble(family = names(families)[!names(families) %in% c("BCCG", "BCT", "BCPE")], nu_df = NA_integer_),
            expand_grid(family = c("BCCG", "BCT", "BCPE"), nu_df = nu_df_grid)) |>
    mutate(model = map2(family, nu_df, \(f, k) fit_family(d, families[[f]], nu_df = coalesce(k, 1L),
                                                          knots = knots, lambdas = lambdas))) |>
    filter(!map_lgl(model, is.null)) |>
    mutate(deviance = map_dbl(model, "G.deviance"), df = map_dbl(model, "df.fit"))
}

# Cross-validation scores only held-out tests inside the training athletes' age
# range: centiles are never reported outside the observed ages, so predictions
# beyond them are not part of what is being validated
in_training_range <- function(test, train) filter(test, age >= min(train$age), age <= max(train$age))

# GAIC with penalty k ("log n" = SBC)
penalty_value <- function(k, n) if (identical(k, "log n")) log(n) else k

# The candidate with the lowest GAIC(k)
choose_model <- function(candidates, k, n) {
  best <- which.min(candidates$deviance + penalty_value(k, n) * candidates$df)
  list(model = candidates$model[[best]], family = candidates$family[[best]], nu_df = candidates$nu_df[[best]],
       shape = shape_label(candidates$nu_df[[best]]))
}

# Readable label for the chosen nu df
shape_label <- function(nu_df) {
  case_when(is.na(nu_df) ~ "none", nu_df == 1 ~ "constant", nu_df == 2 ~ "linear",
            TRUE ~ paste0("spline, ", nu_df, " df"))
}

# Refit a main model on other data (bootstrap, cross-validation, sensitivity):
# the family, nu df AND the smoothing of the chosen model are all held fixed, so
# what varies is the data alone. Re-selecting the smoothing for every resample
# both inflates the variability and fails to converge on most resamples
# (3 of 10 for female CMJ, against 10 of 10 when it is held fixed).
refit_main <- function(d, r) {
  fit_family(d, families[[r$fit$family]], nu_df = coalesce(r$fit$nu_df, 1L),
             lambdas = fitted_lambdas(r$fit$model), n_cyc = refit_cycles)
}

# Distribution parameters at chosen ages, read from the fitted model itself:
# each fitted parameter curve is interpolated between the observed ages. This
# avoids predict()'s silent refit (which can differ from the fitted model);
# outside the observed range the end values are held (used only for held-out
# athletes in cross-validation; reported centiles never leave the data range).
predict_parameters <- function(m, d, ages, power = age_power) {
  map(set_names(m$parameters), \(p)
    approx(d$t_age, fitted(m, p), xout = ages^power, rule = 2, ties = mean)$y)
}
centiles_at <- function(m, d, ages, levels = centile_levels, power = age_power) {
  pars <- predict_parameters(m, d, ages, power)
  map(levels, \(p) do.call(get(paste0("q", m$family[1])), c(list(p = p), pars))) |>
    set_names(centile_labels[match(levels, centile_levels)]) |>
    as_tibble() |>
    mutate(age = ages, .before = 1)
}

# Fit all candidates and keep the one with the lowest GAIC(selection_k); also
# record the choices of the sensitivity penalties (SBC, GAIC(3))
fit_all_families <- function(d) {
  candidates <- fit_candidates(d)
  if (nrow(candidates) == 0) return(list(model = NULL))
  n <- nrow(d)
  main <- choose_model(candidates, selection_k, n)
  c(main,
    list(alternatives = map(sensitivity_k, \(k) choose_model(candidates, k, n)),
         comparison = candidates |>
           transmute(family, nu_df, shape = shape_label(nu_df), deviance, df,
                     gaic_selection = deviance + penalty_value(selection_k, n) * df, sbc = deviance + log(n) * df,
                     gaic3 = deviance + 3 * df)))
}

# Q statistics (Royston & Wright, 2000): tests of mean, variance, skewness and
# kurtosis of the residuals within age groups; returns the four p-values
q_statistics <- function(m, age) {
  q <- tryCatch(Q.stats(m, xvar = age, plot = FALSE), error = \(e) NULL)   # gamlss default age groups
  if (is.null(q)) return(c(q1 = NA, q2 = NA, q3 = NA, q4 = NA))
  set_names(q[nrow(q), 1:4], c("q1", "q2", "q3", "q4"))
}

# Repeated tests of the same athlete are correlated, so n overstates the
# information. Intraclass correlation of the residuals by athlete (one-way ANOVA
# estimator, truncated at 0) and the Kish (1965) design effect 1 + (m - 1) ICC,
# m = mean tests per athlete.
icc_by_athlete <- function(z, id) {
  if (n_distinct(id) < 2 || n_distinct(id) == length(z)) return(0)
  a  <- anova(lm(z ~ factor(id)))
  m0 <- (length(z) - sum(table(id)^2) / length(z)) / (n_distinct(id) - 1)   # mean group size, unbalanced
  max(0, (a$`Mean Sq`[1] - a$`Mean Sq`[2]) / (a$`Mean Sq`[1] + (m0 - 1) * a$`Mean Sq`[2]))
}
design_effect <- function(z, id) 1 + (length(z) / n_distinct(id) - 1) * icc_by_athlete(z, id)

# All diagnostics for one fitted model. Calibration is judged by two tests at
# `alpha`: the Q statistics (Royston & Wright, 2000; as WHO, 2009) and a Pearson
# chi-square test of the counts in the eight bands between the seven centiles,
# divided by the design effect (Rao & Scott, 1981). Each centile's coverage is
# also shown against its 95% binomial interval for the effective sample size.
# Residual moments are reported descriptively (no pass bands).
diagnose <- function(m, d) {
  z     <- resid(m)                                    # normalised quantile residuals
  deff  <- design_effect(z, d$profile_id)
  n_eff <- length(z) / deff
  emp   <- map_dbl(centile_levels, \(p) mean(z <= qnorm(p)))
  q     <- q_statistics(m, d$age)
  # the same Q p-values if each Q statistic is divided by the design effect
  # (reported only: the correction is an analogy with Rao & Scott, not a
  # published version of the Q statistics, so the pass rule uses the standard,
  # stricter values)
  q_adj <- set_names(pchisq(qchisq(1 - q, df = 1) / deff, df = 1, lower.tail = FALSE), names(q))
  band_observed <- as.numeric(table(cut(z, c(-Inf, qnorm(centile_levels), Inf))))
  band_expected <- length(z) * diff(c(0, centile_levels, 1))
  band_chisq    <- sum((band_observed - band_expected)^2 / band_expected) / deff
  band_p        <- pchisq(band_chisq, df = length(band_expected) - 1, lower.tail = FALSE)
  coverage <- tibble(centile = centile_labels, nominal = 100 * centile_levels, empirical = 100 * emp,
                     lower_95 = 100 * qbinom(0.025, round(n_eff), centile_levels) / round(n_eff),
                     upper_95 = 100 * qbinom(0.975, round(n_eff), centile_levels) / round(n_eff))
  tibble(n_tests = nrow(d), n_athletes = n_distinct(d$profile_id),
         min_age = min(d$age), max_age = max(d$age), df = m$df.fit,
         gaic_selection = GAIC(m, k = penalty_value(selection_k, nrow(d))), sbc = GAIC(m, k = log(nrow(d))), gaic3 = GAIC(m, k = 3),
         mean_z = mean(z), sd_z = sd(z),
         skew_z = mean((z - mean(z))^3) / sd(z)^3, kurt_z = mean((z - mean(z))^4) / sd(z)^4,
         icc_athlete = icc_by_athlete(z, d$profile_id), design_effect = deff, n_effective = n_eff,
         q1_p = q[["q1"]], q2_p = q[["q2"]], q3_p = q[["q3"]], q4_p = q[["q4"]],
         q1_p_adjusted = q_adj[["q1"]], q2_p_adjusted = q_adj[["q2"]],
         q3_p_adjusted = q_adj[["q3"]], q4_p_adjusted = q_adj[["q4"]],
         coverage_chisq_p = band_p,
         centiles_within_interval = sum(coverage$empirical >= coverage$lower_95 & coverage$empirical <= coverage$upper_95),
         n_screened_outliers = sum(d$screened_outlier %||% FALSE),
         # a Q statistic gamlss could not compute (NA) is not counted as a failure
         pass_q = if (all(is.na(q))) NA else all(q[!is.na(q)] > alpha),
         pass_coverage = band_p > alpha,
         coverage = list(coverage))
}

# One complete model: fit, diagnose, centile grid over the observed ages
# (with the number of tests within +/- 1 year, for information)
# A penalised B-spline with `selected_knots` intervals needs knots + degree
# coefficients for each smoothed parameter (median and spread). With fewer
# observations than that the basis is rank-deficient and no model of this form
# exists, so the variable is not attempted.
basis_coefficients <- function(knots = selected_knots, degree = eval(formals(pb.control)$degree)) knots + degree
minimum_observations <- function() 2 * basis_coefficients()

run_model <- function(tt, g, v) {
  d   <- model_data(tt, g, v)
  if (nrow(d) < minimum_observations()) return(NULL)
  d   <- d |> mutate(screened_outlier = screen_outliers(pick(everything())))
  fit <- fit_all_families(d)
  if (is.null(fit$model)) return(NULL)
  ages <- age_grid(d$age)
  list(test_type = tt, gender = g, variable = v, data = d, fit = fit,
       diagnostics = diagnose(fit$model, d),
       centiles = centiles_at(fit$model, d, ages))
}

# 5a. Choose the spline basis and compare selection penalties. Athlete-level
#     5-fold cross-validation, repeated,
#     on the data of the eight main models: every candidate model is fitted on
#     the training athletes, each k selects one candidate, and that candidate
#     is scored by its predictive deviance (-2 log-likelihood) for the held-out
#     athletes' tests inside the training age range. Each selected model is
#     scored by its quantile (pinball) loss at the seven reported centiles,
#     divided by the loss of the training centiles without age, so models on
#     different scales are comparable. k is chosen by the one-standard-error rule
#     (Breiman et al., 1984; Hastie et al., 2009, section 7.10): the largest
#     penalty (simplest models) whose mean loss is within one SE of the lowest.
#     SBC is placed in that order at its mean penalty, log n.
# Quantile (pinball) loss of a set of fitted centiles against the held-out
# values: the proper scoring rule for quantile estimates (Koenker & Bassett,
# 1978). Averaged over the seven reported centiles, it measures exactly what the
# paper publishes, and unlike the log score it cannot become infinite.
pinball_loss <- function(y, centiles) {
  map2_dbl(centile_levels, as.list(centiles), \(tau, q) mean((tau - (y < q)) * (y - q))) |> mean()
}

score_candidates <- function(train, test, knots = selected_knots) {
  # reference: the training centiles ignoring age; makes models on different
  # scales (cm, N, W/kg) comparable as a ratio
  reference <- pinball_loss(test$y, quantile(train$y, centile_levels))
  fit_candidates(train, knots) |>
    mutate(scores = map2(model, family, \(m, f) {
      pars <- predict_parameters(m, train, test$age)
      q    <- map(centile_levels, \(p) do.call(get(paste0("q", families[[f]])), c(list(p = p), pars)))
      ld   <- do.call(get(paste0("d", families[[f]])), c(list(x = test$y), pars, list(log = TRUE)))
      worst <- which.min(ld)                               # the held-out test predicted worst
      tibble(pinball = pinball_loss(test$y, q), pinball_reference = reference,
             pinball_ratio = pinball / reference,
             test_deviance = -2 * sum(ld), zero_density = !is.finite(ld[worst]),
             worst_log_density = ld[worst], worst_age = test$age[worst],
             worst_y = test$y[worst], worst_athlete = test$profile_id[worst])
    }), n_train = nrow(train), n_test = nrow(test)) |>
    select(-model) |>
    unnest(scores)
}

settings_file <- file.path(out$models, "run_settings.rds")
resume_cv     <- resume_from_saved && file.exists(settings_file)

main_data <- main_models |> mutate(data = pmap(list(test_type, gender, variable), model_data))

if (resume_cv) {
  saved <- readRDS(settings_file)
  selected_knots <- saved$selected_knots
  if (!is.null(saved$cv_best_k) && !is.na(saved$cv_best_k)) sensitivity_k$cv_best <- saved$cv_best_k
  message("Reusing the saved cross-validation: ", selected_knots, " knots (delete outputs/models/ to redo it)")
} else {

# Every candidate model, for every number of knots, on every training fold
plan(sequential)   # see the note on parallel workers in section 0
log_msg("Cross-validation: ", nrow(main_data), " main models x ", length(knot_candidates), " bases (",
        paste(knot_candidates, collapse = ", "), ") x ", n_k_repeats, " repeats x ", n_folds, " folds")
cv_grid <- expand_grid(main_data, knots = knot_candidates)
cv_scores <- cv_grid |>
  mutate(cv = future_map2(seq_len(nrow(cv_grid)), knots, \(j, knots) {
    d0 <- cv_grid$data[[j]]
    log_msg(sprintf("  CV %d/%d: %s, %s, %d intervals", j, nrow(cv_grid), cv_grid$construct[j], cv_grid$gender[j], knots))
    map(seq_len(n_k_repeats), \(rep) {
      athletes <- unique(d0$profile_id)
      # Folds are assigned to athletes, not tests, so that all tests of one athlete
      # stay in the same fold; otherwise repeated tests of the same athlete would
      # appear in both training and held-out data and make CV scores optimistic.
      fold_of  <- set_names(sample(rep_len(seq_len(n_folds), length(athletes))), athletes)
      d <- mutate(d0, fold = fold_of[profile_id])
      map(seq_len(n_folds), \(f) {
        train <- filter(d, fold != f)
        mutate(score_candidates(train, in_training_range(filter(d, fold == f), train), knots), rep = rep, fold = f)
      }) |> list_rbind()
    }) |> list_rbind()
  }, .options = furrr_options(seed = TRUE, packages = c("gamlss", "tidyverse")), .progress = TRUE)) |>
  select(construct, gender, knots, cv) |>
  unnest(cv)
plan(sequential)
saveRDS(cv_scores, file.path(out$models, "cross_validation_scores.rds"))

# Held-out quantile loss of the model a given penalty selects, pooled over folds
# (total loss / total reference loss; a mean of ratios would let one bad fold dominate)
selected_loss <- function(scores, k, group) {
  scores |>
    mutate(gaic = deviance + penalty_value(k, n_train) * df) |>
    slice_min(gaic, n = 1, with_ties = FALSE, by = all_of(c(group, "construct", "gender", "rep", "fold"))) |>
    summarise(pinball_ratio = sum(pinball * n_test) / sum(pinball_reference * n_test),
              zero_density_folds = sum(zero_density), .by = all_of(c(group, "construct", "gender", "rep")))
}
# 1-SE rule over a set of options: the simplest (last in `order`) whose mean loss
# is within one standard error of the lowest (Breiman et al., 1984; Hastie et al., 2009)
summarise_options <- function(per_model, option) {
  per_model |>
    summarise(total = mean(pinball_ratio), zero_density = sum(zero_density_folds), models = n(),
              .by = all_of(c(option, "rep"))) |>
    summarise(mean_loss = mean(total), se_loss = coalesce(sd(total) / sqrt(n()), 0),
              zero_density_folds = sum(zero_density), models = first(models), .by = all_of(option)) |>
    mutate(within_1se = mean_loss <= min(mean_loss) + se_loss[which.min(mean_loss)])
}

# 5a(i). Number of knots, with the selection penalty held at SBC: fewest knots
#        (smoothest basis) whose loss is within one SE of the best
knot_by_model <- selected_loss(cv_scores, selection_k, "knots")
knot_totals   <- summarise_options(knot_by_model, "knots") |> arrange(knots)
selected_knots <- min(knot_totals$knots[knot_totals$within_1se])
message("Knots chosen by cross-validation: ", selected_knots, " (of ", paste(knot_candidates, collapse = ", "), ")")
# the settings this run chose, so a single model can be refitted later
# (swap_model.R) without repeating the cross-validation

print(knot_totals)
write_csv(knot_totals, file.path(out$tables_supp, "Table_S11c_knots_cross_validation.csv"))

# 5a(ii). The penalty comparison, at the chosen number of knots
k_scores   <- filter(cv_scores, knots == selected_knots)
k_selected <- imap(k_candidates, \(k, label) selected_loss(k_scores, k, character(0)) |> mutate(k = label)) |>
  list_rbind()
k_comparison <- k_selected |>
  summarise(pinball_ratio = mean(pinball_ratio), sd_over_repeats = sd(pinball_ratio),
            zero_density_folds = sum(zero_density_folds), .by = c(construct, gender, k)) |>
  mutate(excess_over_best = pinball_ratio - min(pinball_ratio), .by = c(construct, gender))
k_totals <- summarise_options(k_selected, "k") |>
  mutate(penalty = map_dbl(k, \(label) penalty_value(k_candidates[[label]], mean(k_scores$n_train)))) |>
  arrange(penalty)
# The penalty used is SBC (set above); the cross-validation reports how the
# alternatives compare, and its best penalty becomes a sensitivity analysis.
cv_best_k <- k_totals |> slice_min(mean_loss, n = 1, with_ties = FALSE) |> pull(k)
sensitivity_k$cv_best <- k_candidates[[cv_best_k]]
saveRDS(list(selected_knots = selected_knots, selection_k = selection_k, age_power = age_power,
             centile_levels = centile_levels, n_bootstrap = n_bootstrap, seed = 20260922,
             cv_best_k = sensitivity_k$cv_best), settings_file)
message("Selection penalty: SBC (log n). Lowest cross-validated loss: k = ", cv_best_k,
        " (", round(100 * (max(k_totals$mean_loss) / min(k_totals$mean_loss) - 1), 1),
        "% spread across all penalties tried)")
print(k_totals)
write_csv(k_comparison, file.path(out$tables_supp, "Table_S11a_penalty_cross_validation_by_model.csv"))
write_csv(k_totals, file.path(out$tables_supp, "Table_S11b_penalty_cross_validation_totals.csv"))
# Table S11: the experiment behind k, as printed: one row per model, one column
# per k, giving held-out deviance above the best k ("failed" = that k selected a
# model giving a held-out test zero probability)
k_table <- k_comparison |>
  mutate(value = format(round(excess_over_best, 3), trim = TRUE),
         model = paste0(construct, ", ", tolower(gender)), k = factor(k, names(k_candidates))) |>
  select(model, k, value) |>
  pivot_wider(names_from = k, values_from = value) |>
  bind_rows(k_totals |> transmute(model = "Mean over models", k = factor(k, names(k_candidates)),
                                  value = format(round(mean_loss - min(mean_loss), 3), trim = TRUE)) |>
              pivot_wider(names_from = k, values_from = value),
            k_totals |> transmute(model = "Folds with a zero-probability prediction", k = factor(k, names(k_candidates)),
                                  value = as.character(zero_density_folds)) |>
              pivot_wider(names_from = k, values_from = value))
write_csv(k_table, file.path(out$tables_supp, "Table_S11_penalty_cross_validation.csv"))
}   # end of the cross-validation block



# 5b. The eight main-figure models (kept in full for sections 6-8)
models_file      <- file.path(out$models, "main_models.rds")
precision_file   <- file.path(out$tables_supp, "Table_S8_bootstrap_precision.csv")
resume_main      <- resume_from_saved && file.exists(models_file) && file.exists(precision_file)

if (resume_main) {
  main_fits <- readRDS(models_file)
  bootstrap_precision <- read_csv(precision_file, show_col_types = FALSE)
  message("Reusing the saved main models and their bootstrap (", n_distinct(main_fits$model_id), " models)")
} else {
log_msg("Fitting the ", nrow(main_models), " headline models")
main_fits <- main_models |>
  mutate(result = pmap(list(test_type, gender, variable), run_model, .progress = TRUE)) |>
  filter(!map_lgl(result, is.null))

# 5c. Measured precision of every centile: athlete-level bootstrap. Resample
#     athletes with replacement (keeping all their tests), refit the chosen
#     family, and recompute the centiles on the same age grid.
plan(sequential)   # see the note on parallel workers in section 0
bootstrap <- main_fits |>
  mutate(boot = map(result, \(r) {
    athletes <- unique(r$data$profile_id)
    log_msg("  bootstrap (", n_bootstrap, " resamples): ", r$test_type, ", ", r$gender, ", ", r$variable)
    future_map(seq_len(n_bootstrap), \(b) {
      # Cluster bootstrap: athletes (not single tests) are resampled, so the
      # dependence between repeated tests of the same athlete is kept.
      pick <- tibble(profile_id = sample(athletes, replace = TRUE))
      d_b  <- inner_join(pick, r$data, by = "profile_id", relationship = "many-to-many")
      m <- refit_main(d_b, r)
      # only ages inside this resample's age range: a resample without athletes
      # at some age says nothing about the centiles there (no held end values)
      ages <- r$centiles$age[r$centiles$age >= min(d_b$age) & r$centiles$age <= max(d_b$age)]
      if (is.null(m) || !length(ages)) NULL else mutate(centiles_at(m, d_b, ages), replicate = b)
    }, .options = furrr_options(seed = TRUE, packages = c("gamlss", "tidyverse"))) |>
      list_rbind()
  }))
plan(sequential)

# Put each bootstrap centile on the main model's z-score scale; the SD of those
# z-scores across resamples is the centile's standard error in z units (SE_z)
bootstrap_precision <- bootstrap |>
  mutate(precision = map2(result, boot, \(r, boot) {
    main_pars <- as_tibble(predict_parameters(r$fit$model, r$data, r$centiles$age)) |>
      mutate(age = r$centiles$age)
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
  mutate(half_width_95 = (upper_95 - lower_95) / 2,        # precision in the metric's own units
         meets_target = se_z <= target_se_z)
write_csv(bootstrap_precision, file.path(out$tables_supp, "Table_S8_bootstrap_precision.csv"))

# Ages that meet the precision benchmark (both P3 and P97); all other ages are
# still reported, flagged as "lower precision"
main_fits <- main_fits |>
  mutate(precise_ages = map2(figure, gender, \(fig, g) {
    bootstrap_precision |>
      filter(figure == fig, gender == g, centile %in% c("P3", "P97")) |>
      summarise(ok = all(meets_target), .by = age) |>
      filter(ok) |>
      pull(age)
  }))
saveRDS(main_fits, models_file)
}   # end of the main-model block
main_ok <- main_fits
message("Ages meeting the precision benchmark (P3 and P97 SE_z <= ", round(target_se_z, 3), "):")
print(main_fits |> transmute(construct, gender, observed = map_chr(result, \(r) paste(range(r$centiles$age), collapse = "-")),
                             n_ages_meeting = lengths(precise_ages),
                             from = map_dbl(precise_ages, \(a) if (length(a)) min(a) else NA),
                             to   = map_dbl(precise_ages, \(a) if (length(a)) max(a) else NA)))


# 5d. The full catalogue (summaries only), on several cores
if (run_catalogue) {
  plan(sequential)   # see the note on parallel workers in section 0
  log_msg("Catalogue: fitting ", nrow(retained_variables), " candidate variables")
  catalogue <- retained_variables |>
    mutate(result = future_pmap(list(test_type, gender, variable), \(tt, g, v) {
      # one variable must never stop the catalogue; failures are counted below
      r <- tryCatch(run_model(tt, g, v), error = \(e) NULL)
      if (is.null(r)) return(NULL)
      list(family = r$fit$family, family_aic = r$fit$alternatives$aic$family,
           family_gaic3 = r$fit$alternatives$gaic3$family, comparison = r$fit$comparison,
           diagnostics = r$diagnostics, centiles = r$centiles)       # drop model objects (memory)
    }, .options = furrr_options(seed = TRUE, packages = c("gamlss", "tidyverse")), .progress = TRUE))
  plan(sequential)
  saveRDS(catalogue, file.path(out$models, "catalogue.rds"))
}

# <<< analysis.R lines 809-1306 <<<
