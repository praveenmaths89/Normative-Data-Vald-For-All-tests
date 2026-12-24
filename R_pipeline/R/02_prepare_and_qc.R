# =============================================================================
# R/02_prepare_and_qc.R -- Stages 2-3: merge trials to tests, clean to one row
#                          per athlete x date x test type, sample-flow audit
# -----------------------------------------------------------------------------
# Source: R_pipeline/analysis.R sections 2-3 (lines 256-557) and the sample-flow
# table of section 4a (lines 706-720), logic unchanged.
# Writes data/interim/tests_with_sport_gender.csv, data/processed/tests_clean.csv
# and outputs/tables/supplementary/Table_S9_sample_flow.csv.
# The flow table is written here (not in stage 03) because it needs only the
# cleaned tables; its content is identical.
# =============================================================================

# >>> analysis.R lines 256-557 (verbatim) >>>
# ---- 2. Merge: one row per test ----------------------------------------------
# Average each metric over the trials of a test (separately per limb), keep
# tests from athletes in the club mapping file, and attach sport and gender.

# Test information we keep, in this order
test_columns <- c("testId", "profileId", "tenantId", "testType", "recordedDateUtc",
                  "modifiedDateUtc", "weight", "recordingId", "recordedDateTimezone",
                  "recordedDateOffset", "analysedDateUtc", "analysedDateTimezone",
                  "analysedDateOffset")
tests <- tests_raw |>
  select(any_of(test_columns)) |>
  mutate(testId = str_trim(testId), profileId = str_trim(profileId)) |>
  distinct(testId, .keep_all = TRUE)

# Metric name = VALD result name + limb (e.g. "Peak Power__Trial", "Peak Force__Left")
trial_metrics <- trials_raw |>
  filter(!is.na(resultName), !resultName %in% c("nan", "None")) |>
  mutate(testId = str_trim(testId),
         value  = suppressWarnings(as.numeric(value)),
         limb   = coalesce(limb, trialLimb, "NA"),
         metric = paste0(resultName, "__", limb))

# Mean over the trials of each test, one column per metric (sorted A-Z like pandas)
trial_means <- trial_metrics |>
  group_by(testId, metric) |>
  summarise(value = if (all(is.na(value))) NA_real_ else mean(value, na.rm = TRUE),
            .groups = "drop") |>
  mutate(metric = factor(metric, levels = sort(unique(metric), method = "radix"))) |>
  arrange(metric)

# Club mapping: profile id, name, sport, gender
require_file(mapping_file, "The club mapping file (columns profile_id, name, sport, gender) must be in data/reference/.")
mapping <- read_csv(mapping_file, col_types = cols(.default = "c")) |>
  rename(profileId = 1) |>
  rename_with(tolower, -profileId) |>
  rename(map_name = name) |>
  mutate(profileId = str_trim(profileId)) |>
  distinct(profileId, .keep_all = TRUE)

# Keep only tests whose athlete is in the mapping file
tests_matched <- tests |>
  inner_join(mapping, by = "profileId")
message("tests matched to mapping: ", nrow(tests_matched), " of ", nrow(tests))

# Build one table per test type (so each keeps only its own metrics), then stack.
# Column order follows the original pipeline, which later steps depend on.
id_columns <- c("testId", "profileId", "map_name", "sport", "gender", "testType", "recordedDateUtc")
build_test_type_table <- function(tests_one_type) {
  tests_one_type |>
    left_join(filter(trial_means, testId %in% tests_one_type$testId) |>
                pivot_wider(names_from = metric, values_from = value),
              by = "testId") |>
    select(any_of(id_columns), everything()) |>
    select(any_of(id_columns), where(\(x) any(!is.na(x))))
}
tests_matched <- tests_matched |>
  mutate(type_key = coalesce(testType, "nan"))            # a missing test type is grouped as "nan"
type_order <- sort(unique(tests_matched$type_key), method = "radix")   # plain A-Z, as pandas
merged <- type_order |>
  map(\(type) build_test_type_table(select(filter(tests_matched, type_key == type), -type_key))) |>
  bind_rows()

# The old pipeline stored column names with spaces and brackets replaced by "_"
names(merged) <- str_replace_all(names(merged), "[ ,;{}()\n\t=]", "_")   # (no de-duplication at this stage)
write_csv(merged, file.path(dir_interim, "tests_with_sport_gender.csv"), na = "")


# ---- 3. Clean: one row per athlete x date x test type -------------------------
# Tidy names, add local test date, age, body mass and derived variables, then
# average repeated tests of the same type on the same day.

# 3a. Identity columns -----------------------------------------------------------

# Capitalise names written all in lower or upper case ("JOHN smith" -> "John Smith")
tidy_name <- function(x) {
  x <- as_missing(x)
  map_chr(x, \(s) {
    if (is.na(s)) return(NA_character_)
    words <- str_split_1(s, "\\s+")
    fix   <- str_detect(words, "[[:alpha:]]") & (words == tolower(words) | words == toupper(words))
    words[fix] <- str_to_sentence(words[fix])
    paste(words, collapse = " ")
  })
}

# "Football_Overall Data" -> "Football", then fix known spelling variants
tidy_sport <- function(x) {
  x <- as_missing(x) |>
    str_remove(regex("_Overall.*|_All.*", ignore_case = TRUE)) |>
    str_remove(regex("\\(Overall.*?\\)", ignore_case = TRUE)) |>
    str_replace_all("_", " ") |>
    str_remove(regex("\\s+Overall(\\s+Data)?$|\\s+All Groups.*$", ignore_case = TRUE)) |>
    str_squish()
  if_else(x %in% names(sport_aliases), sport_aliases[x], x)
}

tests_clean <- merged |>
  mutate(across(everything(), as.character)) |>
  rename(test_id = testId, profile_id = profileId, test_datetime = recordedDateUtc,
         test_type = testType, athlete_name = map_name) |>
  mutate(test_id      = as_missing(test_id),
         profile_id   = as_missing(profile_id),
         athlete_name = tidy_name(athlete_name),
         sport        = tidy_sport(sport),
         gender       = case_match(tolower(as_missing(gender)),
                                   c("male", "m") ~ "Male", c("female", "f") ~ "Female"),
         test_type    = as_missing(test_type),
         test_type    = coalesce(unname(test_type_names[toupper(test_type)]), test_type),
         # VALD sends times with and without fractional seconds; ymd_hms reads both
         test_datetime = ymd_hms(test_datetime, tz = "UTC", quiet = TRUE))

# 3b. Local test date (UTC time + VALD offset in minutes) ------------------------
tests_clean <- tests_clean |>
  mutate(offset_min = coalesce(as.numeric(recordedDateOffset), default_offset_min),
         test_date  = as_date(test_datetime + minutes(offset_min)))

# 3c. Date of birth, height and body mass from the VALD profiles -----------------
profiles <- profiles_raw |>
  transmute(profile_id      = str_trim(profileId),
            vald_name       = tidy_name(str_c(coalesce(givenName, ""), " ", coalesce(familyName, ""))),
            given_name      = tidy_name(givenName),
            family_name     = tidy_name(familyName),
            date_of_birth   = ymd_hms(dateOfBirth, tz = "UTC", truncated = 3, quiet = TRUE),
            height_cm       = as.numeric(heightInCm),
            profile_mass_kg = as.numeric(weightInKg)) |>
  distinct(profile_id, .keep_all = TRUE)

tests_clean <- tests_clean |>
  left_join(profiles, by = "profile_id") |>
  mutate(athlete_name = coalesce(athlete_name, vald_name),
         # body mass: test-day weight as recorded by VALD (the mass VALD uses for its
         # own per-kg metrics); VALD stores -1 when none was recorded, and a mass
         # must be positive, so non-positive values are missing -> profile weight
         test_mass_kg = as.numeric(weight),
         body_mass_kg = coalesce(if_else(test_mass_kg > 0, test_mass_kg, NA_real_), profile_mass_kg),
         age_at_test  = age_in_years(test_datetime, date_of_birth))

# Drop bookkeeping columns that are not needed any more
tests_clean <- tests_clean |>
  select(-c(vald_name, test_mass_kg, profile_mass_kg, weight, offset_min),
         -any_of(c("tenantId", "recordingId", "recordedDateTimezone", "recordedDateOffset",
                   "modifiedDateUtc", "analysedDateUtc", "analysedDateTimezone",
                   "analysedDateOffset")))

# 3d. Metric columns: numbers, readable names -------------------------------------
identity_columns <- c("test_id", "profile_id", "athlete_name", "sport", "gender", "test_type",
                      "test_datetime", "test_date", "date_of_birth", "given_name",
                      "family_name", "height_cm", "body_mass_kg", "age_at_test")
metric_columns <- setdiff(names(tests_clean), identity_columns)

# "Peak_Power__Left" -> "Peak_Power Left"; "__Trial" and "__NA" suffixes removed
readable_name <- function(x) {
  x |>
    str_remove_all(fixed("__Trial")) |>
    str_replace_all(c("__Left" = " Left", "__Right" = " Right", "__Asym" = " Asym")) |>
    str_remove_all(fixed("__NA")) |>
    str_replace_all(fixed("__"), " ") |>
    str_replace_all("[^\\w\\s\\-\\+\\./\\(\\)%]", " ") |>
    str_squish()
}

# Rename clashes as "Name 2", "Name 3" (checked one at a time, as the old code did)
make_names_unique <- function(new, taken) {
  reduce(seq_along(new), \(done, i) {
    name <- new[i]; k <- 2
    while (name %in% c(taken, done)) { name <- paste(new[i], k); k <- k + 1 }
    c(done, name)
  }, .init = character(0))
}

tests_clean <- tests_clean |>
  mutate(across(all_of(metric_columns), \(x) suppressWarnings(as.numeric(x)))) |>
  select(all_of(identity_columns), all_of(metric_columns)) |>
  select(all_of(identity_columns), where(\(x) any(!is.na(x))))
metric_columns <- setdiff(names(tests_clean), identity_columns)
names(tests_clean)[match(metric_columns, names(tests_clean))] <-
  make_names_unique(readable_name(metric_columns), identity_columns)

tests_clean <- tests_clean |>
  mutate(across(where(is.numeric), \(x) if_else(is.infinite(x), NA_real_, x))) |>
  distinct(test_id, .keep_all = TRUE)

# 3e. Derived variables -----------------------------------------------------------
# (as in the old pipeline; most of these rules match few or no columns because
#  VALD names contain "_" rather than spaces, but they are kept for fidelity)

# Asymmetry % = 100 x (Left - Right) / mean, where VALD gives no asymmetry column
left_columns <- names(tests_clean)[str_ends(names(tests_clean), " Left")]
asym_new <- left_columns |>
  map(\(left) {
    base  <- str_remove(left, " Left$")
    right <- paste0(base, " Right")
    has_asym <- any(str_starts(tolower(names(tests_clean)), fixed(tolower(base))) &
                      str_detect(tolower(names(tests_clean)), "asym"))
    if (!right %in% names(tests_clean) || has_asym) return(NULL)
    mid <- (tests_clean[[left]] + tests_clean[[right]]) / 2
    tibble("{base} Asym %" := if_else(abs(mid) > 1e-9,
                                      100 * (tests_clean[[left]] - tests_clean[[right]]) / mid,
                                      NA_real_))
  }) |>
  list_cbind()
tests_clean <- add_columns(tests_clean, asym_new)

# Force / power / impulse per kg of body mass, unless already relative
per_kg_columns <- names(tests_clean) |>
  keep(\(col) str_detect(tolower(col), "peak force|mean force|peak power|mean power|impulse") &
               # a column already divided by body mass must not be divided again;
               # by this point names carry underscores ("Concentric_Impulse_/_BM")
               !str_detect(tolower(col), "/\\s*_?\\s*bm") & !str_detect(tolower(col), "n/kg|w/kg|asym|left|right|%") &
               !paste0(col, " / BM") %in% names(tests_clean))
per_kg_new <- per_kg_columns |>
  map(\(col) tibble("{col} / BM" := tests_clean[[col]] / na_if(tests_clean$body_mass_kg, 0))) |>
  list_cbind() |>
  select(where(\(x) any(!is.na(x))))                      # keep only columns with values
tests_clean <- add_columns(tests_clean, per_kg_new)

# Phase ratios, e.g. eccentric : concentric duration
find_column <- function(needle) {
  low <- tolower(names(tests_clean))
  names(tests_clean)[str_detect(low, fixed(needle)) & !str_detect(low, "left|right|asym|/ bm")][1]
}
ratio_pairs <- tribble(
  ~top,                     ~bottom,                     ~name,
  "eccentric duration",     "concentric duration",       "Ecc:Con Duration Ratio",
  "braking phase duration", "propulsive phase duration", "Brake:Prop Duration Ratio",
  "eccentric impulse",      "concentric impulse",        "Ecc:Con Impulse Ratio",
  "braking impulse",        "propulsive impulse",        "Brake:Prop Impulse Ratio",
  "eccentric peak force",   "concentric peak force",     "Ecc:Con Peak Force Ratio",
  "flight time",            "contraction time",          "Flight:Contraction Time Ratio")
ratio_new <- ratio_pairs |>
  mutate(top_col = map_chr(top, find_column), bottom_col = map_chr(bottom, find_column)) |>
  filter(!is.na(top_col), !is.na(bottom_col)) |>
  pmap(\(name, top_col, bottom_col, ...) tibble("{name}" := tests_clean[[top_col]] / na_if(tests_clean[[bottom_col]], 0))) |>
  list_cbind() |>
  select(where(\(x) any(!is.na(x))))                      # keep only columns with values
tests_clean <- add_columns(tests_clean, ratio_new)
# (RSI is supplied by VALD, so the old "derived RSI" rule never applies and is omitted)

derived_columns <- c(names(asym_new), names(per_kg_new), names(ratio_new))
message("derived variables added: ", length(derived_columns))

# 3f. Same athlete, same day, same test type -> one row (mean of that day) --------
first_value <- function(x) first(na.omit(x), default = x[NA_integer_][1])
day_first   <- c("athlete_name", "given_name", "family_name", "sport", "gender",
                 "date_of_birth", "height_cm", "body_mass_kg", "age_at_test")
day_mean    <- names(tests_clean) |>
  keep(\(col) is.numeric(tests_clean[[col]])) |>
  setdiff(day_first)

tests_by_day <- tests_clean |>
  group_by(profile_id, test_type, test_date) |>
  summarise(n_tests_that_day = n(),
            across(all_of(day_first), first_value),
            across(all_of(day_mean), \(x) if (all(is.na(x))) NA_real_ else mean(x, na.rm = TRUE)),
            .groups = "drop")

# Age, BMI, age band and time since the previous session of the same test type
tests_by_day <- tests_by_day |>
  mutate(age_at_test = age_in_years(as_datetime(test_date), date_of_birth),
         age_band    = cut(age_at_test, c(-Inf, 12, 15, 18, 21, 25, Inf), right = FALSE,
                           labels = c("<12", "12-14", "15-17", "18-20", "21-24", "25+")),
         age_band    = coalesce(as.character(age_band), "Unknown"),
         bmi         = round_np(body_mass_kg / (height_cm / 100)^2, 1),
         has_demographics = !is.na(sport) & !is.na(gender),
         test_year   = year(test_date),
         test_month  = month(test_date)) |>
  arrange(profile_id, test_type, test_date) |>
  mutate(days_since_prev = as.numeric(test_date - lag(test_date)), .by = c(profile_id, test_type))

# Round: 1 dp for age / height / BMI, 2 dp for mass and names containing
# "asym" or "ratio", 4 dp otherwise
decimals_for <- function(col) {
  case_when(col %in% c("age_at_test", "height_cm", "bmi") ~ 1,
            col == "body_mass_kg" | str_detect(tolower(col), "asym|ratio") ~ 2,
            .default = 4)
}
round_columns <- names(tests_by_day) |>
  keep(\(col) is.double(tests_by_day[[col]]) && !is.Date(tests_by_day[[col]]) && !is.POSIXct(tests_by_day[[col]])) |>
  setdiff(c("test_year", "test_month", "days_since_prev"))
tests_by_day <- tests_by_day |>
  mutate(across(all_of(round_columns), \(x) round_np(x, decimals_for(cur_column()))))

# 3g. Final column order and names, then save ---------------------------------------
front_columns <- c("profile_id", "athlete_name", "given_name", "family_name", "sport", "gender",
                   "test_type", "test_date", "test_year", "test_month", "n_tests_that_day",
                   "days_since_prev", "date_of_birth", "age_at_test", "age_band", "height_cm",
                   "body_mass_kg", "bmi", "has_demographics")
vald_columns  <- sort(setdiff(names(tests_by_day), c(front_columns, derived_columns)), method = "radix")

tests_clean <- tests_by_day |>
  select(all_of(front_columns), all_of(derived_columns), all_of(vald_columns)) |>
  arrange(sport, athlete_name, test_date, test_type) |>
  mutate(test_date = format(test_date, "%Y-%m-%d"),
         date_of_birth = format(date_of_birth, "%Y-%m-%d"))

# Column names as stored in the old gold.tests_clean ("_" for spaces; clashes -> "_2")
names(tests_clean) <- storage_names(names(tests_clean))

write_csv(tests_clean, file.path(dir_processed, "tests_clean.csv"), na = "")
message("tests_clean: ", nrow(tests_clean), " rows x ", ncol(tests_clean), " columns, ",
        n_distinct(tests_clean$profile_id), " athletes")


# <<< analysis.R lines 256-557 <<<

