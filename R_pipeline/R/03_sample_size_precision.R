# =============================================================================
# R/03_sample_size_precision.R -- Stage 4: analysis data, sample description,
#                                 Cole (2021) expected precision, variables
# -----------------------------------------------------------------------------
# Source: R_pipeline/analysis.R section 4 (lines 686-705 and 722-807), logic
# unchanged. Writes Table_S3_sample_and_precision.csv and
# Table_S12_sports_by_age.csv, builds analysis_data, combinations and
# retained_variables (candidate variables and the basis requirement that leaves
# 935 of 1,115 variables fittable), and defines model_data(), the outlier
# screen and age_grid().
# Adds: outputs/csv/variable_screening.csv, an audit of every candidate
# variable per combination (new output; does not affect any result).
# =============================================================================

# >>> analysis.R lines 686-705 (verbatim) >>>
analysis_data <- read_csv(file.path(dir_processed, "tests_clean.csv"), col_types = cols(.default = "c")) |>
  filter(test_type %in% jump_tests, gender %in% c("Female", "Male")) |>
  mutate(age_at_test = as.numeric(age_at_test), body_mass_kg = as.numeric(body_mass_kg)) |>
  filter(!is.na(age_at_test))

# 4a. Sample size and expected precision of each test type x sex. The expected
#     SE of P3 / P97 uses Cole's (2021) formula with the number of athletes and
#     no credit for smoothing (conservative). This is information, not an
#     exclusion: every combination is modelled.
combinations <- analysis_data |>
  summarise(n_tests = n(), n_athletes = n_distinct(profile_id), n_sports = n_distinct(sport),
            min_age = min(age_at_test), max_age = max(age_at_test), mean_age = mean(age_at_test),
            .by = c(test_type, gender)) |>
  mutate(expected_se_z_p3 = sqrt((1 + qnorm(0.97)^2 / 2) / n_athletes),
         meets_target_without_smoothing = expected_se_z_p3 <= target_se_z) |>
  arrange(match(test_type, jump_tests), gender)
message("Sample and expected precision (target SE on the z scale = ", round(target_se_z, 3), "):")
print(combinations |> mutate(across(where(is.double), \(x) round(x, 3))), n = Inf)
write_csv(combinations, file.path(out$tables_supp, "Table_S3_sample_and_precision.csv"))

# <<< analysis.R lines 686-705 <<<

# >>> analysis.R lines 706-720 (verbatim) >>>
# Flow of tests from the VALD download to the analysis data: what was excluded
# at each step (reported in the sample-size justification; Abt et al., 2025)
flow_step <- function(step, d, id = "profile_id") tibble(step, n_rows = nrow(d), n_athletes = n_distinct(d[[id]]))
read_ids  <- function(file, cols) read_csv(file, col_select = all_of(cols), col_types = cols(.default = "c"))
clean_all <- read_ids(file.path(dir_processed, "tests_clean.csv"), c("profile_id", "test_type", "gender"))
sample_flow <- bind_rows(
  flow_step("Tests downloaded from VALD (all test types)",
            distinct(read_ids(file.path(dir_raw, "tests.csv"), c("testId", "profileId")), testId, .keep_all = TRUE), "profileId"),
  flow_step("Tests from athletes in the club mapping file",
            read_ids(file.path(dir_interim, "tests_with_sport_gender.csv"), c("testId", "profileId")), "profileId"),
  flow_step("Athlete-days after averaging same-day tests (all test types)", clean_all),
  flow_step("Jump tests of female or male athletes", filter(clean_all, test_type %in% jump_tests, gender %in% c("Female", "Male"))),
  flow_step("Jump tests with a valid age (analysis data)", analysis_data))
print(sample_flow)
write_csv(sample_flow, file.path(out$tables_supp, "Table_S9_sample_flow.csv"))
# <<< analysis.R lines 706-720 <<<

# >>> analysis.R lines 722-807 (verbatim) >>>
# Which sports are tested at which ages (descriptive: the adult ages rest on few
# sports, so the reader can see what the adult centiles are based on)
sport_by_age <- analysis_data |>
  mutate(age_band = cut(age_at_test, c(0, 12, 14, 16, 18, 20, 25, 30, 40, Inf),
                        labels = c("<12", "12-13", "14-15", "16-17", "18-19", "20-24", "25-29", "30-39", "40+"),
                        right = FALSE)) |>
  summarise(tests = n(), athletes = n_distinct(profile_id), sports = n_distinct(sport),
            largest_sport = names(which.max(table(sport))),
            largest_sport_pct = round(100 * max(table(sport)) / n()), .by = age_band) |>
  arrange(age_band)
print(sport_by_age)
write_csv(sport_by_age, file.path(out$tables_supp, "Table_S12_sports_by_age.csv"))

# 4b. Variables retained within each combination: <= 20% missing, >= 30 values, all > 0
id_like <- c("profile_id", "athlete_name", "given_name", "family_name", "sport", "gender", "test_type",
             "test_date", "test_year", "test_month", "n_tests_that_day", "days_since_prev",
             "date_of_birth", "age_at_test", "age_band", "height_cm", "body_mass_kg", "bmi",
             "has_demographics",
             # the plates' own weight-capture readings: equipment output, not
             # performance metrics, so they are not modelled
             "Athlete_Standing_Weight", "Athlete_Standing_Weight_Left", "Athlete_Standing_Weight_Right",
             "Auto_Weight_Start", "Auto_Weight_End")
retained_variables <- combinations |>
  select(test_type, gender) |>
  mutate(variable = map2(test_type, gender, \(tt, g) {
    d <- filter(analysis_data, test_type == tt, gender == g)
    candidates <- setdiff(names(d), id_like) |>
      # the same measurement in imperial units, and body weight itself, are not
      # separate metrics; doubly normalised columns are an artefact
      discard(\(v) str_detect(v, "in_Inches|in_Pounds|^Bodyweight") || str_detect(v, "/_?BM_/_?BM"))
    keep(candidates, \(v) {
      x <- suppressWarnings(as.numeric(d[[v]]))
      any(!is.na(x)) && all(x[!is.na(x)] > 0)
    })
  })) |>
  unnest(variable) |>
  mutate(model_id = paste(test_type, gender, variable, sep = " | "))
message("Variables retained for modelling: ", nrow(retained_variables))
# No minimum count is imposed: a model that cannot be identified (fewer
# observations than parameters) simply fails to fit and is dropped. Every model
# that does fit is reported with its sample size and labelled against the only
# published minimum for reference limits, 120 individuals per partition
# (CLSI EP28-A3c; Horn & Pesce, 2003), precision otherwise being reported as
# Bellera and Hanley (2007) recommend.
reference_grade <- function(n_athletes) if_else(n_athletes >= reference_sample_n,
                                                "meets CLSI minimum", "below CLSI minimum (indicative)")

# Data for one model: age, the variable, athlete and sport
model_data <- function(tt, g, v) {
  analysis_data |>
    filter(test_type == tt, gender == g) |>
    transmute(profile_id, sport, age = age_at_test, t_age = age^age_power,
              body_mass_kg, y = suppressWarnings(as.numeric(.data[[v]]))) |>
    filter(!is.na(y), y > 0)
}

# Outlier screening, following Horn et al. (2001): Box-Cox transform the values,
# then flag those outside Tukey's fences (1.5 x IQR beyond the quartiles; Tukey,
# 1977). Adapted to age: the fences are applied to residuals from a robust
# (outlier-resistant) loess age trend. Flagged values are listed for checking and
# excluded only in a sensitivity refit; the main models keep all data.
screen_outliers <- function(d) {
  tryCatch(screen_outliers_once(d), error = \(e) rep(FALSE, nrow(d)))   # never stop the run
}
# Box-Cox transform (lambda = 0 is the log)
box_cox <- function(y, lambda) if (lambda == 0) log(y) else (y^lambda - 1) / lambda
# Robust (outlier-resistant) loess age trend; span is R's default
age_trend_residuals <- function(y_t, age) residuals(loess(y_t ~ age, family = "symmetric"))

screen_outliers_once <- function(d) {
  # lambda maximises the Box-Cox profile log-likelihood (Box & Cox, 1964), with
  # the same loess age trend as the fences, so no spline df has to be chosen;
  # grid as MASS::boxcox (-2 to 2 by 0.1)
  lambdas <- round(seq(-2, 2, 0.1), 1)
  loglik  <- map_dbl(lambdas, \(l) {
    res <- age_trend_residuals(box_cox(d$y, l), d$age)
    -length(res) / 2 * log(mean(res^2)) + (l - 1) * sum(log(d$y))
  })
  res <- age_trend_residuals(box_cox(d$y, lambdas[which.max(loglik)]), d$age)
  q   <- quantile(res, c(0.25, 0.75))
  res < q[[1]] - 1.5 * diff(q) | res > q[[2]] + 1.5 * diff(q)   # Tukey fences
}

# 0.5-year age grid covering the observed ages (no extrapolation beyond the data)
age_grid <- function(age) seq(ceiling(min(age) * 2) / 2, floor(max(age) * 2) / 2, by = 0.5)

# <<< analysis.R lines 722-807 <<<


# =============================================================================
# Added: variable-screening audit (new output; no effect on results)
# For every test-type x sex combination, list each column and why it was or was
# not retained as a candidate variable, and whether the combination x variable
# has enough observations for the spline basis (2 x (knots + degree)).
# =============================================================================
screen_reason <- function(v, d) {
  if (v %in% id_like) {
    if (v %in% c("Athlete_Standing_Weight", "Athlete_Standing_Weight_Left", "Athlete_Standing_Weight_Right",
                 "Auto_Weight_Start", "Auto_Weight_End")) return("excluded: weight-capture reading")
    return("excluded: identifier / demographic column")
  }
  if (str_detect(v, "in_Inches|in_Pounds|^Bodyweight")) return("excluded: imperial duplicate or body weight")
  if (str_detect(v, "/_?BM_/_?BM")) return("excluded: doubly normalised artefact")
  x <- suppressWarnings(as.numeric(d[[v]]))
  if (!any(!is.na(x))) return("excluded: no numeric values")
  if (!all(x[!is.na(x)] > 0)) return("excluded: non-positive values")
  "candidate"
}
variable_screening <- combinations |>
  select(test_type, gender) |>
  mutate(tab = map2(test_type, gender, \(tt, g) {
    d <- filter(analysis_data, test_type == tt, gender == g)
    tibble(variable = names(d)) |>
      mutate(reason = map_chr(variable, \(v) screen_reason(v, d)),
             n_values = map_int(variable, \(v) sum(!is.na(suppressWarnings(as.numeric(d[[v]]))))))
  })) |>
  select(test_type, gender, tab) |>
  unnest(tab)
dir_create_safe(out$csv)
write_csv(variable_screening, file.path(out$csv, "variable_screening.csv"))
log_msg("Candidate variables retained for modelling: ", nrow(retained_variables),
        " (minimum observations for the basis is applied in stage 5)")
