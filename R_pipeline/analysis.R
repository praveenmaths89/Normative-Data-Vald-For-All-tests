# =============================================================================
# ForceDecks centile analysis — end to end
# -----------------------------------------------------------------------------
# Paper: "Centile references for force-plate jump tests in athletes"
#
# Run this file top to bottom in RStudio (open R_pipeline.Rproj first).
# Each numbered section saves its result to data/ so you can stop and restart
# at any section.
#
#   0. Setup ............ packages, settings, credentials
#   1. Download ......... new VALD profiles, tests and trials (incremental)
#   2. Merge ............ one row per test, with sport and gender
#   3. Clean ............ one row per athlete x date x test type (tests_clean)
#   4. Model data ....... sample size and precision, variables to model
#   5. Fit models ....... GAMLSS centile curves, seven families
#   6. Validate ......... coverage, Q statistics, worm plots, cross-validation
#   7. Sensitivity ...... bootstrap bands, one test per athlete, sport, age scale
#   8. Paper outputs .... Tables 1-4, S1-S8; Figures 1-6, S1-S2
#   9. Check ............ optional comparison with the old Databricks table
# =============================================================================


# ---- 0. Setup ----------------------------------------------------------------

library(tidyverse)   # dplyr, tidyr, readr, purrr, stringr
library(lubridate)   # dates and times
library(httr2)       # web requests to the VALD API
library(here)        # file paths relative to R_pipeline.Rproj

# Folders (created if missing)
dir_raw       <- Sys.getenv("VALD_RAW_DIR", here("data", "raw"))   # API downloads, untouched
dir_interim   <- here("data", "interim")      # merged test-level table
dir_processed <- here("data", "processed")    # final analysis tables
dir_reference <- here("data", "reference")    # club mapping file (and checks)
walk(c(dir_raw, dir_interim, dir_processed, dir_reference), dir.create,
     recursive = TRUE, showWarnings = FALSE)

# TRUE: ask VALD for new or changed tests and add them to data/raw.
# FALSE: work offline with the files already in data/raw.
check_vald_for_new_data <- TRUE

# VALD credentials are read from .Renviron (copy .Renviron.example); never type them here
vald_region     <- Sys.getenv("VALD_REGION", "aue")
vald_start_date <- Sys.getenv("VALD_START_DATE", "2020-01-01T00:00:00.000Z")

# VALD web addresses for the Australia-East region used by this club
vald_token_url    <- "https://auth.prd.vald.com/oauth/token"
vald_forcedecks   <- "https://prd-aue-api-extforcedecks.valdperformance.com"
vald_profiles_url <- "https://prd-aue-api-externalprofile.valdperformance.com"

# Sport and gender come from the club's own file, not from VALD
mapping_file <- file.path(dir_reference, "03_athlete_sports_gender_mapping.csv")

# Cleaning rules (same values as the original Databricks pipeline)
sport_aliases <- c("Weightlifters" = "Weightlifting", "Skaters" = "Skating",
                   "Endurance Runners" = "Endurance Running",
                   "Lawn Tennis" = "Tennis", "Track and Field" = "Track & Field")
test_type_names <- c(CMJ = "CMJ", ABT = "ABT", HJ = "Hop Jump", IMTP = "IMTP",
                     DJ = "Drop Jump", SJ = "Squat Jump",
                     SLCMJ = "Single-Leg CMJ", SLJ = "Single-Leg Jump")
default_offset_min <- 330            # India (+05:30) when VALD gives no time-zone offset

# Small helpers used in several sections ------------------------------------


# Round like Python / numpy (ties to even), so results match the old pipeline
round_np <- function(x, digits) round(x * 10^digits) / 10^digits

# Text values that mean "missing"
as_missing <- function(x) {
  x <- str_trim(as.character(x))
  if_else(tolower(x) %in% c("", "nan", "none", "<na>", "nat", "null"), NA_character_, x)
}

# Column names as the old pipeline stored them: spaces, brackets etc. -> "_",
# and a repeated name gets "_2", "_3", ...
storage_names <- function(x) {
  x <- str_replace_all(x, "[ ,;{}()\n\t=]", "_")
  if_else(duplicated(x), paste0(x, "_", ave(seq_along(x), x, FUN = seq_along)), x)
}

# Add new columns to a table (does nothing if there are none)
add_columns <- function(df, new) if (ncol(new) > 0) bind_cols(df, new) else df

# Age in whole days / 365.25, one decimal
age_in_years <- function(later, earlier) {
  round_np(floor(as.numeric(difftime(later, earlier, units = "days"))) / 365.25, 1)
}


# ---- 1. Download from VALD (incremental) ---------------------------------------
# The first run downloads everything since vald_start_date. Every later run
# keeps what is already in data/raw, asks VALD only for tests that are new or
# were changed since the last download, downloads trials for those tests only,
# and adds them to the files. It prints what was there and what is new.

# Log in and get a bearer token
get_vald_token <- function() {
  request(vald_token_url) |>
    req_body_form(grant_type    = "client_credentials",
                  client_id     = Sys.getenv("VALD_CLIENT_ID"),
                  client_secret = Sys.getenv("VALD_CLIENT_SECRET"),
                  audience      = "vald-api-external") |>
    req_perform() |>
    resp_body_json() |>
    pluck("access_token")
}

# One GET request; retries on busy / server errors and never stops on 204 or 404
vald_get <- function(url, query = list()) {
  request(url) |>
    req_url_query(!!!query) |>
    req_auth_bearer_token(vald_token) |>
    req_retry(max_tries = 5,
              is_transient = \(resp) resp_status(resp) %in% c(429, 500, 502, 503, 504)) |>
    req_error(is_error = \(resp) FALSE) |>
    req_perform()
}

# First non-empty value, e.g. first_of(x$givenName, x$firstName)
first_of <- function(...) {
  values <- compact(list(...))
  if (length(values) == 0) NA_character_ else as.character(values[[1]])
}

# All athlete profiles of the club (a small download, so always fetched in full)
download_profiles <- function() {
  vald_get(paste0(vald_profiles_url, "/profiles"), list(TenantId = Sys.getenv("VALD_TENANT_ID"))) |>
    resp_body_json() |>
    pluck("profiles") |>
    map(\(p) tibble(profileId   = first_of(p$profileId, p$id, p$syncId),
                    givenName   = first_of(p$givenName, p$firstName),
                    familyName  = first_of(p$familyName, p$lastName),
                    dateOfBirth = first_of(p$dateOfBirth, p$dob),
                    sex         = first_of(p$sex, p$gender),
                    heightInCm  = first_of(p$heightInCm, p$height),
                    weightInKg  = first_of(p$weightInKg, p$weight))) |>
    list_rbind() |>
    distinct(profileId, .keep_all = TRUE)
}

# Tests changed since a date. VALD sends them in pages: move the date on to the
# last change on each page, and stop at "no content" (204) or when a page
# brings nothing new.
download_tests_since <- function(since) {
  pages  <- list()
  cursor <- since
  repeat {
    resp <- vald_get(paste0(vald_forcedecks, "/tests"),
                     list(tenantId = Sys.getenv("VALD_TENANT_ID"), modifiedFromUtc = cursor))
    if (resp_status(resp) == 204) break
    page <- as_tibble(resp_body_json(resp, simplifyVector = TRUE)$tests)
    if (all(page$testId %in% unlist(map(pages, "testId")))) break
    pages  <- append(pages, list(page))
    cursor <- max(page$modifiedDateUtc)
  }
  bind_rows(pages) |>
    select(where(is.atomic)) |>                         # drop nested fields not used later
    mutate(across(everything(), as.character)) |>
    filter(!duplicated(testId, fromLast = TRUE))        # keep the latest copy of each test
}

# Turn the trials of one test into long rows (trial x metric)
trials_to_rows <- function(test_id, trials) {
  map(trials, \(trial) {
    map(trial$results, \(result) tibble(
      testId      = test_id,
      trialId     = first_of(trial$id, trial$trialId),
      athleteId   = first_of(trial$athleteId, trial$hubAthleteId, trial$profileId),
      recordedUTC = first_of(trial$recordedUTC, trial$recordedDateUtc),
      trialLimb   = first_of(trial$limb),
      resultId    = first_of(result$resultId, result$id, result$definition$id),
      resultName  = first_of(result$name, result$definitionName,
                             result$definition$name, result$definition$resultName),
      value       = first_of(result$value),
      limb        = first_of(result$limb, trial$limb),
      unit        = first_of(result$definition$unit, result$unit))) |>
      list_rbind()
  }) |>
    list_rbind()
}

# Download the trials of one test
download_trials <- function(test_id) {
  url  <- sprintf("%s/v2019q3/teams/%s/tests/%s/trials",
                  vald_forcedecks, Sys.getenv("VALD_TENANT_ID"), test_id)
  resp <- vald_get(url)
  if (resp_status(resp) != 200) return(NULL)
  body <- resp_body_json(resp)
  trials_to_rows(test_id, body$trials %||% body$items %||% body)
}

# Print a short summary of a tests table: size, dates, tests per test type
describe_tests <- function(tests, label) {
  if (nrow(tests) == 0) return(message(label, ": none"))
  dates <- as_date(ymd_hms(tests$recordedDateUtc, quiet = TRUE))
  message(label, ": ", nrow(tests), " tests from ", n_distinct(tests$profileId),
          " athletes, recorded ", min(dates, na.rm = TRUE), " to ", max(dates, na.rm = TRUE))
  print(count(tests, testType, name = "tests"), n = Inf)
}

file_profiles <- file.path(dir_raw, "profiles.csv")
file_tests    <- file.path(dir_raw, "tests.csv")
file_trials   <- file.path(dir_raw, "trials.csv")

# What is already downloaded (empty on the very first run)
read_or_empty <- function(file) {
  if (file.exists(file)) read_csv(file, col_types = cols(.default = "c")) else tibble()
}
profiles_old <- read_or_empty(file_profiles)
tests_old    <- read_or_empty(file_tests)
trials_old   <- read_or_empty(file_trials)
describe_tests(tests_old, "Already downloaded")

if (check_vald_for_new_data) {
  vald_token <- get_vald_token()

  # Profiles: download all, report athletes not seen before
  profiles_new <- download_profiles()
  message("Athlete profiles: ", nrow(profiles_new), " (",
          length(setdiff(profiles_new$profileId, profiles_old$profileId)), " new)")
  write_csv(profiles_new, file_profiles)

  # Tests changed since the last download (everything, on the first run)
  since         <- if (nrow(tests_old) > 0) max(tests_old$modifiedDateUtc) else vald_start_date
  tests_fetched <- download_tests_since(since)

  # Keep only tests that are new, or whose VALD analysis changed since last time
  tests_changed <- if (nrow(tests_old) > 0) {
    anti_join(tests_fetched, tests_old, by = c("testId", "modifiedDateUtc"))
  } else {
    tests_fetched
  }
  describe_tests(filter(tests_changed, !testId %in% tests_old$testId), "New tests")
  message("Tests re-analysed in VALD since the last download: ",
          sum(tests_changed$testId %in% tests_old$testId))

  # Download trials for these tests and replace any older copies
  if (nrow(tests_changed) > 0) {
    trials_changed <- map(tests_changed$testId, download_trials, .progress = TRUE) |>
      list_rbind()
    tests_all  <- bind_rows(filter(tests_old,  !testId %in% tests_changed$testId), tests_changed)
    trials_all <- bind_rows(filter(trials_old, !testId %in% tests_changed$testId), trials_changed)
    write_csv(tests_all,  file_tests)
    write_csv(trials_all, file_trials)
  }
}

# Read the (updated) downloads as text; later sections convert what they need
profiles_raw <- read_csv(file_profiles, col_types = cols(.default = "c"))
tests_raw    <- read_csv(file_tests,    col_types = cols(.default = "c"))
trials_raw   <- read_csv(file_trials,   col_types = cols(.default = "c"))
describe_tests(tests_raw, "Data used in this run")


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


# ---- 4. Model data -------------------------------------------------------------
# Describe each test-type x sex combination, screen its expected precision
# (Cole, 2021), and choose the variables to model. The measured (bootstrap)
# precision at each age is added in section 5.

library(gamlss)      # GAMLSS centile models (Rigby & Stasinopoulos, 2005)
library(patchwork)   # combine panels into one figure
library(furrr)       # map with a pluggable execution plan (see below)

# Fitting runs sequentially. Background workers were tried and are 50-100 times
# slower for these models on this machine (10 s in the main session against
# minutes in a worker, with one worker or seven), which made the catalogue
# impossible. The plan below is the only line to change if that is ever fixed.

# The raw trial table is 1.7 million rows (~700 MB with its derivatives) and is
# not needed past section 3. Parallel workers are given a copy of what is in
# memory, so leaving it there made every fit in the catalogue several times
# slower. Everything below reads the saved tables instead.
rm(list = intersect(c("trials_raw", "trials_old", "trial_metrics", "trial_means", "merged",
                      "tests_matched", "tests_raw", "tests_old", "tests", "profiles_raw", "profiles",
                      "tests_clean", "tests_by_day", "mapping"), ls()))
invisible(gc())

# Output folders
dir_out <- here("outputs")
out <- list(
  tables_main  = file.path(dir_out, "tables", "main"),
  tables_supp  = file.path(dir_out, "tables", "supplementary"),
  figures_main = file.path(dir_out, "figures", "main"),
  figures_supp = file.path(dir_out, "figures", "supplementary"),
  worm_plots   = file.path(dir_out, "diagnostics", "worm_plots"),
  diagnostics  = file.path(dir_out, "diagnostics"),
  sensitivity  = file.path(dir_out, "sensitivity"),
  models       = file.path(dir_out, "models"))
walk(out, dir.create, recursive = TRUE, showWarnings = FALSE)

# Analysis settings (study-defined; reported in the Methods) ----------------
jump_tests       <- c("CMJ", "Drop Jump", "Single-Leg Jump", "Squat Jump", "SLLAH", "SLHAR", "SLDJ")
centile_levels   <- c(0.03, 0.10, 0.25, 0.50, 0.75, 0.90, 0.97)
centile_labels   <- c("P3", "P10", "P25", "P50", "P75", "P90", "P97")
families         <- c(NO = "NO", GA = "GA", LN = "LOGNO", WEI = "WEI",
                      BCCG = "BCCG", BCT = "BCT", BCPE = "BCPE")
age_power        <- 0.5      # models use age^0.5 (as SLOfit); age^1 is a sensitivity check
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
set.seed(20260922)

# The eight main-figure models (manuscript Figures 3-6)
main_models <- tribble(
  ~figure, ~construct,                 ~y_label,                          ~test_type,        ~variable,
  3,       "CMJ jump height",          "Jump height (cm)",                "CMJ",             "Jump_Height_Imp-Mom_",
  4,       "Drop-jump RSI",            "Reactive strength index",         "Drop Jump",       "RSI_Flight_Time/Contact_Time_",
  5,       "Single-leg peak power",    "Peak power (W·kg⁻¹)", "Single-Leg Jump", "Peak_Power_/_BM",
  6,       "SLDJ peak landing force",  "Peak landing force (N)",          "SLDJ",            "Peak_Drop_Landing_Force") |>
  crossing(gender = c("Female", "Male")) |>
  mutate(model_id = paste(test_type, gender, variable, sep = " | "))

# Figure style, following the Taylor & Francis artwork guide: standard embedded
# font (Helvetica), lines >= 0.3 pt, no transparent objects, no titles inside
# figures, units on axes. Figures print in black and white (colour online only),
# so every figure must also read in greyscale: meaning is carried by line type
# and point shape, colour only adds to it.
theme_jss <- function() {
  theme_classic(base_size = 9, base_family = "Helvetica") +
    theme(axis.text = element_text(colour = "black", size = 8),
          axis.title = element_text(size = 9),
          strip.background = element_blank(),
          strip.text = element_text(size = 9, face = "bold", hjust = 0),
          legend.position = "bottom", legend.title = element_text(size = 8),
          legend.text = element_text(size = 8), legend.key.width = unit(0.9, "cm"),
          plot.tag = element_text(size = 10, face = "bold"),
          panel.grid.major.y = element_line(colour = "grey92", linewidth = 0.3))
}
okabe_ito   <- c("#0072B2", "#D55E00", "#009E73", "#CC79A7", "#E69F00", "#56B4E9", "#000000")
sex_colours <- c(Female = "#E69F00", Male = "#0072B2")        # light vs dark: distinct in greyscale

# Save a figure at print size (width in mm). Taylor & Francis asks for EPS or TIFF
# (not PDF, which their production workflow cannot edit), line art at 1200 dpi:
#   .eps  vector, fonts embedded     -> upload to the journal
#   .tiff 1200 dpi, LZW compressed   -> upload to the journal (alternative)
#   .pdf  vector                     -> for compiling the LaTeX manuscript
#   .png  300 dpi                    -> quick preview only
save_figure <- function(plot, folder, name, width = 170, height = 110) {
  ggsave(file.path(folder, paste0(name, ".eps")), plot, width = width, height = height,
         units = "mm", device = cairo_ps, fallback_resolution = 1200)
  ggsave(file.path(folder, paste0(name, ".tiff")), plot, width = width, height = height,
         units = "mm", dpi = 1200, compression = "lzw")
  ggsave(file.path(folder, paste0(name, ".pdf")), plot, width = width, height = height,
         units = "mm", device = cairo_pdf)
  ggsave(file.path(folder, paste0(name, ".png")), plot, width = width, height = height,
         units = "mm", dpi = 300)
}

# Analysis table: jump tests, both sexes, valid age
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
cv_scores <- expand_grid(main_data, knots = knot_candidates) |>
  mutate(cv = future_map2(data, knots, \(d0, knots) {
    map(seq_len(n_k_repeats), \(rep) {
      athletes <- unique(d0$profile_id)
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
    future_map(seq_len(n_bootstrap), \(b) {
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
  pdf(file.path(out$worm_plots, paste0(name, ".pdf")), width = 6.85, height = 5.5, family = "Helvetica", pointsize = 9)
  wp(r$fit$model, xvar = r$data$age)                      # gamlss default age groups
  dev.off()
  png(file.path(out$worm_plots, paste0(name, ".png")), width = 6.85, height = 5.5, units = "in", res = 300, pointsize = 9)
  wp(r$fit$model, xvar = r$data$age)
  dev.off()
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


# ---- 9. Optional check against the old Databricks table -------------------------------
# Needs data/reference/databricks_tests_clean.csv (exported once from Databricks).
# Counts how many values agree in rows and columns present in both tables.

reference_file <- file.path(dir_reference, "databricks_tests_clean.csv")
if (file.exists(reference_file)) {
  reference <- read_csv(reference_file, col_types = cols(.default = "c"))
  names(reference) <- storage_names(names(reference))
  reference <- mutate(reference, test_date = str_sub(test_date, 1, 10))
  ours      <- read_csv(file.path(dir_processed, "tests_clean.csv"), col_types = cols(.default = "c"))

  keys   <- c("profile_id", "test_type", "test_date")
  both   <- inner_join(ours, reference, by = keys, suffix = c(".new", ".old"))
  shared <- setdiff(intersect(names(ours), names(reference)), keys)

  # A value "agrees" if both are missing, the text matches, or the numbers differ
  # by at most one unit in the last rounded digit (or a tiny fraction of very
  # large values, which the two programs print differently)
  agree <- function(new, old) {
    a <- suppressWarnings(as.numeric(new)); b <- suppressWarnings(as.numeric(old))
    same <- (is.na(new) & is.na(old)) | tolower(new) == tolower(old) |
      (!is.na(a) & !is.na(b) & abs(a - b) <= pmax(0.0101, 1e-12 * abs(b)))
    coalesce(same, FALSE)
  }
  agreement <- tibble(column = shared) |>
    mutate(pct_agree = map_dbl(column, \(col)
      100 * mean(agree(both[[paste0(col, ".new")]], both[[paste0(col, ".old")]]), na.rm = TRUE)))

  message("rows: new ", nrow(ours), " / old ", nrow(reference),
          " | rows in both: ", nrow(both),
          " | columns agreeing in every row: ", sum(agreement$pct_agree == 100), " of ", nrow(agreement))
}
