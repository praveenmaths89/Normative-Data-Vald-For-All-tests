# Normative Data VALD For All Tests

Analysis code and aggregate results for the manuscript

> **Age- and Sex-Specific Centile References for Force-Platform Jump Tests in Athletes**
> Praveen D Chougale, Usha Ananthakumar, Heta Thakker

The analysis fits age- and sex-specific centile references with generalised additive models
for location, scale and shape (GAMLSS) to VALD ForceDecks force-platform jump tests in athletes,
and produces the tables and figures reported in the manuscript.

## Repository layout

| Path | Content |
|---|---|
| `R_pipeline/run_all.R` | Command-line entry point of the modular R pipeline (stages 1-8) |
| `R_pipeline/full_pipeline_single_script.R` | The same pipeline as one self-contained R script |
| `R_pipeline/R/` | Pipeline stages `00_utils.R` to `08_validate_outputs.R` |
| `R_pipeline/config/config.R` | Analysis constants and run-time options |
| `R_pipeline/tests/` | Synthetic smoke test and comparison of outputs with the published results |
| `R_pipeline/install_packages.R` | Installs the required CRAN packages |
| `R_pipeline/.Renviron.example` | Placeholder template for VALD API credentials (real credentials are never committed) |
| `R_pipeline/analysis.R` | Original single-script R analysis |
| `R_pipeline/catalogue_figures.R`, `publish_results.R`, `swap_model.R` | Catalogue centile figures, copying of shareable outputs, single-metric refit |
| `R_pipeline/results/` | Aggregate model-level results: tables, summary figures, diagnostics, sensitivity analyses |

See [`R_pipeline/README.md`](R_pipeline/README.md) for installation, data layout and run instructions.

## Quick start

```bash
cd R_pipeline
Rscript install_packages.R
Rscript tests/test_smoke_synthetic.R          # end-to-end test on synthetic data
Rscript run_all.R --mode=offline              # paper run on a cached VALD download in data/
```

## Data protection

The athlete records were obtained under a data-sharing agreement and are not publicly
available. **This repository contains no individual-level athlete data, no saved `.rds`
model objects (which embed the analysis data) and no credentials.** Only code and aggregate
model-level outputs (counts, centiles, model diagnostics and aggregate summary figures) are included.
Figure files that plot individual test observations (the 935 catalogue centile plots, the main
curve-plus-point plots in Figures 3-6, and the worm plots of individual quantile residuals) are
withheld from this public archive to preserve participant privacy. They remain reproducible locally
from authorized data using the pipeline. The manuscript is maintained separately and is not part of
this archive.

## Citation

If you use this code, please cite the manuscript above and this repository:
<https://github.com/praveenmaths89/Normative-Data-Vald-For-All-tests>.
