# ForceDecks centile analysis (R)

One R script, `analysis.R`, runs the whole analysis behind *Centile references
for force-plate jump tests in athletes*: from the VALD API to the paper's tables
and figures. It runs locally in RStudio and does not depend on Databricks.

## Setup (once)

1. Open `R_pipeline.Rproj` in RStudio.
2. Copy `.Renviron.example` to `.Renviron`, fill in the VALD credentials, then
   restart R (*Session → Restart R*). `.Renviron` is git-ignored.
3. Put the club mapping file `03_athlete_sports_gender_mapping.csv`
   (columns `profile_id, name, sport, gender`) in `data/reference/`.
4. Packages: `tidyverse`, `lubridate`, `httr2`, `here` (and `gamlss` for modelling).

## Running

Open `analysis.R` and run it top to bottom, or one section at a time:

| Section | Does | Saves |
|---|---|---|
| 0 Setup | Packages, folders, settings, helpers | — |
| 1 Download | VALD profiles, tests, trial metrics (skipped if already downloaded; set `redownload <- TRUE` to refresh) | `data/raw/` |
| 2 Merge | Mean over trials per test; keep mapped athletes; add sport and gender | `data/interim/tests_with_sport_gender.csv` |
| 3 Clean | Names, local dates, age, body mass, derived variables, same-day averaging | `data/processed/tests_clean.csv` |
| 4–8 | Model data, GAMLSS fitting, validation, sensitivity, paper outputs | *(to be added)* |
| 9 Check | Optional comparison with the old Databricks table | message only |

A full VALD download takes about 35 minutes (one request per test); sections
2–3 take under 30 seconds.

## Unit of analysis

Trials are averaged within each test, and tests of the same type on the same
day are averaged, so one row of `tests_clean` is **one athlete × test date ×
test type** (`n_tests_that_day` counts the tests averaged).

## Validation against the old pipeline

Run on the same August 2026 raw extract, sections 2–3 reproduce
`gold.tests_clean` (3,628 rows × 855 columns, 531 athletes; all 852 shared
columns agree). The only difference is a fix: the old Python code failed to read
some VALD timestamps and left 10 athlete-days without a date or age; R reads them.

## Data protection

`data/` and `outputs/` hold athlete data and are git-ignored. Never commit `.Renviron`.
