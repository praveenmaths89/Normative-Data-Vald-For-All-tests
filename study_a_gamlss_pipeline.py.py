# Databricks notebook source
# /// script
# [tool.databricks.environment]
# environment_version = "5"
# ///
# DBTITLE 1,Test Type × Sport × Gender — Sample Size Matrix
# MAGIC %sql
# MAGIC -- Sample size matrix: test_type × sport × gender
# MAGIC -- Same formula as Cell 2: n_required = GREATEST(80, ROUND(age_range_yrs * 5))
# MAGIC -- Purpose: shows why sport-level analysis is insufficient and pooling is needed
# MAGIC
# MAGIC WITH base AS (
# MAGIC   SELECT
# MAGIC     test_type,
# MAGIC     sport,
# MAGIC     gender,
# MAGIC     COUNT(*)                                        AS n_tests,
# MAGIC     COUNT(DISTINCT profile_id)                      AS n_athletes,
# MAGIC     ROUND(MIN(age_at_test), 1)                      AS min_age,
# MAGIC     ROUND(MAX(age_at_test), 1)                      AS max_age,
# MAGIC     ROUND(MAX(age_at_test) - MIN(age_at_test), 1)   AS age_range_yrs,
# MAGIC     ROUND(AVG(age_at_test), 1)                      AS mean_age
# MAGIC   FROM adb_forcedecks_eastus.gold.tests_clean
# MAGIC   WHERE gender IN ('Male', 'Female')
# MAGIC     AND age_at_test BETWEEN 6 AND 40
# MAGIC   GROUP BY test_type, sport, gender
# MAGIC   HAVING COUNT(*) >= 5
# MAGIC ),
# MAGIC with_threshold AS (
# MAGIC   SELECT *,
# MAGIC     GREATEST(80, ROUND(age_range_yrs * 5)) AS n_required
# MAGIC   FROM base
# MAGIC )
# MAGIC SELECT
# MAGIC   test_type,
# MAGIC   sport,
# MAGIC   gender,
# MAGIC   n_tests,
# MAGIC   n_athletes,
# MAGIC   min_age,
# MAGIC   max_age,
# MAGIC   age_range_yrs,
# MAGIC   mean_age,
# MAGIC   n_required,
# MAGIC   ROUND(n_tests * 100.0 / n_required, 0) AS pct_of_required,
# MAGIC   CASE
# MAGIC     WHEN n_tests >= n_required        AND n_athletes >= 40 THEN 'VIABLE'
# MAGIC     WHEN n_tests >= n_required * 0.75 AND n_athletes >= 20 THEN 'MARGINAL'
# MAGIC     ELSE 'INSUFFICIENT'
# MAGIC   END AS gamlss_feasibility
# MAGIC FROM with_threshold
# MAGIC ORDER BY
# MAGIC   CASE
# MAGIC     WHEN n_tests >= n_required        AND n_athletes >= 40 THEN 1
# MAGIC     WHEN n_tests >= n_required * 0.75 AND n_athletes >= 20 THEN 2
# MAGIC     ELSE 3
# MAGIC   END,
# MAGIC   n_tests DESC

# COMMAND ----------

# DBTITLE 1,Test Type × Gender — Pooled (All Sports)
# MAGIC %sql
# MAGIC -- Pool ALL sports — mirror the approach in the published DJ paper
# MAGIC --
# MAGIC -- Sample size formula (Cole & Green 1992 / Rigby & Stasinopoulos 2005):
# MAGIC --   n_required = GREATEST(80, ROUND(age_range_yrs * 5))
# MAGIC --   Rule: ~5 observations per year of the modelled age range ensures
# MAGIC --   adequate data density for stable GAMLSS-BCCG centile curve fitting.
# MAGIC --
# MAGIC -- Feasibility tiers:
# MAGIC --   VIABLE      : n_tests >= n_required  AND  n_athletes >= 40
# MAGIC --   MARGINAL    : n_tests >= n_required * 0.75  AND  n_athletes >= 20
# MAGIC --   INSUFFICIENT: below MARGINAL
# MAGIC
# MAGIC WITH base AS (
# MAGIC   SELECT
# MAGIC     test_type,
# MAGIC     gender,
# MAGIC     COUNT(*)                                        AS n_tests,
# MAGIC     COUNT(DISTINCT profile_id)                      AS n_athletes,
# MAGIC     COUNT(DISTINCT sport)                           AS n_sports,
# MAGIC     ROUND(MIN(age_at_test), 1)                      AS min_age,
# MAGIC     ROUND(MAX(age_at_test), 1)                      AS max_age,
# MAGIC     ROUND(MAX(age_at_test) - MIN(age_at_test), 1)   AS age_range_yrs,
# MAGIC     ROUND(AVG(age_at_test), 1)                      AS mean_age,
# MAGIC     ROUND(PERCENTILE(age_at_test, 0.25), 1)         AS p25_age,
# MAGIC     ROUND(PERCENTILE(age_at_test, 0.75), 1)         AS p75_age
# MAGIC   FROM adb_forcedecks_eastus.gold.tests_clean
# MAGIC   WHERE gender IN ('Male', 'Female')
# MAGIC     AND age_at_test BETWEEN 6 AND 40
# MAGIC   GROUP BY test_type, gender
# MAGIC   HAVING COUNT(*) >= 10
# MAGIC ),
# MAGIC with_threshold AS (
# MAGIC   SELECT *,
# MAGIC     -- Established formula: 5 obs per year of age range, hard floor of 80
# MAGIC     GREATEST(80, ROUND(age_range_yrs * 5)) AS n_required
# MAGIC   FROM base
# MAGIC )
# MAGIC SELECT
# MAGIC   test_type,
# MAGIC   gender,
# MAGIC   n_tests,
# MAGIC   n_athletes,
# MAGIC   n_sports,
# MAGIC   min_age,
# MAGIC   max_age,
# MAGIC   age_range_yrs,
# MAGIC   mean_age,
# MAGIC   p25_age,
# MAGIC   p75_age,
# MAGIC   n_required,
# MAGIC   ROUND(n_tests * 100.0 / n_required, 0) AS pct_of_required,
# MAGIC   CASE
# MAGIC     WHEN n_tests >= n_required     AND n_athletes >= 40 THEN 'VIABLE'
# MAGIC     WHEN n_tests >= n_required * 0.75 AND n_athletes >= 20 THEN 'MARGINAL'
# MAGIC     ELSE 'INSUFFICIENT'
# MAGIC   END AS gamlss_feasibility
# MAGIC FROM with_threshold
# MAGIC ORDER BY
# MAGIC   CASE
# MAGIC     WHEN n_tests >= n_required        AND n_athletes >= 40 THEN 1
# MAGIC     WHEN n_tests >= n_required * 0.75 AND n_athletes >= 20 THEN 2
# MAGIC     ELSE 3
# MAGIC   END,
# MAGIC   n_tests DESC

# COMMAND ----------

# DBTITLE 1,Observations by Age Band — VIABLE & MARGINAL Combinations
# MAGIC %sql
# MAGIC -- Per-age-band observation counts for all VIABLE + MARGINAL combinations
# MAGIC -- Mirrors Table 1 from the published DJ paper
# MAGIC -- Helps identify sparse age windows that may cause GAMLSS instability
# MAGIC
# MAGIC SELECT
# MAGIC   test_type,
# MAGIC   gender,
# MAGIC   COUNT(*)                                                          AS n_total,
# MAGIC   COUNT(DISTINCT profile_id)                                        AS n_athletes,
# MAGIC   SUM(CASE WHEN age_at_test BETWEEN  6 AND  9 THEN 1 ELSE 0 END)   AS age_6_9,
# MAGIC   SUM(CASE WHEN age_at_test BETWEEN 10 AND 11 THEN 1 ELSE 0 END)   AS age_10_11,
# MAGIC   SUM(CASE WHEN age_at_test BETWEEN 12 AND 13 THEN 1 ELSE 0 END)   AS age_12_13,
# MAGIC   SUM(CASE WHEN age_at_test BETWEEN 14 AND 15 THEN 1 ELSE 0 END)   AS age_14_15,
# MAGIC   SUM(CASE WHEN age_at_test BETWEEN 16 AND 17 THEN 1 ELSE 0 END)   AS age_16_17,
# MAGIC   SUM(CASE WHEN age_at_test BETWEEN 18 AND 21 THEN 1 ELSE 0 END)   AS age_18_21,
# MAGIC   SUM(CASE WHEN age_at_test > 21              THEN 1 ELSE 0 END)   AS age_22_plus,
# MAGIC   -- Flag age bands with < 5 observations (GAMLSS may be unstable there)
# MAGIC   CONCAT_WS(', ',
# MAGIC     CASE WHEN SUM(CASE WHEN age_at_test BETWEEN  6 AND  9 THEN 1 ELSE 0 END) < 5 AND MIN(age_at_test) < 10 THEN '6-9' END,
# MAGIC     CASE WHEN SUM(CASE WHEN age_at_test BETWEEN 10 AND 11 THEN 1 ELSE 0 END) < 5 THEN '10-11' END,
# MAGIC     CASE WHEN SUM(CASE WHEN age_at_test BETWEEN 12 AND 13 THEN 1 ELSE 0 END) < 5 THEN '12-13' END,
# MAGIC     CASE WHEN SUM(CASE WHEN age_at_test BETWEEN 14 AND 15 THEN 1 ELSE 0 END) < 5 THEN '14-15' END,
# MAGIC     CASE WHEN SUM(CASE WHEN age_at_test BETWEEN 16 AND 17 THEN 1 ELSE 0 END) < 5 THEN '16-17' END,
# MAGIC     CASE WHEN SUM(CASE WHEN age_at_test BETWEEN 18 AND 21 THEN 1 ELSE 0 END) < 5 THEN '18-21' END,
# MAGIC     CASE WHEN SUM(CASE WHEN age_at_test > 21              THEN 1 ELSE 0 END) < 5 THEN '22+' END
# MAGIC   ) AS sparse_age_bands
# MAGIC FROM adb_forcedecks_eastus.gold.tests_clean
# MAGIC WHERE gender IN ('Male', 'Female')
# MAGIC   AND age_at_test BETWEEN 6 AND 40
# MAGIC   AND test_type IN (
# MAGIC     'CMJ', 'Drop Jump', 'Single-Leg Jump', 'SLLAH',
# MAGIC     'Squat Jump', 'SLHAR', 'SLDJ'
# MAGIC   )
# MAGIC GROUP BY test_type, gender
# MAGIC ORDER BY
# MAGIC   CASE test_type
# MAGIC     WHEN 'CMJ'             THEN 1
# MAGIC     WHEN 'Drop Jump'       THEN 2
# MAGIC     WHEN 'Single-Leg Jump' THEN 3
# MAGIC     WHEN 'SLLAH'           THEN 4
# MAGIC     WHEN 'Squat Jump'      THEN 5
# MAGIC     WHEN 'SLHAR'           THEN 6
# MAGIC     WHEN 'SLDJ'            THEN 7
# MAGIC   END,
# MAGIC   gender DESC

# COMMAND ----------

# DBTITLE 1,Study A — Full Pipeline Header
# MAGIC %md
# MAGIC # Study A: Multi-Test GAMLSS Centile Curve Pipeline
# MAGIC
# MAGIC **Goal:** Build sex-specific, age-specific normative centile curves for all viable ForceDecks jump-test combinations using one reproducible notebook.
# MAGIC
# MAGIC **Positioning:** This notebook is structured for a journal paper, not just for exploration. Each section has a narrow purpose: define the cohort, clean variables, inspect shapes, fit candidate families, validate fitted models, generate publication plots, and save outputs.
# MAGIC
# MAGIC **Current analytical scope**
# MAGIC * All sports pooled within each viable `test_type × gender` combination
# MAGIC * Age trimmed to empirically supported ranges from the age-band feasibility checks
# MAGIC * Variables retained only when missingness is acceptable and sample size is adequate
# MAGIC * Candidate families: `NO`, `GA`, `LN`, `WEI`, `BCCG`, `BCT`
# MAGIC * Main outputs: P3, P10, P25, P50, P75, P90, P97 centile tables plus model-validation summaries
# MAGIC
# MAGIC | Section | Purpose | Main deliverable |
# MAGIC | --- | --- | --- |
# MAGIC | Feasibility | Justify pooled combinations and trimmed age ranges | Viable / marginal cohorts |
# MAGIC | Data preparation | Load, filter, winsorise, retain usable variables | `data_by_combo`, `vars_by_combo` |
# MAGIC | Exploratory review | Check variable shapes and age trends | Histograms, scatter plots, missingness map |
# MAGIC | Distribution selection | Fit candidate families and compare penalized fit | Best family per variable |
# MAGIC | Centile fitting | Generate age-grid centile tables | `results_all`, `dist_log_df` |
# MAGIC | Validation | Check calibration, residual shape, and centile behavior | `val_df`, fit tiers |
# MAGIC | Publication output | Representative figures and saved Delta tables | Tables + charts for the paper |
# MAGIC
# MAGIC **Paper principle:** every major methodological choice should be justified by either (1) a feasibility table, (2) a model-comparison table, or (3) a validation diagnostic. That is the standard we want this notebook to meet.

# COMMAND ----------

# DBTITLE 1,Setup — Install & Imports
# MAGIC %pip install pygam tqdm --quiet

# COMMAND ----------

# DBTITLE 1,Imports & Configuration
import warnings
import numpy as np
import pandas as pd
import matplotlib.pyplot as plt
import matplotlib.cm as cm
import seaborn as sns
from scipy import stats, optimize
from pygam import LinearGAM, s
from tqdm.auto import tqdm

sns.set_theme(style="whitegrid", context="notebook")
plt.rcParams["figure.dpi"] = 120

# ── Catalog ──────────────────────────────────────────────────────────────────
CATALOG = "adb_forcedecks_eastus"

# ── VIABLE + MARGINAL combos from Cell 2 analysis ────────────────────────────
VIABLE_COMBOS = [
    ("CMJ",             "Male"),
    ("CMJ",             "Female"),
    ("Drop Jump",       "Male"),
    ("Drop Jump",       "Female"),
    ("Single-Leg Jump", "Male"),
    ("Single-Leg Jump", "Female"),
    ("SLLAH",           "Male"),
    ("SLLAH",           "Female"),   # MARGINAL — 96% of required
    ("Squat Jump",      "Male"),
    ("SLHAR",           "Male"),
    ("SLHAR",           "Female"),
    ("SLDJ",            "Male"),
    ("SLDJ",            "Female"),
]

MARGINAL_COMBOS = {("SLLAH", "Female")}  # flag in outputs

# ── Age range per combo (trim sparse tails from Cell 3) ──────────────────────
AGE_RANGES = {
    ("CMJ",             "Male"):   (10, 38),
    ("CMJ",             "Female"): (10, 32),
    ("Drop Jump",       "Male"):   (10, 37),
    ("Drop Jump",       "Female"): (10, 31),
    ("Single-Leg Jump", "Male"):   (10, 37),
    ("Single-Leg Jump", "Female"): (10, 29),
    ("SLLAH",           "Male"):   (10, 37),
    ("SLLAH",           "Female"): (10, 32),
    ("Squat Jump",      "Male"):   (10, 37),
    ("SLHAR",           "Male"):   (10, 34),
    ("SLHAR",           "Female"): (10, 23),
    ("SLDJ",            "Male"):   (10, 34),
    ("SLDJ",            "Female"): (10, 23),
}

# ── Centile levels (mirrors published DJ paper) ───────────────────────────────
CENTILE_LEVELS = [0.03, 0.10, 0.25, 0.50, 0.75, 0.90, 0.97]
CENTILE_LABELS = ["P3", "P10", "P25", "P50", "P75", "P90", "P97"]

# ── Variable quality threshold ────────────────────────────────────────────────
MAX_MISS_PCT  = 0.20   # drop variable if >20% missing within combo
MIN_OBS_VAR   = 30     # drop variable if fewer than 30 valid rows
MIN_POSITIVE  = True   # require all values > 0 (ForceDecks metrics)

# ── GAMLSS distribution candidates & GAIC penalty ────────────────────────────
# Candidates mirror R gamlss: NO, GA, LN, WEI = 2-param; BCCG, BCT = 3/4-param
DIST_CANDIDATES = ["NO", "GA", "LN", "WEI", "BCCG", "BCT"]
GAIC_K = 3  # recommended penalty for centile curve selection (Rigby & Stasinopoulos 2005)

print("Configuration loaded.")
print(f"Combos: {len(VIABLE_COMBOS)}  |  Centile levels: {CENTILE_LABELS}")
print(f"Distribution candidates: {DIST_CANDIDATES}  |  GAIC k={GAIC_K}")

# COMMAND ----------

# DBTITLE 1,Data Load — Spark → Pandas
import pyspark.sql.functions as F

test_types = list({c[0] for c in VIABLE_COMBOS})

df_raw = (
    spark.table(f"{CATALOG}.gold.tests_clean")
    .filter(F.col("gender").isin(["Male", "Female"]))
    .filter(F.col("test_type").isin(test_types))
    .filter(F.col("age_at_test").between(6, 40))
    .coalesce(1)
    .toPandas()
)

ID_COLS = [
    "profile_id", "athlete_name", "given_name", "family_name",
    "sport", "gender", "test_type", "test_date", "test_year", "test_month",
    "n_tests_that_day", "days_since_prev", "date_of_birth",
    "age_at_test", "age_band", "height_cm", "body_mass_kg", "bmi", "has_demographics"
]
METRIC_COLS = [c for c in df_raw.columns if c not in set(ID_COLS)]

print(f"Loaded  : {len(df_raw):,} rows | {df_raw['profile_id'].nunique():,} athletes")
print(f"Metrics : {len(METRIC_COLS)} columns")
print(f"Test types: {df_raw['test_type'].unique().tolist()}")

# COMMAND ----------

# DBTITLE 1,Data Cleaning — Winsorise, Age Filter, Variable Selection
def clean_combo(df, test_type, gender,
                max_miss=MAX_MISS_PCT, min_obs=MIN_OBS_VAR):
    """
    For one test_type × gender combination:
      1. Apply age range from AGE_RANGES
      2. Select variables with < max_miss missingness
      3. Winsorise selected variables at 1st–99th percentile
      4. Drop rows with nulls in any selected variable

    Returns
    -------
    sub       : cleaned pd.DataFrame (all ID cols + selected metric cols)
    good_vars : list of metric column names that passed the quality filter
    """
    min_age, max_age = AGE_RANGES[(test_type, gender)]
    mask = (
        (df["test_type"] == test_type) &
        (df["gender"]    == gender) &
        (df["age_at_test"].between(min_age, max_age))
    )
    sub = df[mask].copy()

    # ── Variable selection ───────────────────────────────────────────────────
    miss_pct  = sub[METRIC_COLS].isna().mean()
    good_vars = miss_pct[miss_pct <= max_miss].index.tolist()

    # Keep only variables with MIN_OBS_VAR valid values
    good_vars = [v for v in good_vars
                 if sub[v].notna().sum() >= min_obs]

    # Require all values positive (ForceDecks biomechanical metrics)
    if MIN_POSITIVE:
        good_vars = [v for v in good_vars
                     if (sub[v].dropna() > 0).all()]

    # ── Winsorise at 1st–99th percentile ────────────────────────────────────
    for col in good_vars:
        lo, hi = sub[col].quantile([0.01, 0.99])
        sub[col] = sub[col].clip(lo, hi)

    return sub[ID_COLS + good_vars], good_vars


# Run for all combos
data_by_combo = {}
vars_by_combo = {}

for test_type, gender in VIABLE_COMBOS:
    sub, gv = clean_combo(df_raw, test_type, gender)
    data_by_combo[(test_type, gender)] = sub
    vars_by_combo[(test_type, gender)] = gv
    flag = " [MARGINAL]" if (test_type, gender) in MARGINAL_COMBOS else ""
    print(f"{test_type:20s} {gender:6s}{flag:12s}  "
          f"n={len(sub):4d}  variables={len(gv)}")

# COMMAND ----------

# DBTITLE 1,EDA — Distributions, Age Scatter, Missingness
# ── Grid layout ──────────────────────────────────────────────────────────────
NCOLS = 6   # variables per row in each grid figure


def _make_grid(n_vars, ncols=NCOLS):
    """Return (fig, axes_flat) for a grid of n_vars subplots."""
    nrows = max(1, int(np.ceil(n_vars / ncols)))
    fig, axes = plt.subplots(nrows, ncols, figsize=(ncols * 3, nrows * 2.8))
    axes_flat = np.array(axes).flatten()
    return fig, axes_flat


def plot_all_distributions(test_type, gender):
    """Histogram + KDE for EVERY variable that passed cleaning."""
    sub  = data_by_combo[(test_type, gender)]
    good = vars_by_combo[(test_type, gender)]
    if not good:
        return

    fig, axes = _make_grid(len(good))
    for j, var in enumerate(good):
        ax   = axes[j]
        vals = sub[var].dropna()
        ax.hist(vals, bins=25, alpha=0.65, color="steelblue",
                edgecolor="k", linewidth=0.3, density=True)
        try:
            vals.plot.kde(ax=ax, color="navy", linewidth=1.2)
        except Exception:
            pass
        ax.set_title(var.replace("_", " ")[:28], fontsize=6)
        ax.tick_params(labelsize=5)
        ax.set_xlabel("", fontsize=0)

    for j in range(len(good), len(axes)):
        axes[j].set_visible(False)

    flag = " [MARGINAL]" if (test_type, gender) in MARGINAL_COMBOS else ""
    fig.suptitle(
        f"{test_type} — {gender}{flag}  |  Distributions  "
        f"(n={len(sub)}, vars={len(good)})",
        fontsize=10, y=1.005
    )
    plt.tight_layout()
    plt.show()


def plot_all_age_scatter(test_type, gender):
    """Age scatter + rolling-median trend for EVERY variable that passed cleaning."""
    sub  = data_by_combo[(test_type, gender)]
    good = vars_by_combo[(test_type, gender)]
    if not good:
        return

    fig, axes = _make_grid(len(good))
    for j, var in enumerate(good):
        ax    = axes[j]
        mask  = sub[var].notna()
        age_v = sub.loc[mask, "age_at_test"].values
        y_v   = sub.loc[mask, var].values
        ax.scatter(age_v, y_v, s=5, alpha=0.3, color="coral", linewidths=0)
        # Rolling-median trend (window=30 obs, centred)
        tmp = pd.DataFrame({"a": age_v, "y": y_v}).sort_values("a")
        rm  = tmp.set_index("a")["y"].rolling(window=30, min_periods=5, center=True).median()
        ax.plot(rm.index, rm.values, color="#8b0000", linewidth=1.4)
        ax.set_title(var.replace("_", " ")[:28], fontsize=6)
        ax.set_xlabel("Age", fontsize=5)
        ax.tick_params(labelsize=5)

    for j in range(len(good), len(axes)):
        axes[j].set_visible(False)

    flag = " [MARGINAL]" if (test_type, gender) in MARGINAL_COMBOS else ""
    fig.suptitle(
        f"{test_type} — {gender}{flag}  |  Age vs Variable  "
        f"(n={len(sub)}, vars={len(good)})",
        fontsize=10, y=1.005
    )
    plt.tight_layout()
    plt.show()


# ── Missingness heatmap ───────────────────────────────────────────────────────
# Pre-compute METRIC_COLS once (fixes SCPAP001: avoid .columns inside loop)
_metric_set = set(METRIC_COLS)   # already built in Data Load cell

def missingness_heatmap():
    rows = []
    for (tt, g) in VIABLE_COMBOS:
        sub  = data_by_combo[(tt, g)]
        good = vars_by_combo[(tt, g)]
        # Use pre-selected good vars only — avoids redundant column inspection
        miss = sub[good].isna().mean().mul(100).round(1)
        rows.append({"combo": f"{tt}\n{g}", **miss.to_dict()})
    mdf = pd.DataFrame(rows).set_index("combo").fillna(0)
    # Keep columns with any missingness
    mdf = mdf.loc[:, (mdf > 0).any()]
    if mdf.empty:
        print("All selected variables are complete — no missingness to plot.")
        return
    fig, ax = plt.subplots(figsize=(max(14, len(mdf.columns) * 0.35), 5))
    sns.heatmap(mdf, cmap="YlOrRd", vmin=0, vmax=20,
                ax=ax, linewidths=0.2, cbar_kws={"label": "% missing"})
    ax.set_title("Residual Missingness Among Selected Variables (%)")
    plt.xticks(fontsize=6, rotation=90)
    plt.tight_layout()
    plt.show()




# COMMAND ----------

# DBTITLE 1,EDA Run Notes
# MAGIC %md
# MAGIC ### EDA run
# MAGIC This execution cell is intentionally separate from the helper-function cell above. It keeps the notebook easier to read: first define the plotting utilities, then run the full exploratory pass only when needed.

# COMMAND ----------

# DBTITLE 1,Run EDA for All Viable Combinations
for tt, g in VIABLE_COMBOS:
    n_vars = len(vars_by_combo[(tt, g)])
    flag   = " [MARGINAL]" if (tt, g) in MARGINAL_COMBOS else ""
    print(f"\n{'─'*60}")
    print(f"{tt}  {g}{flag}  →  {n_vars} variables")
    plot_all_distributions(tt, g)
    plot_all_age_scatter(tt, g)

missingness_heatmap()

# COMMAND ----------

# DBTITLE 1,GAMLSS Distribution Framework — NO, GA, LN, WEI, BCCG, BCT
"""
Python implementation of the GAMLSS distribution families used in this study.
Mirrors the R gamlss package (Rigby & Stasinopoulos 2005).

Each class exposes:
  .name        : string label
  .n_params    : number of distribution parameters
  .logpdf()    : log-probability density
  .centile()   : quantile function (inverse CDF)
  .fit_sigma() : how sigma is parameterised

Age smoothing is handled externally via pygam.LinearGAM.
"""


class NO_dist:
    """Normal — 2 params: mu (mean), sigma (SD)"""
    name, n_params, needs_positive = "NO", 2, False

    @staticmethod
    def logpdf(y, mu, sigma):
        return stats.norm.logpdf(y, loc=mu, scale=np.maximum(sigma, 1e-8))

    @staticmethod
    def centile(p, mu, sigma):
        return stats.norm.ppf(p, loc=mu, scale=np.maximum(sigma, 1e-8))


class LO_dist:
    """Logistic — 2 params: mu (location), sigma (scale)"""
    name, n_params, needs_positive = "LO", 2, False

    @staticmethod
    def logpdf(y, mu, sigma):
        return stats.logistic.logpdf(y, loc=mu, scale=np.maximum(sigma, 1e-8))

    @staticmethod
    def centile(p, mu, sigma):
        return stats.logistic.ppf(p, loc=mu, scale=np.maximum(sigma, 1e-8))


class GA_dist:
    """Gamma — 2 params: mu (mean), sigma (CV)"""
    name, n_params, needs_positive = "GA", 2, True

    @staticmethod
    def _shape_scale(mu, sigma):
        mu    = np.maximum(mu,    1e-8)
        sigma = np.maximum(sigma, 1e-8)
        shape = 1.0 / sigma**2
        scale = mu * sigma**2
        return shape, scale

    @classmethod
    def logpdf(cls, y, mu, sigma):
        shape, scale = cls._shape_scale(mu, sigma)
        return stats.gamma.logpdf(y, a=shape, scale=scale)

    @classmethod
    def centile(cls, p, mu, sigma):
        shape, scale = cls._shape_scale(mu, sigma)
        return stats.gamma.ppf(p, a=shape, scale=scale)


class LN_dist:
    """Log-Normal — 2 params: mu (median), sigma (log-scale SD)"""
    name, n_params, needs_positive = "LN", 2, True

    @staticmethod
    def logpdf(y, mu, sigma):
        return stats.lognorm.logpdf(y, s=np.maximum(sigma, 1e-8), scale=np.maximum(mu, 1e-8))

    @staticmethod
    def centile(p, mu, sigma):
        return stats.lognorm.ppf(p, s=np.maximum(sigma, 1e-8), scale=np.maximum(mu, 1e-8))


class WEI_dist:
    """Weibull — 2 params: mu (scale), sigma (shape)"""
    name, n_params, needs_positive = "WEI", 2, True

    @staticmethod
    def logpdf(y, mu, sigma):
        return stats.weibull_min.logpdf(y, c=np.maximum(sigma, 0.1), scale=np.maximum(mu, 1e-8))

    @staticmethod
    def centile(p, mu, sigma):
        return stats.weibull_min.ppf(p, c=np.maximum(sigma, 0.1), scale=np.maximum(mu, 1e-8))


class BCCG_dist:
    """
    Box-Cox Cole & Green — 3 params: mu (median), sigma (CV), nu (power/skewness)
    Reference: Cole & Green (1992), Rigby & Stasinopoulos (2005)
    This is the distribution used in the published Drop Jump centile paper.
    """
    name, n_params, needs_positive = "BCCG", 3, True

    @staticmethod
    def z_score(y, mu, sigma, nu):
        mu    = np.maximum(mu, 1e-8)
        sigma = np.maximum(sigma, 1e-8)
        ratio = y / mu
        nu_safe = np.where(np.abs(nu) > 1e-6, nu, np.sign(nu + 1e-15) * 1e-6)
        return (np.power(np.maximum(ratio, 1e-10), nu_safe) - 1.0) / (nu_safe * sigma)

    @staticmethod
    def logpdf(y, mu, sigma, nu):
        mu    = np.maximum(mu,    1e-8)
        sigma = np.maximum(sigma, 1e-8)
        z     = BCCG_dist.z_score(y, mu, sigma, nu)
        # Normalising constant for truncated normal
        denom = np.log(stats.norm.cdf(1.0 / (np.maximum(np.abs(nu), 1e-6) * sigma)))
        return (
            stats.norm.logpdf(z)
            + (nu - 1.0) * np.log(np.maximum(y, 1e-10))
            - nu * np.log(mu)
            - np.log(sigma)
            - denom
        )

    @staticmethod
    def centile(p, mu, sigma, nu):
        mu    = np.maximum(mu,    1e-8)
        sigma = np.maximum(sigma, 1e-8)
        # Correct quantile accounting for truncation
        upper_cdf = stats.norm.cdf(1.0 / (np.maximum(np.abs(nu), 1e-6) * sigma))
        z_p = stats.norm.ppf(p * upper_cdf)
        # Guard overflow: np.where evaluates both branches, so use errstate
        nu_s  = np.where(np.abs(nu) > 1e-6, nu, np.sign(nu + 1e-15) * 1e-6)
        inner = np.clip(1.0 + nu_s * sigma * z_p, 1e-10, 1e6)
        with np.errstate(over="ignore", invalid="ignore"):
            power_branch = mu * inner ** (1.0 / nu_s)
        log_branch = mu * np.exp(np.clip(sigma * z_p, -500, 500))
        result = np.where(np.abs(nu) > 1e-6, power_branch, log_branch)
        return np.clip(np.where(np.isfinite(result), result, 1e7), 1e-8, 1e7)


class BCT_dist:
    """
    Box-Cox t — 4 params: mu, sigma, nu (power), tau (df of t-distribution)
    Heavier tails than BCCG; better for data with outliers.
    """
    name, n_params, needs_positive = "BCT", 4, True

    @staticmethod
    def z_score(y, mu, sigma, nu):
        return BCCG_dist.z_score(y, mu, sigma, nu)  # same transform

    @staticmethod
    def logpdf(y, mu, sigma, nu, tau):
        z     = BCT_dist.z_score(y, mu, sigma, nu)
        tau   = np.maximum(tau, 2.01)  # df > 2 ensures finite variance
        sigma = np.maximum(sigma, 1e-8)
        return (
            stats.t.logpdf(z, df=tau)
            + (nu - 1.0) * np.log(np.maximum(y, 1e-10))
            - nu * np.log(np.maximum(mu, 1e-8))
            - np.log(sigma)
        )

    @staticmethod
    def centile(p, mu, sigma, nu, tau):
        mu    = np.maximum(mu,    1e-8)
        sigma = np.maximum(sigma, 1e-8)
        tau   = np.maximum(tau, 2.01)
        z_p   = stats.t.ppf(p, df=tau)
        # Guard overflow: np.where evaluates both branches, so use errstate
        nu_s  = np.where(np.abs(nu) > 1e-6, nu, np.sign(nu + 1e-15) * 1e-6)
        inner = np.clip(1.0 + nu_s * sigma * z_p, 1e-10, 1e6)
        with np.errstate(over="ignore", invalid="ignore"):
            power_branch = mu * inner ** (1.0 / nu_s)
        log_branch = mu * np.exp(np.clip(sigma * z_p, -500, 500))
        result = np.where(np.abs(nu) > 1e-6, power_branch, log_branch)
        return np.clip(np.where(np.isfinite(result), result, 1e7), 1e-8, 1e7)


# Registry
DIST_MAP = {
    "NO":   NO_dist,
    "LO":   LO_dist,
    "GA":   GA_dist,
    "LN":   LN_dist,
    "WEI":  WEI_dist,
    "BCCG": BCCG_dist,
    "BCT":  BCT_dist,
}

print("Distribution framework loaded:", list(DIST_MAP.keys()))
print("3-param: BCCG (Box-Cox Cole & Green)")
print("4-param: BCT  (Box-Cox t — heavier tails)")

# COMMAND ----------

# DBTITLE 1,Distribution Selection — Fit All Candidates, Rank by GAIC(k=3)
"""
For each candidate distribution, fit a GAMLSS model:
  - mu(age)    : penalised cubic B-spline  via pygam.LinearGAM
  - sigma(age) : penalised cubic B-spline  via pygam.LinearGAM
  - nu, tau    : estimated as global constants (scalar)

Model selection: GAIC(k=3) = -2 * loglik  +  k * effective_df
k=3 is recommended for centile curve selection (Rigby & Stasinopoulos 2005).
"""

# ── Spline configuration ──────────────────────────────────────────────────────
N_SPLINES_MU    = 10   # more df for location curve
N_SPLINES_SIGMA = 6    # fewer df for dispersion curve


def _gam_edf(gam_model):
    """Effective degrees of freedom for a fitted pygam model."""
    return float(gam_model.statistics_.get("edof", gam_model.statistics_.get("n_coeffs", 5)))


def _fit_mu_sigma_splines(age, y, dist_class, n_sp_mu=N_SPLINES_MU, n_sp_sigma=N_SPLINES_SIGMA):
    """
    Fit smooth age splines for mu and sigma.
    Returns (gam_mu, gam_sigma, mu_hat, sigma_hat).
    """
    age2d = age.reshape(-1, 1)

    # ── mu (location) ─────────────────────────────────────────────────────────
    # Fit on log scale for positive distributions; raw scale for NO/LO
    if dist_class.needs_positive:
        gam_mu = LinearGAM(s(0, n_splines=n_sp_mu, spline_order=3)).fit(age2d, np.log(y))
        mu_hat = np.exp(gam_mu.predict(age2d))
    else:
        gam_mu = LinearGAM(s(0, n_splines=n_sp_mu, spline_order=3)).fit(age2d, y)
        mu_hat = gam_mu.predict(age2d)

    # ── sigma (dispersion) ────────────────────────────────────────────────────
    # Residuals on the scale of the distribution
    if dist_class.needs_positive:
        resid = np.log(np.maximum(y / np.maximum(mu_hat, 1e-8), 1e-10))
    else:
        resid = y - mu_hat

    # FIXED: fit smooth E[resid²|age] and take square root (method-of-moments RMS).
    # The previous log|resid| proxy (geometric mean) underestimates sigma ~12%
    # because E[exp(mean(log|Z|))] < E[|Z|] by Jensen’s inequality for skewed Z.
    gam_var   = LinearGAM(s(0, n_splines=n_sp_sigma, spline_order=3)).fit(age2d, resid ** 2)
    sigma_hat = np.maximum(np.sqrt(np.maximum(gam_var.predict(age2d), 1e-8)), 1e-4)
    # Store sigma on log scale so downstream exp(gam_sigma.predict()) works correctly
    gam_sigma = LinearGAM(s(0, n_splines=n_sp_sigma, spline_order=3)).fit(
        age2d, np.log(sigma_hat)
    )
    return gam_mu, gam_sigma, mu_hat, sigma_hat


def _fit_bccg(age, y, n_rs_iter=2):
    """
    Fit BCCG with n_rs_iter RS-style sigma correction iterations.
    After optimising nu, z² should have mean ≈1; we smooth z² vs age and
    scale sigma by sqrt(smooth(z²)) until convergence.
    """
    age2d  = age.reshape(-1, 1)
    gam_mu, gam_sigma, mu_hat, sigma_hat = _fit_mu_sigma_splines(age, y, BCCG_dist)
    nu_hat = 0.5

    for it in range(n_rs_iter + 1):
        def neg_ll(nu_arr):
            ll = BCCG_dist.logpdf(y, mu_hat, sigma_hat, nu_arr[0])
            return -np.nansum(ll[np.isfinite(ll)])
        opt    = optimize.minimize(neg_ll, x0=[nu_hat], method="Nelder-Mead",
                                    options={"xatol": 1e-3, "fatol": 1e-3, "maxiter": 300})
        nu_hat = opt.x[0]

        if it < n_rs_iter:          # RS sigma update: scale by sqrt(smooth z²)
            z      = BCCG_dist.z_score(y, mu_hat, sigma_hat, nu_hat)
            gam_z2 = LinearGAM(s(0, n_splines=N_SPLINES_SIGMA, spline_order=3)).fit(
                age2d, np.minimum(z ** 2, 25))
            var_corr  = np.maximum(gam_z2.predict(age2d), 0.25)
            sigma_hat = np.maximum(sigma_hat * np.sqrt(var_corr), 1e-4)
            gam_sigma = LinearGAM(s(0, n_splines=N_SPLINES_SIGMA, spline_order=3)).fit(
                age2d, np.log(sigma_hat))

    ll  = np.sum(BCCG_dist.logpdf(y, mu_hat, sigma_hat, nu_hat))
    edf = _gam_edf(gam_mu) + _gam_edf(gam_sigma) + 1
    return gam_mu, gam_sigma, nu_hat, None, ll, edf


def _fit_bct(age, y):
    """Fit BCT by estimating nu and tau via profile likelihood."""
    gam_mu, gam_sigma, mu_hat, sigma_hat = _fit_mu_sigma_splines(age, y, BCT_dist)

    def neg_ll(params):
        nu, tau = params
        ll = BCT_dist.logpdf(y, mu_hat, sigma_hat, nu, np.maximum(tau, 2.01))
        return -np.nansum(ll[np.isfinite(ll)])

    opt = optimize.minimize(neg_ll, x0=[0.5, 5.0], method="Nelder-Mead",
                             options={"xatol": 1e-3, "fatol": 1e-3, "maxiter": 500})
    nu_hat, tau_hat = opt.x
    tau_hat = max(tau_hat, 2.01)
    ll      = -opt.fun
    edf     = _gam_edf(gam_mu) + _gam_edf(gam_sigma) + 2  # +2 for nu, tau
    return gam_mu, gam_sigma, nu_hat, tau_hat, ll, edf


def _fit_2param(dist_class, age, y):
    """Fit 2-parameter distribution (NO, LO, GA, LN, WEI)."""
    gam_mu, gam_sigma, mu_hat, sigma_hat = _fit_mu_sigma_splines(age, y, dist_class)
    ll  = np.nansum(dist_class.logpdf(y, mu_hat, sigma_hat))
    edf = _gam_edf(gam_mu) + _gam_edf(gam_sigma)
    return gam_mu, gam_sigma, None, None, ll, edf


def select_distribution(age, y, candidates=None, k_gaic=GAIC_K):
    """
    Fit all candidate GAMLSS distributions and rank by GAIC(k).

    Parameters
    ----------
    age        : 1-D array of age values
    y          : 1-D array of response values (must be > 0)
    candidates : list of distribution names (subset of DIST_MAP)
    k_gaic     : GAIC penalty per effective df (default 3)

    Returns
    -------
    dict with:
      best_dist   : name of selected distribution
      gaic_table  : pd.DataFrame ranked by GAIC
      models      : dict {dist_name: model_info_dict}
    """
    if candidates is None:
        candidates = list(DIST_MAP.keys())

    age = np.asarray(age, dtype=float)
    y   = np.asarray(y,   dtype=float)
    models = {}

    for dist_name in candidates:
        try:
            with warnings.catch_warnings():
                warnings.simplefilter("ignore")
                if dist_name == "BCCG":
                    gm, gs, nu, tau, ll, edf = _fit_bccg(age, y)
                elif dist_name == "BCT":
                    gm, gs, nu, tau, ll, edf = _fit_bct(age, y)
                else:
                    gm, gs, nu, tau, ll, edf = _fit_2param(DIST_MAP[dist_name], age, y)

            models[dist_name] = dict(
                gam_mu=gm, gam_sigma=gs, nu=nu, tau=tau,
                ll=ll, edf=edf,
                aic  = -2 * ll + 2   * edf,
                gaic = -2 * ll + k_gaic * edf,
                dist_class=DIST_MAP[dist_name],
                converged=True
            )
        except Exception as e:
            models[dist_name] = dict(gaic=np.inf, aic=np.inf, converged=False, error=str(e))

    gaic_df = (
        pd.DataFrame([
            {"distribution": k,
             "loglik":  v.get("ll",   np.nan),
             "edf":     v.get("edf",  np.nan),
             "aic":     v.get("aic",  np.nan),
             "gaic":    v.get("gaic", np.nan),
             "nu":      v.get("nu"),
             "tau":     v.get("tau"),
             "converged": v.get("converged", False)}
            for k, v in models.items()
        ])
        .sort_values("gaic")
        .reset_index(drop=True)
    )
    best_dist = gaic_df.loc[gaic_df["converged"].fillna(False), "distribution"].iloc[0] \
                if gaic_df["converged"].any() else "BCCG"

    return {"best_dist": best_dist, "gaic_table": gaic_df, "models": models}




# COMMAND ----------

# DBTITLE 1,Distribution Smoke Test Notes
# MAGIC %md
# MAGIC ### Distribution smoke test
# MAGIC Keep one lightweight fit check separate from the full function-definition cell. If this smoke test fails, do not launch the full model-fitting loop.

# COMMAND ----------

# DBTITLE 1,Run Distribution Smoke Test
# Guard: verify all upstream dependencies are loaded before running
_missing = [n for n in ["DIST_MAP", "data_by_combo", "DIST_CANDIDATES", "GAIC_K"]
            if n not in dir()]
if _missing:
    raise RuntimeError(
        f"Missing upstream variables: {_missing}. "
        "Run Cell 10 (Distribution Framework) and Cells 6-8 before this smoke test."
    )

_tt, _g = "CMJ", "Male"
_valid  = data_by_combo[(_tt, _g)][["age_at_test", vars_by_combo[(_tt, _g)][0]]].dropna()
_var    = vars_by_combo[(_tt, _g)][0]
_sel    = select_distribution(
    _valid["age_at_test"].values,
    _valid[_var].values,
    candidates=DIST_CANDIDATES
)
print(f"Smoke-test on {_tt} {_g} — {_var}  (n={len(_valid)})")
print(f"Best distribution: {_sel['best_dist']}")
if not _sel["gaic_table"]["converged"].any():
    for dn, mdl in _sel["models"].items():
        if not mdl.get("converged"):
            print(f"  {dn}: {mdl.get('error', 'unknown error')}")
    raise RuntimeError("All distributions failed to converge — check errors above.")
display(_sel["gaic_table"][["distribution", "edf", "loglik", "aic", "gaic", "converged"]])

# COMMAND ----------

# DBTITLE 1,GAMLSS Main Fitting Loop — All Combos × All Variables
def compute_centiles(age_grid, model_info, centile_levels=CENTILE_LEVELS):
    """
    Compute centile values at each age in age_grid using a fitted model.

    Parameters
    ----------
    age_grid     : 1-D array of ages at which to evaluate centiles
    model_info   : dict returned by select_distribution for one distribution
    centile_levels: list of probabilities (e.g. [0.03, 0.50, 0.97])

    Returns
    -------
    pd.DataFrame with columns: age, P3, P10, ..., P97, mu, sigma
    """
    dist_class = model_info["dist_class"]
    age2d      = np.array(age_grid).reshape(-1, 1)

    mu_grid = (
        np.exp(model_info["gam_mu"].predict(age2d))
        if dist_class.needs_positive
        else model_info["gam_mu"].predict(age2d)
    )
    # Apply post-hoc sigma correction (set in Cell 13 validation; 1.0 = no correction)
    sigma_grid = np.maximum(np.exp(model_info["gam_sigma"].predict(age2d)), 1e-4) \
                 * model_info.get("sigma_correction", 1.0)
    nu         = model_info.get("nu")
    tau        = model_info.get("tau")

    rows = {"age": age_grid, "mu": mu_grid, "sigma": sigma_grid}
    for p, label in zip(centile_levels, CENTILE_LABELS):
        if dist_class.name == "BCCG":
            rows[label] = dist_class.centile(p, mu_grid, sigma_grid, nu)
        elif dist_class.name == "BCT":
            rows[label] = dist_class.centile(p, mu_grid, sigma_grid, nu, tau)
        else:
            rows[label] = dist_class.centile(p, mu_grid, sigma_grid)

    return pd.DataFrame(rows)




# COMMAND ----------

# DBTITLE 1,Full Fitting Loop Notes
# MAGIC %md
# MAGIC ### Full fitting loop
# MAGIC This cell runs the expensive part of the pipeline. It is separate from the helper definition above so the centile-calculation code can be reviewed without scrolling through progress logs.

# COMMAND ----------

# DBTITLE 1,Run Full Centile Fitting Loop
results_all      = {}   # (test_type, gender) → {var → {centiles, model, gaic_table, raw_data}}
dist_select_log  = []   # one row per (combo × variable)

for test_type, gender in tqdm(VIABLE_COMBOS, desc="Combo"):
    sub       = data_by_combo[(test_type, gender)]
    good_vars = vars_by_combo[(test_type, gender)]
    min_age, max_age = AGE_RANGES[(test_type, gender)]
    age_grid  = np.arange(min_age, max_age + 0.5, 0.5)
    combo_res = {}

    for var in tqdm(good_vars, desc=f"  {test_type[:8]} {gender[:1]}", leave=False):
        valid = sub[["age_at_test", var]].dropna()
        if len(valid) < MIN_OBS_VAR:
            continue

        age_v = valid["age_at_test"].values
        y_v   = valid[var].values

        sel       = select_distribution(age_v, y_v, candidates=DIST_CANDIDATES, k_gaic=GAIC_K)
        best_dist = sel["best_dist"]
        best_mdl  = sel["models"][best_dist]

        if not best_mdl.get("converged", False):
            continue

        centile_df = compute_centiles(age_grid, best_mdl)
        centile_df["test_type"]    = test_type
        centile_df["gender"]       = gender
        centile_df["variable"]     = var
        centile_df["distribution"] = best_dist
        centile_df["is_marginal"]  = (test_type, gender) in MARGINAL_COMBOS

        combo_res[var] = {
            "centiles": centile_df,
            "model": best_mdl,
            "gaic_table": sel["gaic_table"],
            "raw_data": valid,
        }
        dist_select_log.append({
            "test_type": test_type,
            "gender": gender,
            "variable": var,
            "best_dist": best_dist,
            "gaic": sel["gaic_table"].iloc[0]["gaic"],
            "loglik": best_mdl.get("ll", np.nan),
            "edf": best_mdl.get("edf", np.nan),
        })

    results_all[(test_type, gender)] = combo_res
    print(f"✓ {test_type:20s} {gender:6s}  fitted {len(combo_res):3d} variables")

print(f"\nTotal models fitted: {sum(len(v) for v in results_all.values())}")
dist_log_df = pd.DataFrame(dist_select_log)
print("\nDistribution selection frequency:")
display(
    dist_log_df.groupby("best_dist").size().rename("count").reset_index().sort_values("count", ascending=False)
)

# COMMAND ----------

# DBTITLE 1,Validation — Worm Plots & Centile Coverage Check
from scipy.stats import shapiro, kstest
from scipy.stats import skew as _skew, kurtosis as _kurtosis
from scipy.stats import chi2 as chi2_dist

# ─────────────────────────────────────────────────────────────────────────────
# 0. SIGMA SELF-CHECK
# Cell 11 now estimates sigma using the RMS residual smoother.
# In a fresh rerun of Cell 12, the correction factor should be close to 1.0.
# This block therefore acts as a verification step for previously fitted
# models and a fallback correction only when legacy in-memory fits are reused.
# ─────────────────────────────────────────────────────────────────────────────

def _raw_z_scores(age, y, model_info):
    """Z-scores WITHOUT applying sigma_correction (used to compute the correction)."""
    dc    = model_info["dist_class"]
    a2d   = np.asarray(age).reshape(-1, 1)
    y     = np.asarray(y)
    mu    = np.exp(model_info["gam_mu"].predict(a2d)) if dc.needs_positive \
            else model_info["gam_mu"].predict(a2d)
    sigma = np.maximum(np.exp(model_info["gam_sigma"].predict(a2d)), 1e-4)
    # No sigma_correction applied here
    nu, tau = model_info.get("nu"), model_info.get("tau")
    if   dc.name == "BCCG": z = BCCG_dist.z_score(y, mu, sigma, nu)
    elif dc.name == "BCT":  u = stats.t.cdf(BCT_dist.z_score(y, mu, sigma, nu), df=max(tau, 2.01)); z = stats.norm.ppf(np.clip(u, 1e-6, 1-1e-6))
    elif dc.name == "GA":   sh, sc = GA_dist._shape_scale(mu, sigma); z = stats.norm.ppf(np.clip(stats.gamma.cdf(y, a=sh, scale=sc), 1e-6, 1-1e-6))
    elif dc.name == "LN":   z = stats.norm.ppf(np.clip(stats.lognorm.cdf(y, s=sigma, scale=mu), 1e-6, 1-1e-6))
    elif dc.name == "WEI":  z = stats.norm.ppf(np.clip(stats.weibull_min.cdf(y, c=np.maximum(sigma, 0.1), scale=mu), 1e-6, 1-1e-6))
    else:                   z = (y - mu) / np.maximum(sigma, 1e-8)
    return np.clip(z, -5, 5)


# Refresh dist_class references to use the reloaded (overflow-guarded) classes.
# When Cell 10 is re-executed, new class objects are created, but the old ones
# remain referenced inside results_all[...]['model']['dist_class'].  Updating
# here ensures all centile / validation calls use the fixed code.
for _combo in results_all.values():
    for _info in _combo.values():
        _info["model"]["dist_class"] = DIST_MAP[_info["model"]["dist_class"].name]
print("dist_class references refreshed.")

print("Applying post-hoc sigma correction to existing results_all...")
_correction_factors = []
for (tt, g), combo in results_all.items():
    for var, info in combo.items():
        raw   = info["raw_data"]
        z_raw = _raw_z_scores(raw["age_at_test"].values, raw[var].values, info["model"])
        cf    = float(np.std(z_raw))
        info["model"]["sigma_correction"] = cf
        _correction_factors.append(cf)

print(f"  n models corrected : {len(_correction_factors)}")
print(f"  Mean correction    : {np.mean(_correction_factors):.4f}  (1.0 = perfect)")
print(f"  Range              : {np.min(_correction_factors):.4f} – {np.max(_correction_factors):.4f}")

# Recompute centile DataFrames with corrected sigma
print("Recomputing centile tables with corrected sigma...")
for (tt, g), combo in results_all.items():
    min_age, max_age = AGE_RANGES[(tt, g)]
    age_grid = np.arange(min_age, max_age + 0.5, 0.5)
    for var, info in combo.items():
        info["centiles"] = compute_centiles(age_grid, info["model"])
        for col, val in [("test_type", tt), ("gender", g),
                         ("variable", var), ("distribution", info["model"]["dist_class"].name)]:
            info["centiles"][col] = val
print("Done.")

# ─────────────────────────────────────────────────────────────────────────────
# 1. NORMALISED RESIDUALS
# ─────────────────────────────────────────────────────────────────────────────

def compute_z_scores(age, y, model_info):
    """
    Normalised quantile residuals.  Applies sigma_correction if set.
    For a well-fitted model z ~ N(0,1).
    """
    dc    = model_info["dist_class"]
    a2d   = np.asarray(age).reshape(-1, 1)
    y     = np.asarray(y)
    mu    = np.exp(model_info["gam_mu"].predict(a2d))    if dc.needs_positive \
            else model_info["gam_mu"].predict(a2d)
    # Apply post-hoc sigma correction (1.0 = no correction)
    sigma = np.maximum(np.exp(model_info["gam_sigma"].predict(a2d)), 1e-4) \
            * model_info.get("sigma_correction", 1.0)
    nu    = model_info.get("nu")
    tau   = model_info.get("tau")

    if   dc.name == "BCCG":
        z = BCCG_dist.z_score(y, mu, sigma, nu)
    elif dc.name == "BCT":
        u = stats.t.cdf(BCT_dist.z_score(y, mu, sigma, nu), df=max(tau, 2.01))
        z = stats.norm.ppf(np.clip(u, 1e-6, 1 - 1e-6))
    elif dc.name == "GA":
        sh, sc = GA_dist._shape_scale(mu, sigma)
        z = stats.norm.ppf(np.clip(stats.gamma.cdf(y, a=sh, scale=sc), 1e-6, 1 - 1e-6))
    elif dc.name == "LN":
        z = stats.norm.ppf(np.clip(stats.lognorm.cdf(y, s=sigma, scale=mu), 1e-6, 1 - 1e-6))
    elif dc.name == "WEI":
        u = stats.weibull_min.cdf(y, c=np.maximum(sigma, 0.1), scale=mu)
        z = stats.norm.ppf(np.clip(u, 1e-6, 1 - 1e-6))
    else:                                    # NO, LO
        z = (y - mu) / np.maximum(sigma, 1e-8)
    return np.clip(z, -5, 5)


# ─────────────────────────────────────────────────────────────────────────────
# 2. ACCURACY METRICS
# ─────────────────────────────────────────────────────────────────────────────

def z_diagnostics(z):
    """Global N(0,1) checks. Pass thresholds match GAMLSS literature."""
    n = len(z)
    _, ks_p = kstest(z, "norm")
    _, sw_p = shapiro(z[:min(n, 5000)])
    mean_z = float(np.mean(z))
    sd_z   = float(np.std(z))
    sk     = float(_skew(z))
    ku     = float(_kurtosis(z) + 3)          # convert excess → regular kurtosis
    return {
        "n": n,
        "mean_z":  round(mean_z, 4),
        "sd_z":    round(sd_z,   4),
        "skew_z":  round(sk,     4),
        "kurt_z":  round(ku,     4),
        "ks_p":    round(float(ks_p), 4),
        "sw_p":    round(float(sw_p), 4),
        # Pass criteria
        "mean_ok": abs(mean_z) < 0.25,
        "sd_ok":   0.80 < sd_z  < 1.20,
        "skew_ok": abs(sk) < 0.50,
        "kurt_ok": abs(ku - 3)  < 1.00,
        "ks_ok":   float(ks_p)  > 0.05,
    }


def centile_coverage(age, y, model_info, tol=0.03):
    """
    Empirical vs nominal centile coverage.
    Returns per-centile nominal and empirical coverage, plus absolute deviation.
    Pass: |diff| < tol (default ±3 pp, appropriate for sports-science n).
    """
    dc    = model_info["dist_class"]
    a2d   = np.asarray(age).reshape(-1, 1)
    y     = np.asarray(y)
    mu    = np.exp(model_info["gam_mu"].predict(a2d))    if dc.needs_positive \
            else model_info["gam_mu"].predict(a2d)
    # Apply sigma correction here too so centile thresholds are consistent
    sigma = np.maximum(np.exp(model_info["gam_sigma"].predict(a2d)), 1e-4) \
            * model_info.get("sigma_correction", 1.0)
    nu, tau = model_info.get("nu"), model_info.get("tau")

    rows = []
    for p, lbl in zip(CENTILE_LEVELS, CENTILE_LABELS):
        if   dc.name == "BCCG": thr = dc.centile(p, mu, sigma, nu)
        elif dc.name == "BCT":  thr = dc.centile(p, mu, sigma, nu, tau)
        else:                   thr = dc.centile(p, mu, sigma)
        emp = float((y < thr).mean())
        rows.append({"centile": lbl, "nominal": p, "empirical": round(emp, 4),
                     "abs_diff": round(abs(emp - p), 4),
                     "pass": abs(emp - p) < tol})
    df = pd.DataFrame(rows)
    return df


def q_test(age, y, model_info):
    """
    Chi-square Q-test on centile band counts (Cole & Green 1992).
    Observations should be uniformly spread across centile bands.
    p > 0.05 → fail to reject uniformity → good fit.
    """
    dc    = model_info["dist_class"]
    a2d   = np.asarray(age).reshape(-1, 1)
    y     = np.asarray(y)
    mu    = np.exp(model_info["gam_mu"].predict(a2d))    if dc.needs_positive \
            else model_info["gam_mu"].predict(a2d)
    sigma = np.maximum(np.exp(model_info["gam_sigma"].predict(a2d)), 1e-4) \
            * model_info.get("sigma_correction", 1.0)  # consistent with centile_coverage
    nu, tau = model_info.get("nu"), model_info.get("tau")

    bounds = [0.0] + CENTILE_LEVELS + [1.0]
    obs, exp_p, prev = [], [], np.full(len(y), -np.inf)
    for i in range(1, len(bounds)):
        p = bounds[i]
        if   dc.name == "BCCG": thr = dc.centile(p, mu, sigma, nu)
        elif dc.name == "BCT":  thr = dc.centile(p, mu, sigma, nu, tau)
        else:                   thr = dc.centile(p, mu, sigma)
        thr = np.where(p >= 1.0, np.inf, thr)
        obs.append(int(np.sum((y >= prev) & (y < thr))))
        exp_p.append(bounds[i] - bounds[i - 1])
        prev = thr

    obs_a = np.array(obs, dtype=float)
    exp_a = np.array(exp_p) * len(y)
    valid = exp_a > 0
    chi2_stat = float(np.sum((obs_a[valid] - exp_a[valid])**2 / exp_a[valid]))
    dof       = int(valid.sum()) - 1
    p_val     = float(1 - chi2_dist.cdf(chi2_stat, dof))
    return {"chi2": round(chi2_stat, 3), "dof": dof,
            "p_value": round(p_val, 4), "pass": p_val > 0.05}


def age_band_stats(age, z, n_bands=5):
    """Per-age-band z-score statistics — the numeric version of the worm plot."""
    cuts = np.quantile(age, np.linspace(0, 1, n_bands + 1))
    rows = []
    for i in range(n_bands):
        lo, hi = cuts[i], cuts[i + 1]
        zg = z[(age >= lo) & (age <= hi)]
        if len(zg) < 5:
            continue
        rows.append({
            "age_band": f"{lo:.0f}–{hi:.0f}",
            "n":        len(zg),
            "mean_z":   round(float(np.mean(zg)), 3),
            "sd_z":     round(float(np.std(zg)),  3),
            "skew_z":   round(float(_skew(zg)),   3),
            "mean_ok":  abs(np.mean(zg)) < 0.25,
            "sd_ok":    0.80 < np.std(zg) < 1.20,
        })
    return pd.DataFrame(rows)


# ─────────────────────────────────────────────────────────────────────────────
# 3. VALIDATION PLOTS
# ─────────────────────────────────────────────────────────────────────────────

def worm_plot(age, z, title="", n_groups=5):
    """Detrended Q-Q per age band. Flat worms near 0 → good fit."""
    cuts = np.quantile(age, np.linspace(0, 1, n_groups + 1))
    fig, axes = plt.subplots(1, n_groups, figsize=(3 * n_groups, 3.5), sharey=True)

    for i, ax in enumerate(axes):
        lo, hi = cuts[i], cuts[i + 1]
        zg     = np.sort(z[(age >= lo) & (age <= hi)])
        n_g    = len(zg)
        ax.axhline(0,    color="red",  lw=1.5, ls="--")
        ax.axhline(-0.5, color="gray", lw=0.8, ls=":", alpha=0.5)
        ax.axhline( 0.5, color="gray", lw=0.8, ls=":", alpha=0.5)
        if n_g >= 5:
            p_e  = (np.arange(1, n_g + 1) - 0.5) / n_g
            z_e  = stats.norm.ppf(p_e)
            det  = zg - z_e
            ax.scatter(z_e, det, s=8, alpha=0.5, color="steelblue")
            # FIX: min_periods must be ≤ window
            win = max(1, n_g // 8)
            sm  = pd.Series(det).rolling(win, center=True,
                                          min_periods=min(1, win)).mean()
            ax.plot(z_e, sm.values, color="navy", lw=1.5)
        ax.set_xlim(-3.5, 3.5); ax.set_ylim(-1.5, 1.5)
        ax.set_title(f"{lo:.0f}–{hi:.0f}\nn={n_g}", fontsize=9)
        ax.set_xlabel("Expected z", fontsize=8)
    axes[0].set_ylabel("Obs − Exp z", fontsize=9)
    plt.suptitle(f"Worm Plot — {title}", y=1.02, fontsize=11)
    plt.tight_layout()
    plt.show()


def qq_plot(z, title=""):
    """Q-Q plot of z-scores vs N(0,1). Points on y=x → well-fitted."""
    n    = len(z)
    z_e  = stats.norm.ppf((np.arange(1, n + 1) - 0.5) / n)
    z_o  = np.sort(z)
    lo   = min(z_e.min(), z_o.min())
    hi   = max(z_e.max(), z_o.max())
    fig, ax = plt.subplots(figsize=(5, 5))
    ax.scatter(z_e, z_o, s=6, alpha=0.4, color="steelblue")
    ax.plot([lo, hi], [lo, hi], "r--", lw=1.5, label="y = x (ideal)")
    se = 1.36 / np.sqrt(n)
    ax.fill_between(z_e, z_o - se, z_o + se, alpha=0.10, color="steelblue",
                    label="±95% band")
    ax.set_xlabel("Theoretical N(0,1)"); ax.set_ylabel("Observed z-score")
    ax.set_title(f"Q-Q Plot — {title}", fontsize=10)
    ax.legend(fontsize=8)
    plt.tight_layout()
    plt.show()


def coverage_bar(cov_df, title=""):
    """Side-by-side bar chart: nominal vs empirical coverage."""
    fig, ax = plt.subplots(figsize=(9, 4))
    x, w = np.arange(len(cov_df)), 0.35
    ax.bar(x - w/2, cov_df["nominal"]  * 100, w, label="Nominal",
           color="steelblue", alpha=0.75)
    bars = ax.bar(x + w/2, cov_df["empirical"] * 100, w, label="Empirical",
                  color="coral", alpha=0.75)
    for bar, ok in zip(bars, cov_df["pass"]):
        bar.set_edgecolor("green" if ok else "red")
        bar.set_linewidth(2.2)
    ax.set_xticks(x); ax.set_xticklabels(cov_df["centile"])
    ax.set_ylabel("Coverage (%)")
    ax.set_title(f"Centile Coverage — {title}")
    ax.legend()
    ax.text(0.02, 0.97, "Target: |empirical − nominal| < 3 pp",
            transform=ax.transAxes, va="top", fontsize=10,
            color="darkgreen", fontweight="bold")
    plt.tight_layout()
    plt.show()


# ─────────────────────────────────────────────────────────────────────────────
# 4. MASTER VALIDATION FUNCTION
# ─────────────────────────────────────────────────────────────────────────────

def run_validation(test_type, gender, var, model_info, raw_data, verbose=True):
    """
    Full validation report for one fitted model.
    verbose=True  → prints report + worm, Q-Q, coverage bar plots
    verbose=False → silent; returns summary dict only
    """
    age = raw_data["age_at_test"].values
    y   = raw_data[var].values
    dn  = model_info["dist_class"].name

    z   = compute_z_scores(age, y, model_info)
    zd  = z_diagnostics(z)
    cov = centile_coverage(age, y, model_info)
    qt  = q_test(age, y, model_info)
    ab  = age_band_stats(age, z)

    # Centile crossing check
    cdf = results_all.get((test_type, gender), {}).get(var, {}).get("centiles")
    crossing = False
    if cdf is not None:
        for lo_l, hi_l in zip(CENTILE_LABELS[:-1], CENTILE_LABELS[1:]):
            if lo_l in cdf and hi_l in cdf:
                if (cdf[hi_l] < cdf[lo_l]).any():
                    crossing = True; break

    if verbose:
        flag = " [MARGINAL]" if (test_type, gender) in MARGINAL_COMBOS else ""
        print(f"\n{'═'*70}")
        print(f"  VALIDATION  {test_type} — {gender}{flag}")
        print(f"  Variable : {var}")
        print(f"  Distribution: {dn}   |   n = {zd['n']}")
        print(f"{'═'*70}")

        # 1. Z-score diagnostics
        print("\n─ 1. NORMALISED RESIDUAL DIAGNOSTICS  (target: N(0,1)) ─────────")
        checks = [
            ("Mean z",    f"{zd['mean_z']:+.4f}", "< ±0.25",   zd["mean_ok"]),
            ("SD z",      f"{zd['sd_z']:.4f}",   "0.80–1.20", zd["sd_ok"]),
            ("Skewness",  f"{zd['skew_z']:+.4f}","< ±0.50",   zd["skew_ok"]),
            ("Kurtosis",  f"{zd['kurt_z']:.4f}", "≈ 3",        zd["kurt_ok"]),
            ("KS p-val",  f"{zd['ks_p']:.4f}",   "> 0.05",    zd["ks_ok"]),
        ]
        for name, val, crit, ok in checks:
            print(f"  {name:<12} {val:>10}   [{crit}]   {'✓' if ok else '✗'}")

        # 2. Centile coverage
        mean_abs_diff_pp = cov["abs_diff"].mean() * 100
        print(f"\n─ 2. CENTILE COVERAGE  mean |diff| = {mean_abs_diff_pp:.2f} pp  (tol ±3 pp) ─────────")
        print(f"  {'Centile':6s}  {'Nominal':>8s}  {'Empirical':>10s}  {'|Diff|':>8s}  {'':3s}")
        for _, r in cov.iterrows():
            print(f"  {r['centile']:6s}  {r['nominal']*100:8.1f}%  "
                  f"{r['empirical']*100:10.1f}%  {r['abs_diff']*100:8.2f}pp  "
                  f"{'✓' if r['pass'] else '✗'}")

        # 3. Q-test
        print(f"\n─ 3. Q-TEST  χ²({qt['dof']}) = {qt['chi2']:.3f}  p = {qt['p_value']:.4f} "
              f" {'✓ (good fit)' if qt['pass'] else '✗ (misfit)'}  ─────────")

        # 4. Age-band calibration
        print("\n─ 4. AGE-BAND CALIBRATION ──────────────────────────────────────")
        print(f"  {'Band':12s}  {'n':>4s}  {'Mean z':>8s}  {'SD z':>6s}  {'Skew':>6s}")
        for _, r in ab.iterrows():
            m = "✓" if r["mean_ok"] else "✗"
            s = "✓" if r["sd_ok"]   else "✗"
            print(f"  {r['age_band']:12s}  {r['n']:4d}  "
                  f"{r['mean_z']:+8.3f}{m}  {r['sd_z']:6.3f}{s}  {r['skew_z']:+6.3f}")

        # 5. Crossing
        print(f"\n─ 5. CENTILE CROSSING  {'✗ DETECTED' if crossing else '✓ None'} ──────────")

        # Plots
        worm_plot(age, z, title=f"{test_type} {gender} — {var} [{dn}]")
        qq_plot(z,         title=f"{test_type} {gender} — {var} [{dn}]")
        coverage_bar(cov,  title=f"{test_type} {gender} — {var}")

    # ─── Three-tier fit assessment (study-defined QC for internal/supplementary use) ─────
    # ROBUST  : mean z + SD z + skewness + mean absolute coverage error < 3 pp + no crossing
    # GOOD    : mean z + SD z + no crossing
    # MARGINAL: mean z OK but SD z failing or coverage borderline
    # POOR    : systematic bias (mean z fails)
    mean_abs_diff_pp  = cov["abs_diff"].mean() * 100
    n_cov = int(cov["pass"].sum())
    ab_ok = (ab["mean_ok"].all() and ab["sd_ok"].all()) if not ab.empty else True

    if   zd["mean_ok"] and zd["sd_ok"] and zd["skew_ok"] and mean_abs_diff_pp < 3.0 and not crossing:
        fit_tier = "ROBUST"
    elif zd["mean_ok"] and zd["sd_ok"] and not crossing:
        fit_tier = "GOOD"
    elif zd["mean_ok"] and not crossing:
        fit_tier = "MARGINAL"
    else:
        fit_tier = "POOR"

    return {
        "test_type": test_type, "gender": gender, "variable": var,
        "distribution": dn,   "n_obs": zd["n"],
        "mean_z":  zd["mean_z"],  "sd_z":   zd["sd_z"],
        "skew_z":  zd["skew_z"],  "kurt_z": zd["kurt_z"],
        "ks_p":    zd["ks_p"],    "q_p":    qt["p_value"],
        "q_chi2":  qt["chi2"],    "mean_abs_diff_pp": round(mean_abs_diff_pp, 3),
        "n_cov_pass": n_cov,      "crossing":  crossing,
        "ab_ok":  ab_ok,          "fit_tier":  fit_tier,
        # overall_pass = ROBUST or GOOD (paper-aligned: z-score calibration)
        "overall_pass": fit_tier in ("ROBUST", "GOOD"),
    }




# COMMAND ----------

# DBTITLE 1,Validation Execution Notes
# MAGIC %md
# MAGIC ### Validation execution
# MAGIC Keep the validation helpers separate from the execution block. This makes it easier to review the diagnostic formulas before generating the full validation table and plots.

# COMMAND ----------

# DBTITLE 1,Run Validation Across All Models
# ─────────────────────────────────────────────────────────────────────────────
# VALIDATION — ALL MODELS
#
# Primary metrics (cited, Journal of Sports Sciences / GAMLSS literature):
#   1. Empirical vs nominal centile coverage  ← primary accuracy metric
#      (van Buuren & Fredriks 2001; Cole & Green 1992; Blagus et al. 2023)
#   2. Quantile residual calibration: mean z ≈ 0, SD z ≈ 1
#      (Rigby & Stasinopoulos 2005)
#   3. Q-test (chi-square, Cole & Green 1992): p > 0.05 = good fit
#   4. Worm plots — graphical diagnostic (van Buuren & Fredriks 2001)
#
# Secondary / supplementary metrics (study-defined QC, NOT primary claims):
#   Mean absolute coverage error, centile crossing count, fit tiers
# ─────────────────────────────────────────────────────────────────────────────

VERBOSE_ALL = False   # set True to print/plot every variable

validation_rows = []
coverage_detail_rows = []  # per-centile coverage for main Table / supplement

for test_type, gender in VIABLE_COMBOS:
    combo = results_all.get((test_type, gender), {})
    for j, (var, info) in enumerate(combo.items()):
        row = run_validation(
            test_type, gender, var,
            info["model"], info["raw_data"],
            verbose=(j == 0 or VERBOSE_ALL)
        )
        validation_rows.append(row)

        # ── Empirical vs nominal coverage per centile (primary cited metric) ──
        raw  = info["raw_data"]
        cov  = centile_coverage(
            raw["age_at_test"].values, raw[var].values, info["model"]
        )
        for _, cr in cov.iterrows():
            coverage_detail_rows.append({
                "test_type":  test_type,
                "gender":     gender,
                "variable":   var,
                "distribution": info["model"]["dist_class"].name,
                "centile":    cr["centile"],
                "nominal_pct":   round(cr["nominal"]   * 100, 1),
                "empirical_pct": round(cr["empirical"] * 100, 1),
                "abs_diff_pp":   round(cr["abs_diff"]  * 100, 2),
                "within_tol":    bool(cr["pass"]),
            })

val_df      = pd.DataFrame(validation_rows)
coverage_df = pd.DataFrame(coverage_detail_rows)

# ── PRIMARY: empirical vs nominal coverage (cited metric) ────────────────────
print("\n" + "═"*72)
print("  PRIMARY VALIDATION — EMPIRICAL vs NOMINAL CENTILE COVERAGE")
print("  Reference: van Buuren & Fredriks (2001); Cole & Green (1992)")
print("  Criterion: |empirical − nominal| < ±3 percentage points")
print("═"*72)

cov_wide = (
    coverage_df.groupby(["test_type", "gender", "centile"])
    [["nominal_pct", "empirical_pct", "abs_diff_pp", "within_tol"]]
    .mean()
    .round(2)
    .reset_index()
)
print("\nMean coverage across all variables per centile:")
display(
    cov_wide.pivot_table(
        index=["test_type", "gender"],
        columns="centile",
        values="empirical_pct",
        aggfunc="mean"
    ).round(1)
)

pct_within = coverage_df["within_tol"].mean() * 100
print(f"\n  Overall: {pct_within:.1f}% of centile × variable checks within ±3 pp")

# ── SECONDARY: quantile residual calibration ─────────────────────────────────
print("\n" + "─"*72)
print("  SECONDARY — QUANTILE RESIDUAL CALIBRATION  (mean z ≈ 0, SD z ≈ 1)")
print("  Reference: Rigby & Stasinopoulos (2005)")
print("─"*72)
display(
    val_df[[
        "test_type", "gender", "variable", "distribution",
        "n_obs", "mean_z", "sd_z", "skew_z", "kurt_z"
    ]]
)
print(f"  Mean z (all models): {val_df['mean_z'].mean():+.4f}  (target ≈ 0)")
print(f"  Mean SD z          : {val_df['sd_z'].mean():.4f}  (target = 1.0)")

# ── SECONDARY: Q-test ────────────────────────────────────────────────────────
print("\n" + "─"*72)
print("  SECONDARY — Q-TEST  (chi-square on centile band counts)")
print("  Reference: Cole & Green (1992)  |  Criterion: p > 0.05")
print("─"*72)
q_pass = val_df["q_p"] > 0.05
print(f"  Q-test pass (p>0.05): {q_pass.sum()}/{len(val_df)} models  "
      f"({100*q_pass.mean():.1f}%)")
display(
    val_df[["test_type", "gender", "variable", "distribution",
             "q_chi2", "q_p", "overall_pass"]]
)

# ── SUPPLEMENTARY: study-defined QC summary ──────────────────────────────────
print("\n" + "─"*72)
print("  SUPPLEMENTARY QC (study-defined — NOT primary fit claims)")
print("  Mean absolute coverage error, fit tiers, centile crossings")
print("─"*72)
n_tot  = len(val_df)
n_pass = int(val_df["overall_pass"].sum())
tier_ct = val_df["fit_tier"].value_counts().reindex(
    ["ROBUST", "GOOD", "MARGINAL", "POOR"], fill_value=0
)
for tier in ["ROBUST", "GOOD", "MARGINAL", "POOR"]:
    cnt = tier_ct[tier]
    pct = 100 * cnt / max(n_tot, 1)
    print(f"  {tier:8s}  {cnt:4d}  ({pct:5.1f}%)")
print(f"  Overall pass (ROBUST+GOOD): {n_pass}/{n_tot} ({100*n_pass/max(n_tot,1):.1f}%)")
print(f"  Mean absolute coverage error (supplementary): {val_df['mean_abs_diff_pp'].mean():.2f} pp")
print(f"  Centile crossings        : {val_df['crossing'].sum()} models affected")
print("  Note: KS p-val NOT used as primary criterion (n>200 → near-always rejects)")

# ── Save to Delta ─────────────────────────────────────────────────────────────
_val_save  = val_df.drop(columns=["crossing"], errors="ignore")
_bool_cols = _val_save.select_dtypes("bool").columns.tolist()
(
    spark.createDataFrame(_val_save.astype({c: str for c in _bool_cols}))
    .write.mode("overwrite").option("overwriteSchema", "true")
    .saveAsTable(f"{CATALOG}.gold.centile_validation_study_a")
)
(
    spark.createDataFrame(coverage_df.astype({"within_tol": str}))
    .write.mode("overwrite").option("overwriteSchema", "true")
    .saveAsTable(f"{CATALOG}.gold.centile_coverage_detail_study_a")
)
print(f"\nSaved → {CATALOG}.gold.centile_validation_study_a")
print(f"Saved → {CATALOG}.gold.centile_coverage_detail_study_a")

# COMMAND ----------

# DBTITLE 1,Centile Curve Plots — All Viable Combos
JOURNAL_STYLE = {
    "journal": "Journal of Sports Sciences",
    "line_color": "#111111",
    "median_color": "#000000",
    "raw_color": "#8a8a8a",
    "iqr_fill": "#bdbdbd",
    "outer_fill": "#e0e0e0",
    "spine_color": "#4d4d4d",
    "grid_color": "#d9d9d9",
}

CENTILE_LINE_STYLES = {
    "P3":  {"linestyle": ":",               "linewidth": 1.2, "color": JOURNAL_STYLE["line_color"]},
    "P10": {"linestyle": (0, (4, 2)),        "linewidth": 1.3, "color": JOURNAL_STYLE["line_color"]},
    "P25": {"linestyle": "-",               "linewidth": 1.4, "color": JOURNAL_STYLE["line_color"]},
    "P50": {"linestyle": "-",               "linewidth": 2.6, "color": JOURNAL_STYLE["median_color"]},
    "P75": {"linestyle": "-",               "linewidth": 1.4, "color": JOURNAL_STYLE["line_color"]},
    "P90": {"linestyle": (0, (4, 2)),        "linewidth": 1.3, "color": JOURNAL_STYLE["line_color"]},
    "P97": {"linestyle": ":",               "linewidth": 1.2, "color": JOURNAL_STYLE["line_color"]},
}

EXPORT_DPI = 300


def plot_centile_curves(centile_df, var, test_type, gender,
                         raw_data=None, raw_col_set=None, save_path=None):
    """
    Journal-ready centile curve plot using a print-safe monochrome style for
    Journal of Sports Sciences exports.
    raw_col_set : pre-computed set(raw_data.columns) — avoids .columns
                  access inside a loop (fixes SCPAP001 lint warning).
    """
    fig, ax = plt.subplots(figsize=(10, 6))
    fig.patch.set_facecolor("white")
    ax.set_facecolor("white")

    # Raw data background (raw_col_set avoids .columns inside loop)
    _show_raw = raw_data is not None and raw_col_set is not None and var in raw_col_set
    if _show_raw:
        ax.scatter(raw_data["age_at_test"], raw_data[var],
                   alpha=0.18, s=10, color=JOURNAL_STYLE["raw_color"],
                   zorder=0, label="Observed data")

    # Centile bands (journal-safe grayscale shading)
    if "P10" in centile_df and "P90" in centile_df:
        ax.fill_between(centile_df["age"], centile_df["P10"], centile_df["P90"],
                        alpha=0.35, color=JOURNAL_STYLE["outer_fill"],
                        label="P10–P90 band", zorder=1)
    if "P25" in centile_df and "P75" in centile_df:
        ax.fill_between(centile_df["age"], centile_df["P25"], centile_df["P75"],
                        alpha=0.50, color=JOURNAL_STYLE["iqr_fill"],
                        label="IQR (P25–P75)", zorder=2)

    # Centile lines: monochrome + line style so plots remain clear in print/PDF
    for label, style in CENTILE_LINE_STYLES.items():
        if label not in centile_df.columns:
            continue
        ax.plot(
            centile_df["age"],
            centile_df[label],
            color=style["color"],
            lw=style["linewidth"],
            ls=style["linestyle"],
            label=label,
            zorder=3,
        )

    dist_name = centile_df["distribution"].iloc[0] if "distribution" in centile_df else ""
    flag      = " [MARGINAL]" if (test_type, gender) in MARGINAL_COMBOS else ""
    ax.set_xlabel("Age (years)", fontsize=12)
    ax.set_ylabel(var.replace("_", " "), fontsize=11)
    ax.set_title(
        f"{test_type} — {gender}{flag}\n{var.replace('_', ' ')}  [{dist_name}]",
        fontsize=12
    )
    ax.grid(axis="y", color=JOURNAL_STYLE["grid_color"], linewidth=0.7, alpha=0.8)
    ax.spines["top"].set_visible(False)
    ax.spines["right"].set_visible(False)
    ax.spines["left"].set_color(JOURNAL_STYLE["spine_color"])
    ax.spines["bottom"].set_color(JOURNAL_STYLE["spine_color"])
    ax.tick_params(axis="both", colors=JOURNAL_STYLE["spine_color"], labelsize=10)
    ax.legend(bbox_to_anchor=(1.01, 1), loc="upper left", fontsize=9, frameon=False)
    plt.tight_layout()
    if save_path:
        plt.savefig(save_path, bbox_inches="tight", dpi=EXPORT_DPI, facecolor="white")
    plt.show()




# COMMAND ----------

# DBTITLE 1,Plot Execution Notes
# MAGIC %md
# MAGIC ### Plot execution
# MAGIC The plotting helper is kept separate from the loop that generates figures. This avoids mixing visualization logic with a long execution block.

# COMMAND ----------

# DBTITLE 1,Generate Representative Centile Plots
_raw_col_sets = {k: set(v.columns.tolist()) for k, v in data_by_combo.items()}

for test_type, gender in VIABLE_COMBOS:
    combo    = results_all.get((test_type, gender), {})
    raw_cols = _raw_col_sets.get((test_type, gender), set())
    raw_data = data_by_combo[(test_type, gender)]
    for var, info in list(combo.items())[:2]:
        raw_arg = raw_data if var in raw_cols else None
        plot_centile_curves(
            info["centiles"], var, test_type, gender,
            raw_data=raw_arg, raw_col_set=raw_cols
        )

# COMMAND ----------

# DBTITLE 1,Save Results — Delta Table + Distribution Selection Summary
# ── Compile all centile DataFrames ───────────────────────────────────────────
all_centiles = [
    info["centiles"]
    for combo in results_all.values()
    for info in combo.values()
]

if all_centiles:
    final_df = pd.concat(all_centiles, ignore_index=True)

    # Save centile curves to Delta
    (
        spark.createDataFrame(final_df)
        .write
        .mode("overwrite")
        .option("overwriteSchema", "true")
        .saveAsTable(f"{CATALOG}.gold.centile_curves_study_a")
    )
    print(f"Saved {len(final_df):,} centile rows → {CATALOG}.gold.centile_curves_study_a")

    # Save distribution selection log
    (
        spark.createDataFrame(dist_log_df)
        .write
        .mode("overwrite")
        .option("overwriteSchema", "true")
        .saveAsTable(f"{CATALOG}.gold.centile_dist_selection_log")
    )
    print(f"Saved {len(dist_log_df):,} selection rows → {CATALOG}.gold.centile_dist_selection_log")

print("\nSave cell finished. Use the next cell for compact output checks and preview tables.")

# COMMAND ----------

# DBTITLE 1,Output Review Notes
# MAGIC %md
# MAGIC ### Output review
# MAGIC Keep save/overwrite operations separate from human-readable previews. This makes it obvious which cell mutates Delta tables and which cell is safe for quick review.

# COMMAND ----------

# DBTITLE 1,Output Review — Compact Tables
print("\n── Models per combo ──")
display(
    dist_log_df.groupby(["test_type", "gender"]).agg(
        n_vars=("variable", "count"),
        top_dist=("best_dist", lambda x: x.value_counts().index[0])
    ).reset_index()
)

print("\n── Distribution selection frequency (across all combos) ──")
display(
    dist_log_df.groupby("best_dist").size().rename("n_selected")
    .reset_index().sort_values("n_selected", ascending=False)
)

print("\n── Centile table preview ──")
display(final_df.head(10))

# COMMAND ----------

# DBTITLE 1,Publication Output Header
# MAGIC %md
# MAGIC ## Publication Outputs
# MAGIC
# MAGIC This section generates all figures and tables for the Journal of Sports Sciences submission, following the manuscript vs supplementary decision framework. Every output is saved with a structured name and indexed so the paper preparation process is unambiguous.
# MAGIC
# MAGIC **Figure naming convention:**
# MAGIC `{classification}_{test_type}_{gender}_{variable}_{type}.png`
# MAGIC - `MAIN_` prefix = main manuscript candidate
# MAGIC - `SFIG_` prefix = supplementary figure (SFig S1, S2, …)
# MAGIC - `DIAG_` prefix = diagnostic/archive only (worm plots, Q-test details)
# MAGIC
# MAGIC **Table naming convention:**
# MAGIC - `Table_1_*` = main manuscript tables
# MAGIC - `STable_S1_*`, `STable_S2_*`, … = supplementary tables
# MAGIC
# MAGIC **Saved to:** `adb_forcedecks_eastus.gold.centile_*` Delta tables + `/Volumes/adb_forcedecks_eastus/gold/publication_outputs/`

# COMMAND ----------

# DBTITLE 1,Publication Output — Create Volume & Figure/Table Export
import os
import io
import shutil
from pathlib import Path

# ─────────────────────────────────────────────────────────────────────────────
# 0. PATHS
# ─────────────────────────────────────────────────────────────────────────────
# Ensure the Unity Catalog volume exists before writing files.
spark.sql(f"CREATE VOLUME IF NOT EXISTS {CATALOG}.gold.publication_outputs")

# Unity Catalog Volume base path
PUB_VOL = f"/Volumes/{CATALOG}/gold/publication_outputs"

# Git-tracked manuscript asset folders
REPO_MANUSCRIPT_DIR = Path("/Workspace/Fordeck/Normative-Data-Vald-For-All-tests/manuscript_package")
REPO_DIRS = {
    "main_figures": REPO_MANUSCRIPT_DIR / "main_figures",
    "other_figures": REPO_MANUSCRIPT_DIR / "Other Figures",
}

# Sub-directories in the publication volume
DIRS = {
    "main_figures":          f"{PUB_VOL}/01_MAIN_MANUSCRIPT/figures",
    "main_tables":           f"{PUB_VOL}/01_MAIN_MANUSCRIPT/tables",
    "supp_figures":          f"{PUB_VOL}/02_SUPPLEMENTARY/figures",
    "supp_tables":           f"{PUB_VOL}/02_SUPPLEMENTARY/tables",
    "diagnostics":           f"{PUB_VOL}/03_DIAGNOSTICS",
    "archive":               f"{PUB_VOL}/04_ARCHIVE",
    "manuscript_structure":  f"{PUB_VOL}/06_MANUSCRIPT_STRUCTURE",
}

for d in DIRS.values():
    os.makedirs(d, exist_ok=True)
    print(f"  {d}  ✓")

for d in REPO_DIRS.values():
    d.mkdir(parents=True, exist_ok=True)
    print(f"  {d}  ✓")

print("\nVolume + repo structure created.")


# ─────────────────────────────────────────────────────────────────────────────
# 1. FIGURE CLASSIFICATION RULES
# ─────────────────────────────────────────────────────────────────────────────
# MAIN figures: a curated, story-led panel set for the manuscript.
# Goal: avoid repeating similar concentric-impulse plots and instead show a
# balanced narrative across important performance constructs.
# All remaining centile curves: supplementary figures.
# All worm plots: diagnostics.

MAIN_FIGURE_THEMES = [
    {
        "figure_no": 1,
        "test_type": "CMJ",
        "story_theme": "Global jump outcome",
        "variable_priority": [
            "Jump_Height_Imp-Mom_",
            "Peak_Power_/_BM",
            "RSI-modified",
            "Peak_Landing_Force_/_BM",
            "Concentric_Impulse_Abs_/_BM_/_BM",
        ],
    },
    {
        "figure_no": 2,
        "test_type": "Drop Jump",
        "story_theme": "Reactive strength",
        "variable_priority": [
            "RSI_Flight_Time/Contact_Time_",
            "Peak_Power_/_BM",
            "Peak_Drop_Landing_Force",
            "Active_Stiffness",
        ],
    },
    {
        "figure_no": 3,
        "test_type": "Single-Leg Jump",
        "story_theme": "Unilateral propulsion",
        "variable_priority": [
            "Peak_Power_/_BM",
            "Peak_Landing_Force_/_BM",
            "Landing_Impulse_/_BM",
            "Jump_Height_Imp-Mom_",
        ],
    },
    {
        "figure_no": 4,
        "test_type": "SLDJ",
        "story_theme": "Unilateral landing and braking",
        "variable_priority": [
            "Peak_Drop_Landing_Force",
            "RSI_Flight_Time/Contact_Time_",
            "Peak_Power_/_BM",
            "Active_Stiffness",
        ],
    },
]

PANEL_LABELS = {"Female": "A", "Male": "B"}
FIT_PRIORITY = {"ROBUST": 0, "GOOD": 1, "POOR": 2, "UNKNOWN": 3}


def select_story_variable(test_type, gender, combo, variable_priority):
    if val_df is None or not len(val_df):
        return None
    combo_vars = list(combo.keys())
    vsub = val_df[
        (val_df["test_type"] == test_type) &
        (val_df["gender"] == gender) &
        (val_df["variable"].isin(combo_vars))
    ].copy()
    if vsub.empty:
        return None

    preferred = vsub[vsub["fit_tier"].isin(["ROBUST", "GOOD"])].copy()
    for var in variable_priority:
        if var in combo and (preferred["variable"] == var).any():
            return var

    if preferred.empty:
        return None

    preferred["fit_rank"] = preferred["fit_tier"].map(FIT_PRIORITY).fillna(99)
    preferred = preferred.sort_values(
        ["fit_rank", "n_cov_pass", "q_p", "n_obs", "variable"],
        ascending=[True, False, False, False, True],
    )
    return preferred.iloc[0]["variable"]


main_story_lookup = {}
for theme in MAIN_FIGURE_THEMES:
    tt = theme["test_type"]
    available_genders = sorted(
        [g for (test_type, g) in results_all if test_type == tt],
        key=lambda g: PANEL_LABELS.get(g, "Z")
    )
    for gender in available_genders:
        combo = results_all.get((tt, gender), {})
        if not combo:
            continue
        selected_var = select_story_variable(tt, gender, combo, theme["variable_priority"])
        if selected_var is None:
            continue
        main_story_lookup[(tt, gender, selected_var)] = {
            "figure_id": f"Figure_{theme['figure_no']}{PANEL_LABELS.get(gender, '')}",
            "story_theme": theme["story_theme"],
            "panel_label": PANEL_LABELS.get(gender, ""),
        }

# Build classification index from val_df
_fig_index = []
_sfig_counter = 1

for (tt, g), combo in results_all.items():
    ordered_vars = [v for v in vars_by_combo.get((tt, g), []) if v in combo]
    for var in ordered_vars:
        info = combo[var]
        _vdf = val_df[
            (val_df["test_type"] == tt) &
            (val_df["gender"]    == g)  &
            (val_df["variable"]  == var)
        ] if val_df is not None and len(val_df) else pd.DataFrame()

        fit_tier = _vdf["fit_tier"].iloc[0] if not _vdf.empty else "UNKNOWN"
        var_safe = var.replace("/", "_").replace(" ", "_")[:40]
        tt_safe  = tt.replace(" ", "_").replace("-", "")
        main_key = (tt, g, var)

        if main_key in main_story_lookup:
            fig_id          = main_story_lookup[main_key]["figure_id"]
            story_theme     = main_story_lookup[main_key]["story_theme"]
            panel_label     = main_story_lookup[main_key]["panel_label"]
            fname           = f"MAIN_{fig_id}_{tt_safe}_{g}_{var_safe}_centile.png"
            volume_dest_dir = DIRS["main_figures"]
            repo_dest_dir   = REPO_DIRS["main_figures"]
            classif         = "MAIN"
        else:
            fig_id          = f"SFig_S{_sfig_counter}"
            story_theme     = "Supplementary reference set"
            panel_label     = ""
            fname           = f"SFIG_S{_sfig_counter}_{tt_safe}_{g}_{var_safe}_centile.png"
            volume_dest_dir = DIRS["supp_figures"]
            repo_dest_dir   = REPO_DIRS["other_figures"]
            classif         = "SUPPLEMENTARY"
            _sfig_counter += 1

        _fig_index.append({
            "figure_id":        fig_id,
            "file_name":        fname,
            "classification":   classif,
            "test_type":        tt,
            "gender":           g,
            "variable":         var,
            "distribution":     info["model"]["dist_class"].name,
            "fit_tier":         fit_tier,
            "story_theme":      story_theme,
            "panel_label":      panel_label,
            "volume_save_path": f"{volume_dest_dir}/{fname}",
            "repo_save_path":   str(repo_dest_dir / fname),
        })

fig_index_df = pd.DataFrame(_fig_index)
print(f"Figures classified:  MAIN={len(fig_index_df[fig_index_df.classification=='MAIN'])}  "
      f"SUPPLEMENTARY={len(fig_index_df[fig_index_df.classification=='SUPPLEMENTARY'])}")
if len(fig_index_df[fig_index_df.classification == 'MAIN']):
    print("\nCurated main-figure story set:")
    display(
        fig_index_df[fig_index_df.classification == 'MAIN'][[
            'figure_id', 'story_theme', 'test_type', 'gender', 'variable', 'fit_tier'
        ]].sort_values(['figure_id'])
    )


# ─────────────────────────────────────────────────────────────────────────────
# 2. SAVE ALL CENTILE CURVE FIGURES
# ─────────────────────────────────────────────────────────────────────────────
_raw_col_sets = {k: set(v.columns.tolist()) for k, v in data_by_combo.items()}

for figure_dir in [REPO_DIRS["main_figures"], REPO_DIRS["other_figures"]]:
    for old_png in figure_dir.glob("*.png"):
        old_png.unlink()

for figure_dir in [DIRS["main_figures"], DIRS["supp_figures"]]:
    for old_png in Path(figure_dir).glob("*.png"):
        old_png.unlink()

for _, row in fig_index_df.iterrows():
    tt, g, var = row["test_type"], row["gender"], row["variable"]
    info       = results_all.get((tt, g), {}).get(var)
    if info is None:
        continue
    raw_data = data_by_combo.get((tt, g))
    raw_cols = _raw_col_sets.get((tt, g), set())
    plot_centile_curves(
        info["centiles"], var, tt, g,
        raw_data    = raw_data if var in raw_cols else None,
        raw_col_set = raw_cols,
        save_path   = row["repo_save_path"]
    )
    shutil.copy2(row["repo_save_path"], row["volume_save_path"])

print(
    f"Saved {len(fig_index_df)} centile curve figures at {EXPORT_DPI} DPI "
    f"to repo folders + publication volume."
)


# ─────────────────────────────────────────────────────────────────────────────
# 3. EMPIRICAL vs NOMINAL COVERAGE TABLE (per age band — primary cited metric)
# ─────────────────────────────────────────────────────────────────────────────
# This is the key accuracy table (proportion of observations below each fitted
# centile vs the nominal proportion)  —  mirrors SLOfit supplement Table 2
# and is cited as the standard calibration check (van Buuren & Fredriks 2001).

def coverage_by_age_band(test_type, gender, var, model_info, raw_data,
                          n_bands=4, tol=0.03):
    """Return per-age-band empirical vs nominal coverage for all centiles."""
    dc     = model_info["dist_class"]
    age_v  = raw_data["age_at_test"].values
    y_v    = raw_data[var].values
    mask   = np.isfinite(y_v) & np.isfinite(age_v)
    age_v, y_v = age_v[mask], y_v[mask]

    # Age bands
    q_edges = np.quantile(age_v, np.linspace(0, 1, n_bands + 1))
    rows = []
    for i in range(n_bands):
        lo, hi  = q_edges[i], q_edges[i + 1]
        band_m  = (age_v >= lo) & (age_v <= hi)
        ab_age  = age_v[band_m]
        ab_y    = y_v[band_m]
        if len(ab_y) < 5:
            continue
        a2d   = ab_age.reshape(-1, 1)
        mu    = (np.exp(model_info["gam_mu"].predict(a2d))
                 if dc.needs_positive else model_info["gam_mu"].predict(a2d))
        sigma = (np.maximum(np.exp(model_info["gam_sigma"].predict(a2d)), 1e-4)
                 * model_info.get("sigma_correction", 1.0))
        nu, tau = model_info.get("nu"), model_info.get("tau")
        for p, lbl in zip(CENTILE_LEVELS, CENTILE_LABELS):
            if   dc.name == "BCCG": thr = dc.centile(p, mu, sigma, nu)
            elif dc.name == "BCT":  thr = dc.centile(p, mu, sigma, nu, tau)
            else:                   thr = dc.centile(p, mu, sigma)
            emp = float((ab_y < thr).mean())
            rows.append({
                "test_type":   test_type,
                "gender":      gender,
                "variable":    var,
                "age_band":    f"{lo:.0f}–{hi:.0f}",
                "n":           int(band_m.sum()),
                "centile":     lbl,
                "nominal_pct":    round(p * 100, 1),
                "empirical_pct":  round(emp * 100, 1),
                "abs_diff_pp":    round(abs(emp - p) * 100, 2),
                "within_tol":     abs(emp - p) < tol,
            })
    return pd.DataFrame(rows)

# Build age-band coverage table for every model
cov_agebands_rows = []
for (tt, g), combo in results_all.items():
    for var, info in combo.items():
        raw = info["raw_data"]
        _ab = coverage_by_age_band(tt, g, var, info["model"], raw)
        cov_agebands_rows.append(_ab)

cov_agebands_df = pd.concat(cov_agebands_rows, ignore_index=True)

# Save to Delta
(
    spark.createDataFrame(
        cov_agebands_df.astype({"within_tol": str})
    )
    .write.mode("overwrite").option("overwriteSchema", "true")
    .saveAsTable(f"{CATALOG}.gold.centile_coverage_ageband_study_a")
)
print(f"Saved → {CATALOG}.gold.centile_coverage_ageband_study_a")

# Preview: summary wide table (for supplementary)
cov_summary = (
    cov_agebands_df
    .groupby(["test_type", "gender", "centile"])
    .agg(
        mean_nominal=("nominal_pct",   "mean"),
        mean_empirical=("empirical_pct", "mean"),
        mean_abs_diff=("abs_diff_pp",   "mean"),
        pct_within_tol=("within_tol",   lambda x: round(100 * x.mean(), 1)),
    )
    .round(2)
    .reset_index()
)
print("\nAge-band coverage summary (means across all variables):")
display(
    cov_summary.pivot_table(
        index=["test_type", "gender"],
        columns="centile",
        values="mean_empirical",
        aggfunc="mean"
    ).round(1)
)

# Export as CSV supplement
cov_summary.to_csv(
    f"{DIRS['supp_tables']}/STable_S2_empirical_vs_nominal_coverage_by_ageband.csv",
    index=False
)
print("Saved → STable_S2_empirical_vs_nominal_coverage_by_ageband.csv")


# ─────────────────────────────────────────────────────────────────────────────
# 4. SUPPLEMENTARY TABLE — best-fit family + df + coverage per variable
# ─────────────────────────────────────────────────────────────────────────────
# Mirrors SLOfit Supplement Table 1 structure: family, df, coverage, Q-test
# Required by Journal of Sports Sciences reviewers to verify model choice

supp_model_table = (
    val_df.merge(
        dist_log_df[["test_type", "gender", "variable", "best_dist",
                     "loglik", "edf", "gaic"]],
        on=["test_type", "gender", "variable"],
        how="left",
    )
    [[
        "test_type", "gender", "variable", "best_dist",
        "n_obs", "edf", "gaic", "loglik",
        "mean_z", "sd_z", "skew_z",
        "q_chi2", "q_p",
        "n_cov_pass", "fit_tier",
    ]]
    .rename(columns={
        "best_dist":  "distribution",
        "edf":        "eff_df",
        "n_cov_pass": "centiles_within_tol",
        "q_p":        "q_test_p",
        "q_chi2":     "q_test_chi2",
    })
    .sort_values(["test_type", "gender", "variable"])
)

supp_model_table.to_csv(
    f"{DIRS['supp_tables']}/STable_S1_best_fit_family_df_coverage.csv",
    index=False
)
print("Saved → STable_S1_best_fit_family_df_coverage.csv")
display(supp_model_table.head(10))

# ─────────────────────────────────────────────────────────────────────────────
# 4b. MAIN TABLE 1 — sample characteristics
# ─────────────────────────────────────────────────────────────────────────────
table1_rows = []
for (tt, g) in VIABLE_COMBOS:
    sub = data_by_combo[(tt, g)]
    min_age, max_age = AGE_RANGES[(tt, g)]
    table1_rows.append({
        "test_type": tt,
        "gender": g,
        "n_tests": len(sub),
        "n_athletes": sub["profile_id"].nunique(),
        "n_sports": sub["sport"].nunique(),
        "min_age": round(sub["age_at_test"].min(), 1),
        "max_age": round(sub["age_at_test"].max(), 1),
        "mean_age": round(sub["age_at_test"].mean(), 1),
        "target_age_range": f"{min_age}–{max_age}",
        "is_marginal_combo": (tt, g) in MARGINAL_COMBOS,
    })

table1_df = pd.DataFrame(table1_rows).sort_values(["test_type", "gender"])
table1_df.to_csv(
    f"{DIRS['main_tables']}/Table_1_sample_characteristics.csv",
    index=False
)
print("Saved → Table_1_sample_characteristics.csv")

# ─────────────────────────────────────────────────────────────────────────────
# 4c. SUPPLEMENTARY TABLE S3 — feasibility matrix
# ─────────────────────────────────────────────────────────────────────────────
feas_rows = []
for (tt, g) in VIABLE_COMBOS:
    sub = df_raw[(df_raw["test_type"] == tt) & (df_raw["gender"] == g)].copy()
    age_min, age_max = sub["age_at_test"].min(), sub["age_at_test"].max()
    age_range_yrs = round(age_max - age_min, 1)
    n_required = max(80, round(age_range_yrs * 5))
    feas_rows.append({
        "test_type": tt,
        "gender": g,
        "n_tests": len(sub),
        "n_athletes": sub["profile_id"].nunique(),
        "n_sports": sub["sport"].nunique(),
        "min_age": round(age_min, 1),
        "max_age": round(age_max, 1),
        "age_range_yrs": age_range_yrs,
        "n_required": n_required,
        "pct_of_required": round(100 * len(sub) / max(n_required, 1), 1),
        "gamlss_feasibility": (
            "VIABLE" if (len(sub) >= n_required and sub["profile_id"].nunique() >= 40)
            else "MARGINAL" if (len(sub) >= n_required * 0.75 and sub["profile_id"].nunique() >= 20)
            else "INSUFFICIENT"
        ),
    })

feas_df = pd.DataFrame(feas_rows).sort_values(["test_type", "gender"])
feas_df.to_csv(
    f"{DIRS['supp_tables']}/STable_S3_full_feasibility_matrix.csv",
    index=False
)
print("Saved → STable_S3_full_feasibility_matrix.csv")

# ─────────────────────────────────────────────────────────────────────────────
# 4d. SUPPLEMENTARY TABLE S4 — GAIC vs BIC sensitivity
# ─────────────────────────────────────────────────────────────────────────────
s4_rows = []
for (tt, g), combo in results_all.items():
    for var, info in combo.items():
        gt = info["gaic_table"].copy()
        n_obs = len(info["raw_data"])
        if "loglik" in gt.columns:
            gt["bic"] = -2 * gt["loglik"] + np.log(max(n_obs, 2)) * gt["edf"]
        else:
            gt["bic"] = np.nan
        gt["test_type"] = tt
        gt["gender"] = g
        gt["variable"] = var
        gt["n_obs"] = n_obs
        s4_rows.append(gt)

s4_df = pd.concat(s4_rows, ignore_index=True)
s4_df.to_csv(
    f"{DIRS['supp_tables']}/STable_S4_gaic_bic_sensitivity.csv",
    index=False
)
print("Saved → STable_S4_gaic_bic_sensitivity.csv")

# ─────────────────────────────────────────────────────────────────────────────
# 4e. SUPPLEMENTARY TABLE S5 — complete normative centiles
# ─────────────────────────────────────────────────────────────────────────────
final_df.to_csv(
    f"{DIRS['supp_tables']}/STable_S5_complete_normative_centiles.csv",
    index=False
)
print("Saved → STable_S5_complete_normative_centiles.csv")


# ─────────────────────────────────────────────────────────────────────────────
# 5. FIGURE INDEX (main + supplementary)
# ─────────────────────────────────────────────────────────────────────────────
main_figs = fig_index_df[fig_index_df.classification == "MAIN"].copy()
supp_figs = fig_index_df[fig_index_df.classification == "SUPPLEMENTARY"].copy()

main_figs.to_csv(f"{DIRS['manuscript_structure']}/main_figures_index.csv", index=False)
supp_figs.to_csv(f"{DIRS['manuscript_structure']}/supplementary_figures_index.csv", index=False)

print(f"main_figures_index.csv        ({len(main_figs)} rows)")
print(f"supplementary_figures_index.csv ({len(supp_figs)} rows)")

print("\nFigure index preview:")
display(fig_index_df[["figure_id", "classification", "test_type",
                        "gender", "variable", "distribution", "fit_tier"]].head(20))

# COMMAND ----------

# DBTITLE 1,Manuscript Structure Files
# ─────────────────────────────────────────────────────────────────────────────
# 6_MANUSCRIPT_STRUCTURE: manuscript_content_map.csv
# ─────────────────────────────────────────────────────────────────────────────

upstream_notebooks = {
    "data_collection": "01_vald_extract_databricks",
    "aggregation": "02_merge_by_test_type",
    "cleansing": "03_gold_clean",
    "eda_feasibility": "04_gold_eda",
}

upstream_context_note = (
    "Upstream workflow context: "
    f"{upstream_notebooks['data_collection']} (VALD extraction and data collection), "
    f"{upstream_notebooks['aggregation']} (trial merging and test-type aggregation), "
    f"{upstream_notebooks['cleansing']} (session-level cleansing and derived variables), and "
    f"{upstream_notebooks['eda_feasibility']} (cohort profiling, feasibility matrices, age-range trimming, and sport-pooling checks)."
)

content_map = pd.DataFrame([
    # INTRODUCTION
    {"section": "INTRODUCTION", "content_item": "Background",
     "description": "Why age/sex-specific ForceDecks centile norms are needed for athletes",
     "source": "literature", "table": "", "figure": "", "supplementary_item": "",
     "priority": "ESSENTIAL", "reason": "Sets the scientific rationale",
     "author_review_required": "N"},
    {"section": "INTRODUCTION", "content_item": "Study aims",
     "description": "multi-test ForceDecks GAMLSS centile pipeline for athletes",
     "source": "study", "table": "", "figure": "", "supplementary_item": "",
     "priority": "ESSENTIAL", "reason": "Positions the paper",
     "author_review_required": "N"},

    # METHODS
    {"section": "METHODS", "content_item": "Study population",
     "description": "ForceDecks cohort: n, sex distribution, sport spread, age range, inclusion/exclusion for the final analytic cohort assembled upstream before centile modelling",
     "source": "Table_1 + 01_vald_extract_databricks/02_merge_by_test_type/03_gold_clean/04_gold_eda", "table": "Table 1", "figure": "", "supplementary_item": "",
     "priority": "ESSENTIAL", "reason": "Required by JSS reviewers",
     "author_review_required": "N"},
    {"section": "METHODS", "content_item": "Upstream data assembly",
     "description": "Data collection, trial merging, session-date aggregation, cleansing, derived-variable creation, cohort trimming, and feasibility QC were completed in upstream notebooks before GAMLSS modelling. " + upstream_context_note,
     "source": "01_vald_extract_databricks → 02_merge_by_test_type → 03_gold_clean → 04_gold_eda", "table": "", "figure": "", "supplementary_item": "STable S3",
     "priority": "ESSENTIAL", "reason": "Gives downstream manuscript readers full pipeline provenance",
     "author_review_required": "N"},
    {"section": "METHODS", "content_item": "Feasibility analysis",
     "description": "Why all sports were pooled and how age-range trimming was set after the upstream aggregation/EDA workflow (n~5/yr rule, sparse-band review, feasibility matrices)",
     "source": "01_vald_extract_databricks/02_merge_by_test_type/03_gold_clean/04_gold_eda + Cells 1-3", "table": "", "figure": "", "supplementary_item": "STable S3",
     "priority": "ESSENTIAL", "reason": "Justifies pooled design",
     "author_review_required": "N"},
    {"section": "METHODS", "content_item": "GAMLSS modeling framework",
     "description": "6 candidate families, GAIC(k=3) primary selection, BIC/SBC sensitivity",
     "source": "Cells 13-18", "table": "", "figure": "", "supplementary_item": "STable S1",
     "priority": "ESSENTIAL", "reason": "Core statistical method",
     "author_review_required": "N"},
    {"section": "METHODS", "content_item": "Model validation",
     "description": "Empirical vs nominal centile coverage, quantile residuals, Q-test, worm plots",
     "source": "Cell 19/21", "table": "", "figure": "", "supplementary_item": "STable S2",
     "priority": "ESSENTIAL", "reason": "All cited; required for JSS",
     "author_review_required": "N"},

    # RESULTS
    {"section": "RESULTS", "content_item": "Sample characteristics",
     "description": "n, age, sex, and test-type breakdown for the final analytic cohort carried forward from upstream data collection, aggregation, cleansing, and feasibility notebooks",
     "source": "01_vald_extract_databricks/02_merge_by_test_type/03_gold_clean/04_gold_eda + Cell 3 / data_by_combo", "table": "Table 1", "figure": "",
     "supplementary_item": "STable S3",
     "priority": "ESSENTIAL", "reason": "Standard for normative reference paper",
     "author_review_required": "N"},
    {"section": "RESULTS", "content_item": "Analytic cohort provenance",
     "description": "Results text should briefly note that the centile models use a cohort assembled upstream via extraction, trial merging, session-date aggregation, gold-table cleansing, and feasibility-led trimming/pooling decisions so downstream readers and tools have full context. " + upstream_context_note,
     "source": "01_vald_extract_databricks → 02_merge_by_test_type → 03_gold_clean → 04_gold_eda", "table": "Table 1", "figure": "",
     "supplementary_item": "STable S3",
     "priority": "ESSENTIAL", "reason": "Preserves full pipeline context in the Results narrative",
     "author_review_required": "N"},
    {"section": "RESULTS", "content_item": "Centile curves — representative MAIN",
     "description": "A curated, story-led MAIN figure set spanning key performance constructs (global jump outcome, reactive strength, unilateral propulsion, and unilateral landing/braking), exported with a journal-appropriate print-safe monochrome palette, layered grayscale bands, and line-style differentiation for centiles",
     "source": "fig_index_df [MAIN]", "table": "", "figure": "Figures 1–N",
     "supplementary_item": "",
     "priority": "ESSENTIAL", "reason": "Primary scientific output",
     "author_review_required": "N"},
    {"section": "RESULTS", "content_item": "Model selection summary",
     "description": "Distribution selected, GAIC, loglik, eff df per variable/sex",
     "source": "STable_S1_best_fit_family_df_coverage.csv",
     "table": "", "figure": "", "supplementary_item": "STable S1",
     "priority": "SUPPLEMENTARY", "reason": "Too many rows for main; goes to supplement",
     "author_review_required": "N"},
    {"section": "RESULTS", "content_item": "Empirical vs nominal coverage",
     "description": "Per-centile % below fitted centile vs target (van Buuren & Fredriks 2001)",
     "source": "STable_S2_empirical_vs_nominal_coverage_by_ageband.csv",
     "table": "", "figure": "", "supplementary_item": "STable S2",
     "priority": "ESSENTIAL", "reason": "Primary cited accuracy check",
     "author_review_required": "N"},
    {"section": "RESULTS", "content_item": "Worm plots",
     "description": "Per-model worm plots for all retained variables",
     "source": "run_validation worm_plot()", "table": "",
     "figure": "SFig worm plots",
     "supplementary_item": "Supplementary Figures (diagnostics)",
     "priority": "SUPPLEMENTARY",
     "reason": "All worm plots in supplement; text summary in main Results",
     "author_review_required": "N"},
    {"section": "RESULTS", "content_item": "All centile curves — supplementary",
     "description": "All SFig_S* centile curve figures across all variables",
     "source": "fig_index_df [SUPPLEMENTARY]",
     "table": "", "figure": "SFig S1+",
     "supplementary_item": "Supplementary Figures",
     "priority": "SUPPLEMENTARY", "reason": "Comprehensive normative resource",
     "author_review_required": "N"},
    {"section": "RESULTS", "content_item": "GAIC + BIC sensitivity table",
     "description": "All candidate distributions ranked by GAIC and BIC/SBC for every variable",
     "source": "dist_log_df gaic_table",
     "table": "", "figure": "",
     "supplementary_item": "STable S4",
     "priority": "SUPPLEMENTARY",
     "reason": "Sensitivity/robustness check; too large for main",
     "author_review_required": "N"},

    # DISCUSSION
    {"section": "DISCUSSION", "content_item": "Comparison to SLOfit",
     "description": "How this study extends Blagus et al. 2023 (athlete-specific, multi-test, ForceDecks)",
     "source": "author", "table": "", "figure": "", "supplementary_item": "",
     "priority": "ESSENTIAL", "reason": "Positions the paper in existing literature",
     "author_review_required": "Y"},
    {"section": "DISCUSSION", "content_item": "Limitations",
     "description": "Sport pooling, age-range trimming, MARGINAL flags, sex differences in n",
     "source": "author", "table": "", "figure": "", "supplementary_item": "",
     "priority": "ESSENTIAL", "reason": "Required for balanced reporting",
     "author_review_required": "Y"},

    # CONCLUSION
    {"section": "CONCLUSION", "content_item": "Central claim",
     "description": "First fully-validated, multi-test ForceDecks GAMLSS athlete centile reference",
     "source": "author", "table": "", "figure": "", "supplementary_item": "",
     "priority": "ESSENTIAL", "reason": "Core contribution statement",
     "author_review_required": "Y"},
])

content_map.to_csv(
    f"{DIRS['manuscript_structure']}/manuscript_content_map.csv", index=False
)
print("Saved → manuscript_content_map.csv")
display(content_map)


# ─────────────────────────────────────────────────────────────────────────────
# 6_MANUSCRIPT_STRUCTURE: output_decision_log.csv
# ─────────────────────────────────────────────────────────────────────────────

# Build decision log from the figure index + static table entries
_static_outputs = [
    {"output_id": "T1",  "output_name": "Table 1 — Sample characteristics",
     "output_type": "table", "classification": "MAIN TABLE",
     "reason": "Essential for any normative paper",
     "primary_research_question": "Who was studied?",
     "main_manuscript_candidate": "Y", "supplementary_candidate": "N",
     "redundancy": "N", "author_review_required": "N"},
    {"output_id": "ST1", "output_name": "STable S1 — Best-fit family, df, Q-test",
     "output_type": "table", "classification": "SUPPLEMENTARY TABLE",
     "reason": "Model selection detail; too large for main text",
     "primary_research_question": "Which distribution was selected and why?",
     "main_manuscript_candidate": "N", "supplementary_candidate": "Y",
     "redundancy": "N", "author_review_required": "N"},
    {"output_id": "ST2", "output_name": "STable S2 — Empirical vs nominal coverage by age band",
     "output_type": "table", "classification": "SUPPLEMENTARY TABLE",
     "reason": "Primary cited accuracy check (van Buuren & Fredriks 2001)",
     "primary_research_question": "Are the centile curves well calibrated?",
     "main_manuscript_candidate": "N", "supplementary_candidate": "Y",
     "redundancy": "N", "author_review_required": "N"},
    {"output_id": "ST3", "output_name": "STable S3 — Full feasibility matrix",
     "output_type": "table", "classification": "SUPPLEMENTARY TABLE",
     "reason": "Justifies pooling and age-range decisions",
     "primary_research_question": "Why were these combinations selected?",
     "main_manuscript_candidate": "N", "supplementary_candidate": "Y",
     "redundancy": "N", "author_review_required": "N"},
    {"output_id": "ST4", "output_name": "STable S4 — Full GAIC + BIC comparison",
     "output_type": "table", "classification": "SUPPLEMENTARY TABLE",
     "reason": "Sensitivity analysis: GAIC vs BIC selector agreement",
     "primary_research_question": "Does model selection change under BIC?",
     "main_manuscript_candidate": "N", "supplementary_candidate": "Y",
     "redundancy": "N", "author_review_required": "Y"},
]

_fig_log = [
    {
        "output_id":  r["figure_id"],
        "output_name": r["file_name"],
        "output_type": "figure",
        "classification": r["classification"] + " FIGURE",
        "reason": ((f"Curated main-text panel for {r['story_theme']}"
                    if r["classification"] == "MAIN"
                    else "Complete normative reference — supplement")),
        "primary_research_question": "What are the normative centile profiles?",
        "main_manuscript_candidate": ("Y" if r["classification"] == "MAIN" else "N"),
        "supplementary_candidate":   ("N" if r["classification"] == "MAIN" else "Y"),
        "redundancy": "N",
        "author_review_required": "N",
    }
    for _, r in fig_index_df.iterrows()
]

decision_log = pd.DataFrame(_static_outputs + _fig_log)
decision_log.to_csv(
    f"{DIRS['manuscript_structure']}/output_decision_log.csv", index=False
)
print("Saved → output_decision_log.csv")
display(decision_log.head(15))

# ─────────────────────────────────────────────────────────────────────────────
# 6_MANUSCRIPT_STRUCTURE: main/supplementary table indexes
# ─────────────────────────────────────────────────────────────────────────────
main_tables_index = pd.DataFrame([
    {
        "table_id": "Table 1",
        "table_name": "Sample characteristics",
        "classification": "MAIN",
        "file_name": "Table_1_sample_characteristics.csv",
        "reason": "Essential cohort description for the main manuscript, tied back to the upstream extraction, aggregation, cleansing, and feasibility workflow",
        "author_review_required": "Y",
    },
])

supplementary_tables_index = pd.DataFrame([
    {
        "table_id": "STable S1",
        "table_name": "Best-fit family, effective df, GAIC, Q-test",
        "classification": "SUPPLEMENTARY",
        "file_name": "STable_S1_best_fit_family_df_coverage.csv",
        "reason": "Full model-selection and validation support",
        "author_review_required": "N",
    },
    {
        "table_id": "STable S2",
        "table_name": "Empirical vs nominal centile coverage by age band",
        "classification": "SUPPLEMENTARY",
        "file_name": "STable_S2_empirical_vs_nominal_coverage_by_ageband.csv",
        "reason": "Primary cited calibration table",
        "author_review_required": "N",
    },
    {
        "table_id": "STable S3",
        "table_name": "Full feasibility matrix",
        "classification": "SUPPLEMENTARY",
        "file_name": "STable_S3_full_feasibility_matrix.csv",
        "reason": "Supports sport pooling and age-range trimming decisions and documents the upstream aggregation/cleaning workflow behind those decisions",
        "author_review_required": "Y",
    },
    {
        "table_id": "STable S4",
        "table_name": "GAIC and BIC sensitivity comparison",
        "classification": "SUPPLEMENTARY",
        "file_name": "STable_S4_gaic_bic_sensitivity.csv",
        "reason": "Sensitivity analysis for model selection",
        "author_review_required": "Y",
    },
    {
        "table_id": "STable S5",
        "table_name": "Complete normative centile tables",
        "classification": "SUPPLEMENTARY",
        "file_name": "STable_S5_complete_normative_centiles.csv",
        "reason": "Comprehensive reference values for end users",
        "author_review_required": "Y",
    },
])

main_tables_index.to_csv(
    f"{DIRS['manuscript_structure']}/main_tables_index.csv", index=False
)
supplementary_tables_index.to_csv(
    f"{DIRS['manuscript_structure']}/supplementary_tables_index.csv", index=False
)
print("Saved → main_tables_index.csv")
print("Saved → supplementary_tables_index.csv")


# ─────────────────────────────────────────────────────────────────────────────
# 6_MANUSCRIPT_STRUCTURE: recommended_manuscript_structure.md
# ─────────────────────────────────────────────────────────────────────────────

# Derive figure list for structure doc dynamically
_main_fig_list = "\n".join(
    f"  - {r['figure_id']} ({r['story_theme']}): {r['test_type']} {r['gender']} — {r['variable']} [{r['distribution']}]"
    for _, r in fig_index_df[fig_index_df.classification == "MAIN"].sort_values(["figure_id"]).iterrows()
)
_sfig_list = "\n".join(
    f"  - {r['figure_id']}: {r['test_type']} {r['gender']} — {r['variable']} [{r['distribution']}]"
    for _, r in fig_index_df[fig_index_df.classification == "SUPPLEMENTARY"].iterrows()
)

structure_md = f"""# Recommended Manuscript Structure
# Journal of Sports Sciences — Study A
# Generated automatically from notebook pipeline

---

## UPSTREAM WORKFLOW CONTEXT
- `01_vald_extract_databricks`: VALD extraction and data collection
- `02_merge_by_test_type`: trial merging and test-type aggregation
- `03_gold_clean`: session-level cleansing and derived variables
- `04_gold_eda`: cohort profiling, feasibility matrices, age-range trimming, and sport-pooling checks
- Current notebook: downstream GAMLSS modelling, validation, centile export, and manuscript packaging

## FIGURE STYLING CONTEXT
- Main and supplementary centile figures are exported in a Journal of Sports Sciences-ready style.
- Line colors are constrained to a print-safe monochrome palette, with centiles separated primarily by line type/weight rather than hue.
- P10–P90 and P25–P75 bands use grayscale fills chosen to remain interpretable in PDF and print.
- Raw observations remain visible as low-alpha grey points so the fitted centiles remain dominant.

---

## INTRODUCTION
- Background: need for athlete-specific, age/sex normative centile references
- Gap: no existing ForceDecks multi-test GAMLSS centile database
- Aims: develop, validate, and publish sex-specific, age-specific centile curves
  for all viable ForceDecks jump-test combinations

---

## METHODS

### 2.0 Upstream Data Assembly
- Before centile modelling, the cohort was assembled in upstream notebooks that handled
  data collection, trial merging, session-date aggregation, gold-table cleansing,
  derived-variable creation, feasibility matrices, age-range trimming, and sport pooling.
- Workflow provenance: `01_vald_extract_databricks` → `02_merge_by_test_type` →
  `03_gold_clean` → `04_gold_eda` → current GAMLSS notebook.
- Results and tables in this notebook therefore describe the final analytic cohort produced
  by that upstream workflow, not a raw export.

### 2.1 Participants
- ForceDecks cohort: total n, sex split, age range, sports represented
- Source: **Table 1** (sample characteristics), derived from the upstream extraction,
  aggregation, cleansing, and feasibility notebooks
- Inclusion/exclusion: age 10–38 depending on test, gender IN (Male, Female), n≥80

### 2.2 Measures
- VALD ForceDecks dual force platform
- Test types: CMJ, Drop Jump, Single-Leg Jump, Squat Jump, SLLAH, SLHAR, SLDJ
- Metrics: all-positive ForceDecks export variables that passed >80% data availability

### 2.3 Feasibility Analysis
- Rationale for sport pooling: **STable S3** (sport-level n insufficient)
- Age range determination: ≥5 obs/year rule (Cole & Green 1992)
- Feasibility and trimming decisions were informed by the upstream aggregation and EDA
  notebooks before the final GAMLSS cohort was locked.

### 2.4 Statistical Modelling: GAMLSS
- Candidate distributions: NO, GA, LN, WEI, BCCG, BCT
- Smoothing: penalized B-splines on age for mu and sigma
- Model selection: GAIC(k=3) primary (Rigby & Stasinopoulos 2005)
- Sensitivity check: BIC/SBC comparison — **STable S4**
- Sex-stratified models fitted independently

### 2.5 Model Validation
- **Primary cited metrics (required for JSS reviewers):**
  1. Empirical vs nominal centile coverage by age band (van Buuren & Fredriks 2001;
     Cole & Green 1992) — **STable S2**
  2. Quantile residual calibration: mean z ≈ 0, SD z ≈ 1 (Rigby & Stasinopoulos 2005)
  3. Q-test chi-square on centile band counts (Cole & Green 1992)
  4. Worm plots (van Buuren & Fredriks 2001) — supplementary diagnostic figures
- **Secondary study-defined QC (supplementary only, not primary claims):**
  Mean absolute coverage error, centile-crossing count, ROBUST/GOOD/POOR tiers

---

## RESULTS

### 3.1 Study Population
- **Table 1**: cohort size, sex, sport, age per test-type combination
- Results text should note that this analytic cohort was assembled upstream through data
  collection, session-level aggregation, cleansing, derived-variable creation, and
  feasibility-led trimming/pooling before centile fitting.
- Provenance chain: `01_vald_extract_databricks` → `02_merge_by_test_type` →
  `03_gold_clean` → `04_gold_eda`.

### 3.2 Centile Curves — Main Figures
- Main figures should be arranged as a compact, story-led panel sequence rather than a long list of near-duplicate outputs.
- Recommended narrative flow: global jump outcome → reactive strength → unilateral propulsion → unilateral landing/braking.
- Within each figure theme, Female and Male panels should be paired side by side where available for a neat journal layout and faster visual comparison.
{_main_fig_list}

### 3.3 Model Validation Summary
- Quantile residual calibration: mean z, SD z summary across all models
- Q-test pass rate across all models
- Empirical vs nominal coverage summary (text; detail in STable S2)

### 3.4 Sex Differences
- Brief narrative supported by main figures

---

## DISCUSSION
- Comparison to SLOfit (Blagus et al. 2023 JSCR): design, scope, validation differences
- Practical applications for talent identification, return-to-sport, surveillance
- Limitations: pooled sports, age-range trimming, MARGINAL combos flagged

---

## CONCLUSION
- First fully-validated, multi-test, sex-specific ForceDecks GAMLSS centile reference
  for athletes using all cited diagnostic metrics

---

## SUPPLEMENTARY MATERIAL

### Tables
- **STable S1**: Best-fit distribution family, effective df, GAIC, loglik, Q-test per variable
- **STable S2**: Empirical vs nominal centile coverage by age band (primary calibration check)
- **STable S3**: Full feasibility matrix (test_type × sport × gender)
- **STable S4**: Full GAIC + BIC/SBC comparison across all candidate distributions
- **STable S5**: Complete normative centile tables (P3–P97 by age) for all variables

### Figures
{_sfig_list}

---

## FIGURE/TABLE DECISION RULES APPLIED
- MAIN: curated thematic figure set emphasizing distinct performance constructs, with paired Female/Male panels where available
- SUPPLEMENTARY: all remaining variables; all worm plots
- MAIN vs SUPP boundary: redundancy checked — same information not in both
- Mean absolute coverage error not used as a primary fit claim (study-defined; see Methods note)
"""

with open(f"{DIRS['manuscript_structure']}/recommended_manuscript_structure.md", "w") as f:
    f.write(structure_md)
print("Saved → recommended_manuscript_structure.md")
print("\n" + "═"*70)
print("  ALL PUBLICATION OUTPUTS SAVED")
print("═"*70)
print(f"  Volume root : {PUB_VOL}")
print(f"  Main figs   : {DIRS['main_figures']}")
print(f"  Supp figs   : {DIRS['supp_figures']}")
print(f"  Tables      : {DIRS['supp_tables']}")
print(f"  Structure   : {DIRS['manuscript_structure']}")