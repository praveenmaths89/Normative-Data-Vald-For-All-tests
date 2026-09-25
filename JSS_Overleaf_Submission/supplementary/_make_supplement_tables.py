#!/usr/bin/env python3
"""Build the LaTeX tables of the supplement from the published results.

Reads R_pipeline/results/tables/{main,supplementary}/*.csv and writes
STable_S1.tex ... STable_S12.tex next to this script. Nothing is typed by hand:
every number in a supplementary table comes from a CSV, so re-running
analysis.R and this script refreshes the supplement.

Usage: python3 _make_supplement_tables.py   (paths resolve from this file)
"""
import csv
import re
import statistics as st
from collections import Counter, defaultdict
from pathlib import Path

HERE = Path(__file__).resolve().parent
RES = HERE.parents[1] / "R_pipeline" / "results" / "tables"
SUP, MAIN = RES / "supplementary", RES / "main"

FAMILIES = ["NO", "GA", "LN", "WEI", "BCCG", "BCT", "BCPE"]
TEST_LABEL = {"CMJ": "CMJ", "Drop Jump": "Drop jump", "Single-Leg Jump": "Single-leg jump",
              "Squat Jump": "Squat jump", "SLLAH": "SLLAH", "SLHAR": "SLHAR", "SLDJ": "SLDJ"}
SEX = {"Female": "F", "Male": "M"}


def read(path):
    with open(path, newline="", encoding="utf-8") as f:
        return list(csv.DictReader(f))


def esc(s):
    s = str(s)
    for a, b in (("\\", "\\textbackslash{}"), ("&", "\\&"), ("%", "\\%"), ("$", "\\$"), ("#", "\\#"),
                 ("_", " "), ("{", "\\{"), ("}", "\\}"), ("~", "\\textasciitilde{}"), ("^", "\\textasciicircum{}")):
        s = s.replace(a, b)
    return s


def num(x, d=2):
    if x in ("", "NA", None):
        return "--"
    return f"{float(x):.{d}f}"


def pval(x):
    if x in ("", "NA", None):
        return "--"
    x = float(x)
    return "$<$.001" if x < 0.001 else f"{x:.3f}".lstrip("0")


def thousands(x):
    return f"{int(round(float(x))):,}".replace(",", "{,}")


def write(name, body):
    (HERE / name).write_text(body, encoding="utf-8")
    print("wrote", name)


def hs(*lines):
    """Header cell broken over lines."""
    return "\\shortstack{" + "\\\\".join(lines) + "}"


def tabular(cols, header, rows, size="\\small", tabcolsep=4, extra_after=None):
    cols = re.sub(r"p\{", r">{\\raggedright\\arraybackslash}p{", cols)   # left-aligned narrow text columns
    out = [f"\\begingroup\n{size}\n\\setlength{{\\tabcolsep}}{{{tabcolsep}pt}}",
           f"\\begin{{tabular}}{{@{{}}{cols}@{{}}}}", "\\toprule", " & ".join(header) + " \\\\", "\\midrule"]
    for r in rows:
        out.append("\\midrule" if r == "MIDRULE" else " & ".join(r) + " \\\\")
    out += ["\\bottomrule", "\\end{tabular}", "\\endgroup"]
    return "\n".join(out) + "\n"


# ---------------------------------------------------------------------------
# S1: the models with the weakest coverage tests (all 935 are in the CSV)
s1 = read(SUP / "Table_S1_catalogue_diagnostics.csv")


def minq(r):
    v = [float(r[k]) for k in ("q1_p", "q2_p", "q3_p", "q4_p") if r[k] not in ("NA", "")]
    return min(v) if v else None


worst = sorted(s1, key=lambda r: float(r["coverage_chisq_p"]))[:20]
rows = [[TEST_LABEL[r["test_type"]], SEX[r["gender"]], esc(r["variable"]), r["family"], thousands(r["n_tests"]),
         thousands(r["n_athletes"]), pval(r["coverage_chisq_p"]), pval(minq(r))] for r in worst]
write("STable_S1.tex", tabular("l c p{5.0cm} l r r r r",
      ["Test", "Sex", "Variable", "Family", "Tests", "Athletes", "Coverage $p$", "Min.\\ $Q$ $p$"],
      rows, "\\footnotesize", 3))

# ---------------------------------------------------------------------------
# S2: mean empirical coverage by combination and centile
s2 = read(SUP / "Table_S2_coverage_by_combination.csv")
cents = ["P3", "P10", "P25", "P50", "P75", "P90", "P97"]
by = defaultdict(dict)
order = []
for r in s2:
    k = (r["test_type"], r["gender"])
    if k not in order:
        order.append(k)
    by[k][r["centile"]] = r
rows = [[TEST_LABEL[k[0]], SEX[k[1]]] + [f"{float(by[k][c]['mean_empirical']):.1f} ({float(by[k][c]['pct_within_interval']):.0f})"
                                          for c in cents] for k in order]
write("STable_S2.tex", tabular("l c " + "r" * 7, ["Test", "Sex"] + [hs(c, f"({c[1:]}\\%)") for c in cents],
      rows, "\\footnotesize", 2))

# ---------------------------------------------------------------------------
# S3: sample and expected precision
s3 = read(SUP / "Table_S3_sample_and_precision.csv")
rows = [[TEST_LABEL[r["test_type"]], SEX[r["gender"]], thousands(r["n_tests"]), thousands(r["n_athletes"]),
         r["n_sports"], num(r["min_age"], 1), num(r["max_age"], 1), num(r["mean_age"], 1),
         f"{float(r['expected_se_z_p3']):.3f}", "Yes" if r["meets_target_without_smoothing"] == "TRUE" else "No"]
        for r in s3]
write("STable_S3.tex", tabular("l c r r r r r r r c",
      ["Test", "Sex", "Tests", "Athletes", "Sports", hs("Min", "age"), hs("Max", "age"), hs("Mean", "age"), hs("Expected", "SE"), hs("SE", "$\\leq 0.152$")],
      rows, "\\small", 3))

# ---------------------------------------------------------------------------
# S4a / S4b: family chosen by SBC against AIC and GAIC(3)
def crosstab(col):
    m = Counter((r["family"], r[col]) for r in s1)
    rows = []
    for f in FAMILIES:
        rr = [m[(f, g)] for g in FAMILIES]
        rows.append([f] + [str(v) if v else "\\textperiodcentered" for v in rr] + [str(sum(rr))])
    tot = [sum(m[(f, g)] for f in FAMILIES) for g in FAMILIES]
    rows.append("MIDRULE")
    rows.append(["Total"] + [str(v) for v in tot] + [str(sum(tot))])
    return rows


hdr = ["SBC family"] + FAMILIES + ["Total"]
body = ("\\noindent\\textit{Family selected by AIC (columns) against the Schwarz criterion (rows).}\\par\\smallskip\n"
        + tabular("l " + "r" * 8, hdr, crosstab("family_aic"), "\\small", 5)
        + "\n\\medskip\\noindent\\textit{Family selected by GAIC(3), the WHO penalty (columns) against the Schwarz criterion (rows).}\\par\\smallskip\n"
        + tabular("l " + "r" * 8, hdr, crosstab("family_gaic3"), "\\small", 5))
write("STable_S4a.tex", body)

s4b = read(SUP / "Table_S4b_family_agreement_by_penalty.csv")
rows = [[TEST_LABEL[r["test_type"]], SEX[r["gender"]], r["models"], num(r["pct_agree_aic"], 1), num(r["pct_agree_gaic3"], 1)] for r in s4b]
n = len(s1)
rows += ["MIDRULE", ["All", "", str(n), f"{100 * sum(r['family'] == r['family_aic'] for r in s1) / n:.1f}",
                     f"{100 * sum(r['family'] == r['family_gaic3'] for r in s1) / n:.1f}"]]
write("STable_S4b.tex", tabular("l c r r r", ["Test", "Sex", "Models", "Agreement with AIC (\\%)", "Agreement with GAIC(3) (\\%)"],
      rows, "\\small", 5))

# ---------------------------------------------------------------------------
# S5: all seven centiles at representative ages for the eight main models
t3 = read(MAIN / "Table_3_main_model_diagnostics.csv")
grid = read(SUP / "Table_S5_all_centiles_0.5y_grid.csv")
gidx = {(r["test_type"], r["gender"], r["variable"], float(r["age"])): r for r in grid}
digits = {"3": 1, "4": 2, "5": 1, "6": 0}
rows = []
for m in t3:
    d = digits[m["figure"]]
    first = True
    for age in (10, 14, 18, 22):
        g = gidx.get((m["test_type"], m["gender"], m["variable"], float(age)))
        label = f"{esc(m['construct'])}, {m['gender'].lower()}" if first else ""
        first = False
        if g is None:
            rows.append([label, str(age)] + ["--"] * 7)
        else:
            rows.append([label, str(age)] + [(thousands(g[c]) if d == 0 else num(g[c], d)) for c in cents])
    rows.append("MIDRULE")
rows = rows[:-1]
write("STable_S5.tex", tabular("l r " + "r" * 7, ["Model", "Age"] + cents, rows, "\\footnotesize", 3))

# ---------------------------------------------------------------------------
# S6: sensitivity analyses
s6 = read(SUP / "Table_S6_sensitivity_summary.csv")
analyses = [("one_per_athlete", "One test per athlete"), ("untransformed_age", "Untransformed age"),
            ("without_outliers", "Outliers removed"), ("aic_choice", "AIC family"),
            ("gaic3_choice", "GAIC(3) family"), ("cv_best_choice", "CV-best penalty")]
cell = {(r["construct"], r["gender"], r["analysis"]): r for r in s6}
models = []
for r in s6:
    k = (r["construct"], r["gender"])
    if k not in models:
        models.append(k)
rows = []
for k in models:
    rr = [f"{esc(k[0])}, {k[1].lower()}"]
    for a, _ in analyses:
        c = cell.get((k[0], k[1], a))
        rr.append("--" if c is None else f"{float(c['median_abs_pct_diff']):.1f} ({float(c['max_abs_pct_diff']):.0f})")
    rows.append(rr)
heads6 = [hs("One test", "per athlete"), hs("Untrans-", "formed age"), hs("Outliers", "removed"), hs("AIC", "family"),
          hs("GAIC(3)", "family"), hs("CV-best", "penalty")]
write("STable_S6.tex", tabular("p{3.7cm} " + "r" * 6, ["Model"] + heads6, rows, "\\footnotesize", 3))

# ---------------------------------------------------------------------------
# S7: cross-validated coverage
s7 = read(SUP / "Table_S7_cross_validated_coverage.csv")
by = defaultdict(dict)
order = []
for r in s7:
    k = (r["construct"], r["gender"], r["n_held_out"])
    if k not in order:
        order.append(k)
    by[k][r["centile"]] = r
rows = [[f"{esc(k[0])}, {k[1].lower()}"] + [f"{float(by[k][c]['cv_empirical']):.1f}" for c in cents] + [k[2]] for k in order]
write("STable_S7.tex", tabular("p{3.7cm} " + "r" * 8, ["Model"] + [hs(c, f"({c[1:]}\\%)") for c in cents] + [hs("Held-out", "tests")],
      rows, "\\footnotesize", 3))

# ---------------------------------------------------------------------------
# S8: bootstrap precision, summarised per main model
s8 = read(SUP / "Table_S8_bootstrap_precision.csv")
target = 0.152
g = defaultdict(lambda: defaultdict(dict))
for r in s8:
    g[(r["construct"], r["gender"])][float(r["age"])][r["centile"]] = r
rows = []
for m in t3:
    d = g[(m["construct"], m["gender"])]
    ages = sorted(d)
    ok = [a for a in ages if all(float(d[a][c]["se_z"]) <= target for c in ("P3", "P97"))]
    se3 = st.median(float(d[a]["P3"]["se_z"]) for a in ages)
    se97 = st.median(float(d[a]["P97"]["se_z"]) for a in ages)
    hw3 = st.median(float(d[a]["P3"]["half_width_95"]) for a in ages)
    hw97 = st.median(float(d[a]["P97"]["half_width_95"]) for a in ages)
    dd = digits[m["figure"]]
    rows.append([f"{esc(m['construct'])}, {m['gender'].lower()}", str(len(ages)), str(len(ok)),
                 f"{ok[0]:.1f}--{ok[-1]:.1f}" if ok else "--", f"{se3:.2f}", f"{se97:.2f}",
                 num(hw3, max(dd, 1) if dd else 0), num(hw97, max(dd, 1) if dd else 0)])
write("STable_S8.tex", tabular("p{3.5cm} r r r r r r r",
      ["Model", "Ages", hs("Ages", "$\\leq 0.152$"), hs("Range", "(years)"), hs("Median", "SE P3"), hs("Median", "SE P97"), hs("Half-width", "P3"), hs("Half-width", "P97")],
      rows, "\\footnotesize", 3))

# ---------------------------------------------------------------------------
# S9: sample flow
s9 = read(SUP / "Table_S9_sample_flow.csv")
write("STable_S9.tex", tabular("p{9cm} r r", ["Step", "Rows", "Athletes"],
      [[esc(r["step"]), thousands(r["n_rows"]), thousands(r["n_athletes"])] for r in s9], "\\small", 5))

# ---------------------------------------------------------------------------
# S10: sample-size inputs
s10 = read(SUP / "Table_S10_sample_size_inputs.csv")


def s10val(v):
    v = v.replace("sqrt((1 + z^2 / 2) / n)", "@@SQRT@@").replace("z^2", "@@Z2@@")
    v = esc(v)
    return v.replace("@@SQRT@@", "$\\sqrt{(1 + z^{2}/2)/n}$").replace("@@Z2@@", "$z^{2}$")


write("STable_S10.tex", tabular("p{3.6cm} p{11.4cm}", ["Element", "Value"],
      [[esc(r["element"]), s10val(r["value"])] for r in s10], "\\small", 4))

# ---------------------------------------------------------------------------
# S11: penalty and knot cross-validation
s11 = read(SUP / "Table_S11_penalty_cross_validation.csv")
keys = [k for k in s11[0].keys() if k != "model"]
short = ["CMJ F", "CMJ M", "RSI F", "RSI M", "Power F", "Power M", "SLDJ F", "SLDJ M"]
model_rows = [r for r in s11 if not (r["model"].startswith("Mean over") or r["model"].startswith("Folds"))]
mean_row = next(r for r in s11 if r["model"].startswith("Mean over"))
folds_row = next(r for r in s11 if r["model"].startswith("Folds"))
assert len(model_rows) == len(short), "S11 model order changed; update the short labels"
head = ["Penalty $k$"] + short + ["Mean", hs("Zero-prob.", "folds")]
rows = []
for k in keys:
    rows.append([("$\\log n$ (SBC)" if k.startswith("log n") else esc(k))]
                + [num(r[k], 3) for r in model_rows] + [num(mean_row[k], 3), folds_row[k]])
write("STable_S11.tex", tabular("l " + "r" * (len(short) + 2), head, rows, "\\footnotesize", 3))

s11b = read(SUP / "Table_S11b_penalty_cross_validation_totals.csv")
write("STable_S11b.tex", tabular("l r r c r", ["Penalty $k$", "Mean loss", "SE", "Within 1 SE of best", "Models"],
      [[("$\\log n$ (SBC)" if r["k"].startswith("log n") else esc(r["k"])), f"{float(r['mean_loss']):.4f}", f"{float(r['se_loss']):.4f}",
        "Yes" if r["within_1se"] == "TRUE" else "No", r["models"]] for r in s11b], "\\small", 6))

s11c = read(SUP / "Table_S11c_knots_cross_validation.csv")
write("STable_S11c.tex", tabular("r r r c r", ["Intervals", "Mean loss", "SE", "Within 1 SE of best", "Models"],
      [[r["knots"], f"{float(r['mean_loss']):.4f}", f"{float(r['se_loss']):.4f}",
        "Yes" if r["within_1se"] == "TRUE" else "No", r["models"]] for r in s11c], "\\small", 6))

# ---------------------------------------------------------------------------
# S12: sports by age band
s12 = read(SUP / "Table_S12_sports_by_age.csv")
write("STable_S12.tex", tabular("l r r r l r", ["Age band (years)", "Tests", "Athletes", "Sports", "Largest sport", "Share of tests (\\%)"],
      [[esc(r["age_band"]).replace("<", "$<$"), thousands(r["tests"]), thousands(r["athletes"]), r["sports"],
        esc(r["largest_sport"]), r["largest_sport_pct"]] for r in s12], "\\small", 5))

# ---------------------------------------------------------------------------
# numbers quoted in the supplement's prose, printed for checking
n_cov_fail = sum(float(r["coverage_chisq_p"]) < 0.05 for r in s1)
n_q_fail = sum(r["pass_q"] == "FALSE" for r in s1)
print(f"models {len(s1)}; coverage test significant {n_cov_fail}; Q significant {n_q_fail}")
