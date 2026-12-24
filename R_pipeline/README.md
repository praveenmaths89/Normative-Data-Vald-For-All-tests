# JSS normative-data R pipeline

**Paper:** Age- and Sex-Specific Centile References for Force-Platform Jump Tests in Athletes
**Authors:** Praveen D Chougale, Usha Ananthakumar, Heta Thakker

This folder contains a clean, modular version of the single script `R_pipeline/analysis.R`
(public repository `praveenmaths89/Normative-Data-Vald-For-All-tests`; `analysis.R` as of commit `75bb6ec`).
It runs the analysis from the VALD ForceDecks download through to the paper's tables
(CSV and Excel) and figures. The statistical methods, settings, random seed (20260922),
selection rules and output formats are those of `analysis.R`. Every computational block of
`analysis.R` is copied unchanged into one stage file, between marker comments of the form
`>>> analysis.R lines a-b (verbatim) >>>`. The only edits inside those blocks are progress
log lines and input checks.

## Layout

| Path | Content |
|---|---|
| `run_all.R` | Command-line entry point; runs stages 1-8 in order |
| `config/config.R` | All analysis constants (same names and values as `analysis.R`) and run-time options |
| `R/00_utils.R` | Logging, checks, original helper functions, figure theme, Excel helpers, PII guard |
| `R/01_fetch_vald_data.R` | Stage 1: incremental VALD download (live) or check of cached files (offline) |
| `R/02_prepare_and_qc.R` | Stage 2: merge, club sport/gender mapping, same-day averaging, age, cleaning |
| `R/03_sample_size_precision.R` | Stage 3: sample description, expected precision (Cole, 2021), variable screening, sample flow |
| `R/04_fit_gamlss_models.R` | Stage 4: cross-validation of basis and penalty, 8 headline models, bootstrap, catalogue |
| `R/05_diagnostics_and_bootstrap.R` | Stage 5: coverage, Q statistics, worm plots, cross-validated coverage, sensitivity analyses |
| `R/06_export_tables.R` | Stage 6: Tables 1-4 and S1-S14 as CSV, tidy copies in `outputs/csv/`, three Excel workbooks |
| `R/07_generate_figures.R` | Stage 7: combined upright 2x2 Figure 3, optional greyscale versions, optional catalogue figures |
| `R/08_validate_outputs.R` | Stage 8: QA checks, PII check, checksum manifest |
| `tests/test_smoke_synthetic.R` | End-to-end test on synthetic data (no real athlete data) |
| `tests/verify_against_manuscript.R` | Compares pipeline outputs with reference CSVs and with the manuscript tables |
| `full_pipeline_single_script.R` | The whole pipeline as ONE self-contained R script (same stages, options and outputs; no other repository file needed) |
| `install_packages.R` | Installs the required CRAN packages |
| `.Renviron.example` | Template for VALD credentials (never commit a filled `.Renviron`) |
| `results/` | Aggregate model-level results of the published analysis (tables, summary figures, diagnostics); no athlete-level records |

## Requirements

R >= 4.3 with: tidyverse, lubridate, httr2, gamlss, gamlss.dist, furrr, future, patchwork,
openxlsx, ragg, digest. JPEG conversion of figures left by earlier runs also uses
`pdftoppm` (poppler-utils) or Ghostscript (`gs`). Install with:

```bash
Rscript install_packages.R
```

## Data layout

```
data/
  raw/         profiles.csv, tests.csv, trials.csv        (VALD downloads)
  interim/     tests_with_sport_gender.csv
  processed/   tests_clean.csv, athletes.csv
  reference/   03_athlete_sports_gender_mapping.csv       (club mapping file)
```

All of these files contain athlete-level records. They were obtained under a data-sharing
agreement and are **not** included in this repository.

## Running

Run these commands from `R_pipeline/`:

```bash
# Offline paper run on a cached VALD download in data/ (never contacts VALD)
Rscript run_all.R --mode=offline

# Live paper run: downloads new or changed tests from VALD first (needs .Renviron)
cp .Renviron.example .Renviron   # then fill in the credentials locally
Rscript run_all.R --mode=live        # --mode=api is accepted as the same

# The same pipeline as one self-contained script (identical options and outputs)
Rscript full_pipeline_single_script.R --mode=offline --data-dir=data --output-dir=outputs

# Synthetic smoke test (a few minutes)
Rscript tests/test_smoke_synthetic.R

# Compare outputs with the published results
Rscript tests/verify_against_manuscript.R --new=outputs --reference=results \
        --report=outputs/qa/verify_report.csv
```

Useful options (see the header of `run_all.R` or of `full_pipeline_single_script.R`):
`--mode=offline|api|smoke` (`api` is the same as `live`), `--data-dir`, `--output-dir`, `--n-boot`,
`--run-catalogue=false` (headline models only), `--resume=true` (reuse saved CV, models and
bootstrap), `--figure-style=mono` (greyscale figures), `--plot-all-935=true`.

### One-script version

`full_pipeline_single_script.R` contains `config/config.R`, `R/00_utils.R` to
`R/08_validate_outputs.R` and the command-line runner of `run_all.R`, merged in execution
order under numbered section banners (Section 1 command-line options, Section 2 configuration,
... Section 13 stage runner). It does not source any other repository file, so it can be copied
to another folder or computer on its own. It takes the same options as `run_all.R` and writes
the same outputs. It is generated from the modular files; after changing a module, regenerate it
rather than editing both by hand.

**Note on `--resume=true`:** skipping the cross-validation and bootstrap also skips the random
numbers they draw, so later steps that use random numbers (the cross-validated coverage in
Table S7 and the one-test-per-athlete sensitivity analysis in Table S6) give slightly different
values. Use `--resume` only to regenerate tables from saved models for checking; use a full run
for the published numbers.

## Figure format

All figures are written as JPEG only (`.jpg`, 600 dpi, quality 100, white background).
This is set in `config/config.R`:

```r
figure_formats      <- c("jpg")
figure_dpi_jpg      <- 600
figure_jpeg_quality <- 100
```

Adding other formats to `figure_formats` (for example `c("jpg", "tiff")`) writes them as well;
`analysis.R` wrote EPS, 1200 dpi TIFF, PDF and 300 dpi PNG. Stage 7 also converts any PDF figure
left by an earlier run to JPEG and removes the non-JPEG copies. The one-script version uses the
same settings.

## Smoke mode

`--mode=smoke` is only for testing the code path on synthetic data. It uses a reduced
cross-validation grid (basis of 8 intervals only, 1 repeat, 2 folds, 4 penalties), 10 bootstrap
resamples and 3 one-test-per-athlete repeats, and the catalogue is off unless
`--run-catalogue=true` is given. Smoke results are not study results. The `live` and
`offline` modes use exactly the `analysis.R` settings.

## Outputs

```
outputs/
  tables/main/            Table_1 ... Table_4 (CSV, same names as results/)
  tables/supplementary/   Table_S1 ... Table_S14 (CSV)
  csv/                    tidy copies of every aggregate table (checked for identifying columns)
  excel/                  JSS_Main_Tables.xlsx, JSS_Supplementary_Tables.xlsx,
                          JSS_Full_Catalogue_935_Models.xlsx
  figures/                combined Figure 3 (.jpg); figures/main and figures/supplementary
                          (.jpg, 600 dpi, quality 100, white background); figures/mono on request
  diagnostics/            worm plots (.jpg, 600 dpi), empirical vs fitted centiles, flagged outliers (athlete-level)
  sensitivity/            sensitivity analyses
  models/                 saved model objects (.rds, athlete-level; do not share)
  qa/                     QA checks and verification reports
  logs/                   run logs
  MANIFEST_checksums.csv  SHA-256 of every output file
```

The published aggregate outputs are in `results/` (see `results/README.md`). Figure files that plot
individual test observations (the catalogue centile plots, Figures 3-6 with individual test points, and
the worm plots) are withheld from this public archive to preserve participant privacy; they can be
regenerated locally from authorized data by running the pipeline.

## Data governance

The analysis uses de-identified ForceDecks records obtained under a data-sharing agreement.
**Raw athlete data, athlete-level derived files (cleaned tables, the club mapping file, the
flagged-outlier listing), saved `.rds` model objects (which embed the analysis data) and
credentials are excluded from this repository** by `.gitignore`. Only aggregate model-level
results are published, in `R_pipeline/results/`.
