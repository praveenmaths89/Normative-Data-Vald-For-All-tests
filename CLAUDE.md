# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this repository is

Two things that belong together: the **R analysis pipeline** that builds age- and sex-specific GAMLSS centile references for VALD ForceDecks jump tests, and the **LaTeX manuscript** reporting them, submitted to the *Journal of Sports Sciences*.

The analysis used to run on Azure Databricks in Python; it was rewritten in R in September 2026 and the Python version was deleted. Anything describing pyGAM, `manuscript_package/` or a feasibility rule is out of date.

## Commands

**Analysis** (from `R_pipeline/`, opened through `R_pipeline.Rproj`):

```bash
Rscript analysis.R            # the whole pipeline, ~5 h (catalogue is the bulk)
Rscript catalogue_figures.R   # a centile figure per catalogue model, ~7 min
Rscript publish_results.R     # copy shareable outputs into results/
Rscript swap_model.R          # refit one headline metric (edit the block at the top)
```

`analysis.R` runs top to bottom and is the only file that fits models. Settings sit in one block in section 0: `resume_from_saved` reuses a previous run's cross-validation and main models; `run_catalogue <- FALSE` fits only the eight headline models; `check_vald_for_new_data <- FALSE` skips the API.

**Manuscript** (from `JSS_Overleaf_Submission/`, pdfLaTeX only, references typed by hand):

```bash
pdflatex -jobname=manuscript_complete main.tex
pdflatex -jobname=manuscript_anonymized '\def\ANON{1}\input{main.tex}'
pdflatex -jobname=supplement_complete supplementary.tex
pdflatex cover_letter.tex && pdflatex title_page.tex && pdflatex strobe_checklist.tex
```

Run each twice if page numbers or the outline look stale.

## How the pieces connect

```
VALD API  →  R_pipeline/data/          (raw pulls, git-ignored: athlete records)
          →  analysis.R                (one script, sections 0-9)
          →  R_pipeline/outputs/       (everything, git-ignored)
          →  R_pipeline/results/       (shareable subset, tracked)
          →  JSS_Overleaf_Submission/  (LaTeX; tables/ and figures/ copied from results)
```

**`analysis.R` is the authority for every analysis constant.** If a number in the manuscript is questioned, check it there or in the CSVs under `results/tables/`, and never recompute it by hand.

**Settings that were decided, not inherited** — each is explained in a comment beside it:
- the spline basis (8 knot intervals) and the selection penalty (SBC) are chosen by athlete-level cross-validation in section 5a, scored by quantile loss with the one-standard-error rule;
- the tail parameter is constant and skewness takes 1–5 df from a grid, following WHO (2009);
- precision is measured by a 1,000-resample athlete bootstrap and judged against the CLSI 120-person reference sample (SE ≤ 0.152 at P3/P97);
- calibration uses a design-effect-corrected coverage test plus Q statistics;
- outliers are screened per Horn et al. (2001) and **listed, never deleted**;
- no minimum sample size is imposed: models that cannot be identified simply fail, and every model carries a CLSI label.

**`spec.md`** (repo root) is the project's source of truth for state, with a dated change log of every decision and the evidence behind it. Read it before starting work and append after a substantive change.

## Data protection

`R_pipeline/data/` and `R_pipeline/outputs/` are git-ignored because they hold athlete records obtained under a data-sharing agreement. `publish_results.R` copies only aggregate outputs into `results/`, withholding `flagged_outliers.csv` and every `.rds` (the model objects embed the analysis data with profile identifiers). **Never commit those, and never commit `.Renviron`, which holds the VALD credentials.**

## Manuscript facts that recur

Keep these consistent; drifting values are the most common defect.

- 530 athletes (410 male, 120 female), 14 sports, 3,256 jump tests, ages 7.9–58.9 y, 14 test-type/sex combinations.
- 1,115 variables modelled, **935 fitted**; 180 fall below the spline basis requirement. 619 meet the CLSI minimum of 120 athletes; the rest are labelled indicative.
- Coverage passes in 863/935 (92.3%); all seven centiles lie inside their binomial intervals in 833 (89.1%); Q statistics pass in 462 (49.4%).
- Male models meet the precision benchmark between about 11 and 24 y; **no female model meets it at any age**.
- Four headline constructs: countermovement jump height (impulse–momentum), drop-jump reactive strength index, single-leg peak power per kg, single-leg drop-jump landing force.
- Athlete counts are combination-specific and must never be summed.

## Gotchas

- **Cross-references are hardcoded.** `\label{}`s exist but nothing uses `\ref{}` — every "Figure~N" and "Table~N" is literal text. Adding or reordering a float silently breaks the prose.
- **Figure files now match their numbers** (`Figure_3_cmj_jump_height.pdf` is Figure 3). This was not true of the old set; ignore any instruction describing a mismatch.
- **Tables 1–4 are generated**, not hand-written: rows come from `results/tables/main/*.csv` via the generator in the scratchpad, and `tables/table4.tex` is `\input` by `main.tex`.
- **Parallel workers make gamlss 50–100× slower on this machine**, so the pipeline runs sequentially; the `plan(sequential)` calls are deliberate.
- **Supplementary tables are generated**: `python3 JSS_Overleaf_Submission/supplementary/_make_supplement_tables.py` builds `STable_S1..S12.tex` from `results/tables/supplementary/*.csv` (no numbers typed by hand). S1–S12 are continuous; S6 is the sensitivity analysis, written by `analysis.R` as `Table_S6_sensitivity_summary.csv`. Figures S1–S3 (cohort, observed vs fitted, worm plots) are the PDFs copied into `supp_figures/`.
- Compilation leaves `.aux/.log/.out` and PDFs in the working tree; these are git-ignored. Don't commit build noise.

## Editing conventions for the manuscript

- **Never alter a statistic while editing prose.** After any rewrite, verify every number, p-value, sample size and citation against `results/`.
- Results state facts; Discussion interprets them. Don't recite centile values in both.
- Match the established voice: active, reasons before decisions, no paragraph opening with a bare declarative or negation, no `×` symbols in prose, no internal data-engineering vocabulary, minimal sub-headings, no bulleted lists in body sections.
- Show a rewritten section for approval before applying it to `main.tex`.
