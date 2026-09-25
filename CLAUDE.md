# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this repository is

This is a **manuscript repository, not an application**. It holds the LaTeX source, figures, tables and packaged PDFs for a paper submitted to the *Journal of Sports Sciences* (Taylor & Francis): age- and sex-specific GAMLSS centile curves for VALD ForceDecks jump tests. The statistical work itself ran elsewhere (Azure Databricks); what lives here is the exported pipeline source plus everything downstream of it.

There are no tests, no lint config and no package manifest. "Building" means compiling PDFs.

## Commands

All compile commands run from `JSS_Overleaf_Submission/`. pdfLaTeX only — there is no BibTeX/Biber step (references are typed by hand in `main.tex`).

```bash
cd JSS_Overleaf_Submission
pdflatex -jobname=manuscript_complete main.tex
pdflatex -jobname=manuscript_anonymized '\def\ANON{1}\input{main.tex}'
pdflatex -jobname=supplement_complete supplementary.tex
pdflatex -jobname=supplement_anonymized '\def\ANON{1}\input{supplementary.tex}'
pdflatex cover_letter.tex
pdflatex title_page.tex
pdflatex strobe_checklist.tex
```

Run each twice if page numbers or the PDF outline look stale. Compiling `main.tex` without `-jobname` produces `main.pdf` and overwrites `main.aux/.log` — harmless, but the submission artefacts are the `-jobname` outputs.

Regenerating derived assets (each script reads the deposited CSVs; none of them touch raw force-time data):

```bash
python3 JSS_Overleaf_Submission/supplementary/_make_supplement_tables.py   # STable_S1..S5 .tex extracts from the S*.csv files
python3 JSS_Overleaf_Submission/supp_figures/_make_supp_figures.py         # SFig_1–3 (cohort, validation, diagnostics)
python3 JSS_Overleaf_Submission/supp_figures/_make_reference_tables.py     # tables/table4.tex + supplementary/STable_S6.tex (+ their CSVs)
```

Each script resolves its paths from its own location, so it can be run from anywhere. Two things are easy to get wrong:

- `_make_supp_figures.py` also expects `../../All other files/_unpacked/excel/00_ATHLETES.csv` and `00_OVERALL.csv`, which are not in the repo; it will fail unless that export is restored.
- `_make_reference_tables.py` is what produces `tables/table4.tex` — the only `\input` in `main.tex`. It also writes `supplementary/STable_S6.tex`, which nothing includes; STable S6 reaches the submission only as the CSV in `JSS_Submission_Ready/supplementary_csv/`.

## How the pieces connect

```
Databricks notebook "Study A GAMLSS Centile Curve Pipeline" (id 877747649524395)
  → study_a_gamlss_pipeline.py.py            (read-only export of that notebook)
  → /Volumes/adb_forcedecks_eastus/gold/publication_outputs/   (Unity Catalog)
  → manuscript_package/                      (curated figures, tables, structure maps)
  → JSS_Overleaf_Submission/                 (LaTeX source — the working copy)
  → JSS_Submission_Ready/                    (frozen PDF set for the T&F portal)
```

**`study_a_gamlss_pipeline.py.py`** is a Databricks notebook export (`# COMMAND ----------` cell separators, `spark.table(...)`, `%pip`). It cannot run locally. It is the authority for every analysis constant: `VIABLE_COMBOS`/`MARGINAL_COMBOS`, per-combination `AGE_RANGES`, `DIST_CANDIDATES = [NO, GA, LN, WEI, BCCG, BCT]`, `GAIC_K = 3`, and `CENTILE_LEVELS` P3/P10/P25/P50/P75/P90/P97. Hand-written GAMLSS distribution classes sit on top of `pygam` splines for mu and sigma. If a number in the manuscript is questioned, check it here or in the deposited CSVs — never recompute it by hand.

**`JSS_Overleaf_Submission/`** is where all editing happens. `main.tex` is self-contained prose plus Tables 1–3 inline; only `tables/table4.tex` and the supplement's `supplementary/STable_*.tex` are `\input`. A single `\ifanon` switch (set by `\def\ANON{1}`) drives the anonymised variant: it strips authors/affiliations/emails and turns on `lineno`. Any identifying text you add must go inside that conditional.

**`JSS_Submission_Ready/`** is a snapshot, not a build target. Its `README.md` maps each file to its Taylor & Francis portal slot and records the portal declarations; refresh it by copying freshly compiled PDFs in.

**`spec.md`** (repo root) is the project's source of truth for state. It carries a dated change log of every revision phase (Phases 0–9, ending "SUBMISSION READY") and the audit findings behind them. Read it before starting work and append to the change log after a substantive change. Its "Quick Reference — Critical Line Ranges" table predates the rewrites and no longer matches `main.tex`; trust the change log, not the line map.

## Manuscript facts that recur

Keep these consistent — they appear in Abstract, Introduction, Methods, Results, Discussion and the supplement, and drifting values are the most common defect:

- 531 athletes (411 male, 120 female), 14 sports, 2,995 tests, 13 test-type/sex combinations, 928 metric-level models.
- Feasibility rule: `n_tests >= max(80, 5 × age range)` and `n_athletes >= 40` for viable; 75% of that with `n_athletes >= 20` for marginal. Female squat jump was excluded; female SLLAH is flagged marginal.
- Four headline constructs, in this canonical wording: countermovement jump height (impulse–momentum), drop-jump reactive strength index, single-leg peak power relative to body mass, single-leg drop-jump landing force. The other 920 models live in the supplement.
- Athlete counts are combination-specific and must never be summed to a total N.

## Gotchas

- **Figure file names do not match document figure numbers.** `figures/Figure_5_validation_summary.png` and `Figure_6_main_model_diagnostics.png` appear *first* in `main.tex`, so they render as Figures 1 and 2; `Figure_1.png`–`Figure_4.png` render as Figures 3–6. Text like "See Figure~3" refers to `Figure_1.png`.
- **Cross-references are hardcoded.** `\label{}`s exist but nothing uses `\ref{}` — every "Figure~N" and "Table~N" is literal text. Adding or reordering a float silently breaks the numbering in the prose.
- **`JSS_Overleaf_Submission/figures_new/` is junk.** Those eight `.png` files are HTML error pages from a failed download, all 49 KB. Nothing references them; do not wire them into the build.
- **Float placement.** Figures use `[tbp]` and tables `[!htbp]`; there are no `\FloatBarrier`s or negative `\vspace` hacks any more. The preamble sets `\topfraction`/`\floatpagefraction` etc. and vertically balances float-only pages (`\@fptop`/`\@fpbot` both `0pt plus 1fil`). Any change to text length moves floats — reopen the rendered pages and check for bottom-of-page gaps, not just a clean compile.
- **`supp_figures/` and `figures/` overlap.** `supp_figures/` holds ~925 generated panels (`SFIG_S2`–`S921`), of which none are included anywhere, plus the three `SFig_*` outputs of `_make_supp_figures.py` — and only `SFig_1_cohort_structure.png` is actually included in `supplementary.tex`. `SFig_2_validation_summary.png` and `SFig_3_main_model_diagnostics.png` are byte-identical to `figures/Figure_5_validation_summary.png` and `Figure_6_main_model_diagnostics.png`, i.e. the main paper's Figures 1 and 2. Regenerating them means copying the new files into `figures/` as well, or the two documents drift apart.
- **Figure resolution is not uniform.** `Figure_1.png`–`Figure_4.png` are 300 dpi (5924×1798, A/B panels already composed); `Figure_5`/`Figure_6` are still 200 dpi, despite spec.md Phase 9 recording a blanket 300 dpi upgrade. The eight `figures/MAIN_Figure_*.png` files are the 300 dpi single-panel sources copied from `manuscript_package/main_figures/`; `main.tex` does not reference them.
- **Almost nothing is tracked.** git holds 24 files: `main.tex`, `README.md`, `study_a_gamlss_pipeline.py.py` and `manuscript_package/`. The rest of `JSS_Overleaf_Submission/` (`supplementary.tex`, `cover_letter.tex`, `title_page.tex`, `strobe_checklist.tex`, every figure and table) and all of `JSS_Submission_Ready/` are untracked, so `git status` is permanently noisy and `git log` only tells you about `main.tex`. Check the working tree, not git history, for what changed.
- Compilation leaves `.aux/.log/.out` and the large PDFs in the working tree, alongside saved pdflatex transcripts (`compile_*.txt`) and `_extracted/` (text layers dumped from the compiled PDFs for word-count and anonymisation checks). Don't commit build noise.

## Editing conventions for the manuscript

- **Never alter a statistic while editing prose.** Rewrites are prose-only; after any section rewrite, verify every number, p-value, sample size and citation against the previous version.
- Results state facts; Discussion interprets them. Don't recite centile values in both.
- Match the established voice: active, no `×` symbols in prose, no internal data-engineering vocabulary (bronze/silver/gold, "gold table"), minimal sub-headings, no bulleted lists in the body sections.
- Show a rewritten section for approval before applying it to `main.tex`.
