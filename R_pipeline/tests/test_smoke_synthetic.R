#!/usr/bin/env Rscript
# =============================================================================
# tests/test_smoke_synthetic.R -- end-to-end smoke test on SYNTHETIC data
# -----------------------------------------------------------------------------
# Creates a small, clearly labelled SYNTHETIC data set (no real athlete data)
# in tests/synthetic_data/, mimicking the cached VALD download and the club
# mapping file, then runs run_all.R --mode=smoke through stages 1-8 with
# 10 bootstrap resamples and checks that the expected outputs exist.
#
# Usage:  Rscript tests/test_smoke_synthetic.R
# =============================================================================

file_arg <- grep("^--file=", commandArgs(trailingOnly = FALSE), value = TRUE)
root <- if (length(file_arg)) dirname(dirname(normalizePath(sub("^--file=", "", file_arg[1])))) else normalizePath(".")
syn <- file.path(root, "tests", "synthetic_data")
unlink(syn, recursive = TRUE)
for (d in c("raw", "interim", "processed", "reference")) dir.create(file.path(syn, d), recursive = TRUE, showWarnings = FALSE)

set.seed(1)
n_ath <- 160
athletes <- data.frame(
  profileId = sprintf("SYN%04d", seq_len(n_ath)),
  sex = rep(c("Male", "Female"), c(110, 50)),
  stringsAsFactors = FALSE)
athletes$age0 <- runif(n_ath, 8.5, 40)                       # age at first test
athletes$sport <- sample(c("Football", "Badminton", "Basketball", "Tennis"), n_ath, TRUE, c(.5, .2, .2, .1))
dob <- as.Date("2024-01-01") - round(athletes$age0 * 365.25)

profiles <- data.frame(
  profileId = athletes$profileId,
  givenName = paste0("Synthetic", seq_len(n_ath)),
  familyName = "Athlete",
  dateOfBirth = paste0(format(dob, "%Y-%m-%d"), "T00:00:00Z"),
  sex = athletes$sex,
  heightInCm = round(120 + 1.2 * athletes$age0 + rnorm(n_ath, 0, 5), 1),
  weightInKg = round(25 + 1.3 * athletes$age0 + rnorm(n_ath, 0, 4), 1),
  stringsAsFactors = FALSE)

# tests: each athlete does 1-3 sessions, each session 1-2 tests per type
types <- c(CMJ = "CMJ", DJ = "Drop Jump", SLJ = "Single-Leg Jump", SLDJ = "SLDJ")
tests <- list(); trials <- list(); k <- 0
for (i in seq_len(n_ath)) {
  sessions <- sample(1:3, 1)
  for (s in seq_len(sessions)) {
    date <- as.POSIXct("2024-01-01 04:00:00", tz = "UTC") + (s - 1) * 120 * 86400 + sample(0:60, 1) * 86400
    for (code in names(types)) {
      if (runif(1) > 0.85) next
      reps <- sample(1:2, 1, prob = c(.85, .15))
      for (rp in seq_len(reps)) {
        k <- k + 1
        tid <- sprintf("SYNT%06d", k)
        male <- athletes$sex[i] == "Male"
        age <- athletes$age0[i] + as.numeric(difftime(date, as.POSIXct("2024-01-01", tz = "UTC"), units = "days")) / 365.25
        mass <- 25 + 1.3 * age + rnorm(1, 0, 3)
        growth <- if (male) 1 / (1 + exp(-(age - 14) / 2)) else 1 / (1 + exp(-(age - 12) / 1.5))
        tests[[k]] <- data.frame(testId = tid, profileId = athletes$profileId[i], tenantId = "synthetic-tenant",
                                 testType = code, recordedDateUtc = format(date + (rp - 1) * 600, "%Y-%m-%dT%H:%M:%OS3Z"),
                                 modifiedDateUtc = format(date, "%Y-%m-%dT%H:%M:%OS3Z"),
                                 weight = round(mass, 1), recordedDateOffset = 330, stringsAsFactors = FALSE)
        n_tr <- 2
        for (tr in seq_len(n_tr)) {
          jh <- 18 + (if (male) 20 else 5) * growth + rnorm(1, 0, 3.5)
          rsi <- 0.8 + (if (male) 1.0 else 0.4) * growth + rlnorm(1, -0.3, 0.25)
          pp <- 18 + (if (male) 14 else 6) * growth + rnorm(1, 0, 3)
          lf <- 900 + 60 * age + rnorm(1, 0, 250)
          vals <- switch(code,
            CMJ = c("Jump Height (Imp-Mom)" = max(jh, 3), "Peak Power / BM" = max(pp, 3),
                    "Concentric Duration" = runif(1, 200, 400), "Peak Power" = max(pp * mass, 50)),
            DJ  = c("RSI (Flight Time/Contact Time)" = max(rsi, 0.1), "Contact Time" = runif(1, 0.15, 0.4),
                    "Flight Time" = runif(1, 0.3, 0.7)),
            SLJ = c("Peak Power / BM" = max(pp, 3), "Jump Height (Imp-Mom)" = max(jh * 0.8, 3),
                    "Peak Force" = runif(1, 800, 2000)),
            SLDJ = c("Peak Drop Landing Force" = max(lf, 200), "Contact Time" = runif(1, 0.2, 0.5)))
          trials[[length(trials) + 1]] <- data.frame(
            testId = tid, trialId = paste0(tid, "-", tr), athleteId = athletes$profileId[i],
            recordedUTC = format(date, "%Y-%m-%dT%H:%M:%OS3Z"), trialLimb = "Trial",
            resultId = seq_along(vals), resultName = names(vals), value = as.numeric(vals),
            limb = "Trial", unit = "", stringsAsFactors = FALSE)
        }
      }
    }
  }
}
tests <- do.call(rbind, tests)
trials <- do.call(rbind, trials)
mapping <- data.frame(profile_id = athletes$profileId, name = paste("Synthetic Athlete", seq_len(n_ath)),
                      sport = athletes$sport, gender = athletes$sex, stringsAsFactors = FALSE)

write.csv(profiles, file.path(syn, "raw", "profiles.csv"), row.names = FALSE)
write.csv(tests, file.path(syn, "raw", "tests.csv"), row.names = FALSE)
write.csv(trials, file.path(syn, "raw", "trials.csv"), row.names = FALSE)
write.csv(mapping, file.path(syn, "reference", "03_athlete_sports_gender_mapping.csv"), row.names = FALSE)
writeLines("SYNTHETIC DATA generated by tests/test_smoke_synthetic.R. Not real athlete data.",
           file.path(syn, "SYNTHETIC_DATA_README.txt"))
cat(sprintf("Synthetic data: %d athletes, %d tests, %d trial rows\n", n_ath, nrow(tests), nrow(trials)))

out_dir <- file.path(root, "outputs_smoke")
unlink(out_dir, recursive = TRUE)
status <- system2(file.path(R.home("bin"), "Rscript"),
                  c(shQuote(file.path(root, "run_all.R")), "--mode=smoke", "--n-boot=10"))
if (status != 0) stop("run_all.R failed on synthetic data (exit status ", status, ")")

expected <- file.path(out_dir, c("tables/main/Table_1_sample.csv", "tables/main/Table_3_main_model_diagnostics.csv",
                                 "tables/main/Table_4_lookup_centiles.csv", "tables/supplementary/Table_S9_sample_flow.csv",
                                 "qa/qa_checks.csv", "MANIFEST_checksums.csv", "sessionInfo.txt"))
missing <- expected[!file.exists(expected)]
if (length(missing)) stop("Smoke test outputs missing: ", paste(missing, collapse = ", "))
qa <- read.csv(file.path(out_dir, "qa", "qa_checks.csv"))
print(qa)
if (!all(qa$passed)) stop("Smoke test: QA checks failed")
cat("SMOKE TEST PASSED (synthetic data)\n")
