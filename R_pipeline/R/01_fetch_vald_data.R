# =============================================================================
# R/01_fetch_vald_data.R -- Stage 1: VALD ForceDecks download (incremental)
# -----------------------------------------------------------------------------
# Source: R_pipeline/analysis.R, section 1 (lines 91-255), logic unchanged.
#
# Modes (set by run_all.R):
#   live    : OAuth2 client-credentials login with VALD_CLIENT_ID /
#             VALD_CLIENT_SECRET / VALD_TENANT_ID from .Renviron, then download
#             profiles, tests changed since the last download, and trials.
#   offline : no network; reads the cached data/raw/{profiles,tests,trials}.csv.
#   smoke   : same as offline, on the synthetic files written by
#             tests/test_smoke_synthetic.R.
#
# Changes from analysis.R (behaviour on success unchanged):
#   * live mode stops with a clear message if a credential is missing, instead
#     of sending an empty client id to VALD;
#   * offline/smoke mode stops with a clear message if a cached raw file is
#     missing;
#   * failed trial downloads are counted and logged (analysis.R dropped them
#     silently by returning NULL).
# Raw files keep VALD's identifiers because sections 2-3 need them to join the
# club mapping and the profiles; data/ is git-ignored. Nothing identifying is
# written to outputs/csv or outputs/excel (checked in R/08_validate_outputs.R).
# =============================================================================

# >>> analysis.R lines 91-255 (verbatim) >>>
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

# Pre-flight checks (added): fail loudly instead of continuing with missing inputs
if (check_vald_for_new_data) {
  missing_env <- c("VALD_CLIENT_ID", "VALD_CLIENT_SECRET", "VALD_TENANT_ID")
  missing_env <- missing_env[!nzchar(Sys.getenv(missing_env))]
  if (length(missing_env)) {
    stop("Live VALD download requested but these variables are not set: ",
         paste(missing_env, collapse = ", "),
         ". Copy .Renviron.example to .Renviron, fill it in and restart R, or run with --mode=offline.",
         call. = FALSE)
  }
  vald_token <- tryCatch(get_vald_token(), error = function(e) {
    stop("VALD login failed: ", conditionMessage(e), call. = FALSE)
  })
  if (is.null(vald_token) || !nzchar(vald_token)) {
    stop("VALD login returned no access token; check the credentials in .Renviron.", call. = FALSE)
  }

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
    trials_list    <- map(tests_changed$testId, download_trials, .progress = TRUE)
    failed_trials  <- tests_changed$testId[map_lgl(trials_list, is.null)]
    if (length(failed_trials)) {
      # analysis.R dropped these silently; here they are reported so the run can be checked
      log_msg(length(failed_trials), " of ", length(trials_list),
              " trial downloads failed (HTTP status not 200); those tests have no trial rows.",
              level = "WARN")
      writeLines(failed_trials, file.path(dir_raw, "failed_trial_downloads.txt"))
    }
    trials_changed <- list_rbind(trials_list)
    tests_all  <- bind_rows(filter(tests_old,  !testId %in% tests_changed$testId), tests_changed)
    trials_all <- bind_rows(filter(trials_old, !testId %in% tests_changed$testId), trials_changed)
    write_csv(tests_all,  file_tests)
    write_csv(trials_all, file_trials)
  }
}

if (!check_vald_for_new_data) {
  for (f in c(file_profiles, file_tests, file_trials)) {
    require_file(f, "Offline mode reads the cached VALD download. Copy profiles.csv, tests.csv and trials.csv into data/raw/, or run with --mode=live.")
  }
}

# Read the (updated) downloads as text; later sections convert what they need
profiles_raw <- read_csv(file_profiles, col_types = cols(.default = "c"))
tests_raw    <- read_csv(file_tests,    col_types = cols(.default = "c"))
trials_raw   <- read_csv(file_trials,   col_types = cols(.default = "c"))
describe_tests(tests_raw, "Data used in this run")


# <<< analysis.R lines 91-255 <<<
