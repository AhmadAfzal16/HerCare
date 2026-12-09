"""Reproduce the aggregate PERI_DEP audit without exporting any rows."""

from __future__ import annotations

import argparse
import hashlib
import json
from dataclasses import dataclass
from pathlib import Path

import numpy as np
import pandas as pd

from training.curated_data import MISSING_TOKENS, SOURCE_FIELDS, prepare_peri_dep


ML_ROOT = Path(__file__).resolve().parents[1]
PHQ_ITEMS = (
    "Little interest or pleasure in doing things",
    "Feeling down, depressed, or hopeless",
    "Trouble falling or staying sleep or sleeping too much",
    "Feeling tired or having little energy",
    "Poor appetite or overeating",
    "Feeling badabout yourself that you are failure or have let yourself or your family down",
    "Trouble concentrating on things, such as reading the newspaper or watching television",
    "Moving or speaking so slowly that other people could have Noticed.",
    "Thoughts that you would be better off dead, or of hurting yourself",
)
PHQ_TOTAL = "Scalling"
TARGET = "Labelling"
EDUCATION = ("uneducated", "primary", "middle", "matric", "intermediate", "graduation", "masters")
YES_NO = ("yes", "no")


@dataclass(frozen=True)
class Field:
    kind: str
    categories: tuple[str, ...] = ()
    bounds: tuple[int | None, int | None] | None = None
    tukey: bool = False


FIELDS = {
    "Age": Field("Integer years", bounds=(15, 55), tukey=True),
    "Gestational Age": Field("Integer gestational age", bounds=(1, None), tukey=True),
    "Number of sons": Field("Count", bounds=(0, None), tukey=True),
    "Number of daughters": Field("Count", bounds=(0, None), tukey=True),
    "Total Number of Children": Field("Count", bounds=(0, 20), tukey=True),
    "Gravida": Field("Category", ("primigravida", "multigravida")),
    "Female Education": Field("Ordered category", EDUCATION),
    "Husband Education": Field("Ordered category", EDUCATION),
    "Working Status": Field("Category", ("housewife", "working lady")),
    "Physical Health": Field("Category", ("healthy", "disable")),
    "Previous Miscarriage": Field("Binary category", YES_NO),
    "Sufficient Money for Basic Needs": Field("Binary category", YES_NO),
    "Current Appereance Acceptance": Field("Binary category", YES_NO),
    "Family System": Field("Category", ("joint", "nuclear")),
    "Male Gender Preference": Field("Binary category", YES_NO),
    "Relationship with Mother in-law": Field("Ordered category", ("poor", "moderate", "good")),
    **{name: Field("PHQ-9 item", bounds=(0, 3)) for name in PHQ_ITEMS},
    PHQ_TOTAL: Field("PHQ-9 total", bounds=(0, 27), tukey=True),
    TARGET: Field("Binary target", ("not", "depressed")),
}
APP_DECISIONS = {
    "Age": "Keep valid ages. Treat values outside the app range as missing. Fit a median with a missingness indicator.",
    "Total Number of Children": "Keep the recorded total and valid high counts. Verify any conflicts against source records before changing totals.",
    "Female Education": "Keep the ordered source categories. One-hot encoding gives the levels independent coefficients.",
    "Sufficient Money for Basic Needs": 'Keep yes and no. Encode unanswered as "unknown", never as no.',
    "Family System": "Keep joint and nuclear as categorical levels.",
    "Relationship with Mother in-law": "Keep poor, moderate and good as categories. A numeric code alone assumes spacing.",
}
CONTEXT_DECISIONS = {
    "Gravida": "Verify undocumented codes against the codebook or mark them as unknown before any future use.",
    "Current Appereance Acceptance": "Verify undocumented codes against the codebook or mark them as unknown before any future use.",
    "Male Gender Preference": "Preserve the blank as unknown in any future use.",
}


def valid_numbers(values: pd.Series, bounds: tuple[int | None, int | None]) -> pd.Series:
    numbers = pd.to_numeric(values, errors="coerce")
    valid = numbers.notna() & np.isfinite(numbers) & numbers.mod(1).eq(0)
    lower, upper = bounds
    if lower is not None:
        valid &= numbers.ge(lower)
    if upper is not None:
        valid &= numbers.le(upper)
    return numbers.where(valid).astype(float)


def tukey_summary(numbers: pd.Series) -> dict | None:
    if numbers.notna().sum() < 4:
        return None
    q1, q3 = (float(value) for value in numbers.quantile([0.25, 0.75]))
    iqr = q3 - q1
    if iqr == 0:
        return None
    low, high = q1 - 1.5 * iqr, q3 + 1.5 * iqr
    return {
        "q1": q1, "q3": q3, "lower_fence": low, "upper_fence": high,
        "below": int(numbers.lt(low).sum()), "above": int(numbers.gt(high).sum()),
    }


def profile_field(raw: pd.Series, retained: pd.Series, spec: Field) -> dict:
    profile = {
        "kind": spec.kind,
        "raw_missing": int(raw.isna().sum()),
        "retained_missing": int(retained.isna().sum()),
        "observed_distinct_nonmissing": int(retained.nunique()),
    }
    if spec.bounds is not None:
        valid = valid_numbers(retained, spec.bounds)
        raw_valid = valid_numbers(raw, spec.bounds)
        profile.update({
            "rule_bounds": spec.bounds,
            "raw_invalid": int((raw.notna() & raw_valid.isna()).sum()),
            "retained_invalid": int((retained.notna() & valid.isna()).sum()),
            "observed_valid_range": [float(valid.min()), float(valid.max())] if valid.notna().any() else None,
            "tukey": tukey_summary(valid) if spec.tukey else None,
        })
    else:
        profile.update({
            "raw_invalid": int((raw.notna() & ~raw.isin(spec.categories)).sum()),
            "retained_invalid": int((retained.notna() & ~retained.isin(spec.categories)).sum()),
            "allowed_category_counts": {key: int(retained.eq(key).sum()) for key in spec.categories},
            "tukey": None,
        })
    return profile


def audit(path: Path) -> dict:
    frame = pd.read_csv(path, dtype="string", keep_default_na=False)
    frame.columns = frame.columns.str.strip()
    extra = set(frame.columns) - set(FIELDS)
    missing = set(FIELDS) - set(frame.columns)
    if extra or missing or frame.columns.has_duplicates:
        raise ValueError(f"Unexpected PERI_DEP columns. Extra: {sorted(extra)}. Missing: {sorted(missing)}.")
    cleaned = frame.apply(lambda column: column.str.strip().str.casefold())
    cleaned = cleaned.mask(cleaned.isin(MISSING_TOKENS))
    retained = cleaned.loc[cleaned[TARGET].isin(FIELDS[TARGET].categories)].drop_duplicates()
    curated = prepare_peri_dep(frame)
    if len(retained) != len(curated.features):
        raise ValueError("Audit cohort disagrees with the M4 extraction.")
    profiles = {
        name: profile_field(cleaned[name], retained[name], FIELDS[name])
        for name in frame
    }
    source_total = valid_numbers(retained[PHQ_TOTAL], (0, 27))
    item_scores = pd.DataFrame({name: valid_numbers(retained[name], (0, 3)) for name in PHQ_ITEMS})
    sums = item_scores.sum(axis=1, min_count=len(PHQ_ITEMS))
    comparable = sums.notna() & source_total.notna()
    score_present = source_total.notna()
    count_cols = ("Total Number of Children", "Number of sons", "Number of daughters")
    total, sons, daughters = (valid_numbers(retained[name], FIELDS[name].bounds) for name in count_cols)
    count_difference = total - (sons + daughters)
    return {
        "schema_version": 1,
        "source_file": path.name,
        "source_sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
        "source_columns": len(frame.columns),
        "raw_missing_cells": int(cleaned.isna().sum().sum()),
        "retained_missing_cells": int(retained.isna().sum().sum()),
        "retained_rows_with_literal_missing": int(retained.isna().any(axis=1).sum()),
        "curated": curated.audit,
        "column_audit": profiles,
        "checks": {
            "phq_complete_and_comparable": int(comparable.sum()),
            "phq_incomplete_or_invalid_items": int(sums.isna().sum()),
            "phq_score_mismatches_among_comparable": int((comparable & sums.ne(source_total)).sum()),
            "source_score_and_label_comparable": int(score_present.sum()),
            "source_score_ge_10_label_mismatches": int(
                (score_present & source_total.ge(10).ne(retained[TARGET].eq("depressed"))).sum()
            ),
            "child_total_equals_subcounts": int(count_difference.eq(0).sum()),
            "child_total_exceeds_subcounts": int(count_difference.gt(0).sum()),
            "child_total_below_subcounts": int(count_difference.lt(0).sum()),
            "child_count_checks_unavailable": int(count_difference.isna().sum()),
        },
    }


def decision_for(name: str) -> str:
    if name in APP_DECISIONS:
        return APP_DECISIONS[name]
    if name in PHQ_ITEMS or name == PHQ_TOTAL:
        return "Exclude from predictors because it contributes to the target."
    if name == TARGET:
        return "Keep as the recorded current-screen outcome."
    return CONTEXT_DECISIONS.get(name, "Document as source context outside the six-input benchmark.")


def render(report: dict) -> str:
    c = report["curated"]
    checks = report["checks"]
    rows = c["curated_rows"]
    negatives, positives = c["class_counts"]["0"], c["class_counts"]["1"]
    findings = [
        "# PERI_DEP dataset audit",
        "",
        f"Source file `{report['source_file']}` has {c['source_rows']:,} rows and {report['source_columns']} fields. "
        f"The M4 extraction retained {rows:,} rows after removing "
        f"{c['normalised_duplicate_source_rows_removed']:,} normalized full-row duplicates and "
        f"{c['invalid_or_missing_target_rows_excluded']:,} rows with an unknown target. "
        f"The retained classes are {negatives:,} screen-negative ({negatives / rows:.1%}) "
        f"and {positives:,} screen-positive ({positives / rows:.1%}).",
        "",
        f"There are {c['feature_groups']:,} distinct six-input patterns with "
        f"{c['groups_with_conflicting_labels']:,} groups containing both labels. "
        "Group splits by the complete predictor pattern help prevent copies of the same pattern entering multiple folds. "
        "Participant IDs and visit dates are unavailable, so the split cannot establish participant-level independence. "
        "The source provides screening labels at collection, and there is no linked follow-up outcome in this file. "
        "[Zafar et al., Data in Brief (2025)](https://doi.org/10.1016/j.dib.2025.111621) · "
        "[Original dataset record, Zenodo](https://zenodo.org/records/11403247)",
        "",
        "## All source fields",
        "",
        "Whitespace, case and the declared missing tokens are normalized before review. "
        f"There are {report['raw_missing_cells']} literal missing cells in the raw CSV and "
        f"{report['retained_missing_cells']} missing cells in {report['retained_rows_with_literal_missing']} retained rows. "
        "Invalid counts exclude literal missing values. Numeric bounds validate values before computing Tukey fences. "
        "Percentiles use linear interpolation. The fences flag values outside Q1 − 1.5 × IQR and Q3 + 1.5 × IQR. "
        "A flag is a reason to inspect the value. Constrained ordinal PHQ-9 items and categorical fields use code validation. "
        "[Tukey (1977) as documented by NIST](https://www.itl.nist.gov/div898/software/dataplot/refman1/auxillar/boxplot.htm) · "
        "[NIST guidance on investigating outliers](https://www.itl.nist.gov/div898/handbook/eda/section3/eda35h.htm)",
        "",
        "| Field | Type | Missing raw → retained | Invalid raw → retained | Valid range or observed levels | Tukey fences and low/high flags | Decision |",
        "|---|---|---:|---:|---|---:|---|",
    ]
    for name, profile in report["column_audit"].items():
        observed_range = profile.get("observed_valid_range")
        observed = f"{observed_range[0]:g}–{observed_range[1]:g}" if observed_range else ", ".join(
            level for level, count in profile.get("allowed_category_counts", {}).items() if count
        )
        flags = profile["tukey"]
        tukey_text = (
            f"{flags['lower_fence']:g} to {flags['upper_fence']:g}, {flags['below']}/{flags['above']}"
            if flags is not None else "—"
        )
        findings.append(
            f"| {name} | {profile['kind']} | {profile['raw_missing']} → {profile['retained_missing']} | "
            f"{profile['raw_invalid']} → {profile['retained_invalid']} | {observed or '—'} | "
            f"{tukey_text} | {decision_for(name)} |"
        )
    findings.extend([
        "",
        "## Six M4 inputs after validation",
        "",
        "| Predictor | Missing before validation | Invalid values changed to missing | Final missing | Valid Tukey flags |",
        "|---|---:|---:|---:|---:|",
    ])
    for key, name in SOURCE_FIELDS.items():
        profile = report["column_audit"][name]
        flags = profile["tukey"]
        flag_text = str(flags["below"] + flags["above"]) if flags is not None else "—"
        findings.append(
            f"| `{key}` | {profile['retained_missing']} | {c['invalid_predictor_values_changed_to_missing'][key]} | "
            f"{c['missing_predictor_values'][key]} | {flag_text} |"
        )
    findings.extend([
        "",
        "## Cross-field checks",
        "",
        f"- The recorded score threshold of 10 reproduces the label on "
        f"{checks['source_score_and_label_comparable'] - checks['source_score_ge_10_label_mismatches']:,} "
        f"of {checks['source_score_and_label_comparable']:,} comparable rows. "
        f"The recorded score matches "
        f"{checks['phq_complete_and_comparable'] - checks['phq_score_mismatches_among_comparable']:,} "
        f"of {checks['phq_complete_and_comparable']:,} comparable nine-item sums. "
        f"There are {checks['phq_incomplete_or_invalid_items']} rows with incomplete items. Keep their recorded labels "
        "for the benchmark and flag them if running a complete-questionnaire sensitivity analysis. "
        "PHQ-9 items use values 0–3 and the total uses 0–27. "
        "[Kroenke, Spitzer and Williams (2001)](https://doi.org/10.1046/j.1525-1497.2001.016009606.x)",
        f"- Recorded total children equals sons plus daughters in {checks['child_total_equals_subcounts']:,} rows. "
        f"It is higher in {checks['child_total_exceeds_subcounts']} and lower in {checks['child_total_below_subcounts']}. "
        "Keep the original total and review those differences with the source authors before deriving a corrected field.",
        "",
        "## Preprocessing decisions",
        "",
        "- Keep valid distribution tails. High ages and child counts can be genuine observations. "
        "Treat the age outside the defined app range as missing. Median imputation with a missingness flag uses one robust "
        "training-fold statistic and distinguishes an imputation from a measured age. The affordability response uses an explicit "
        "unknown category. [scikit-learn SimpleImputer](https://scikit-learn.org/1.6/modules/generated/sklearn.impute.SimpleImputer.html)",
        "- Encode nominal and ordinal responses explicitly. Fit any one-hot estimator, numeric scaler, optional PCA, and "
        "oversampler inside the training fold. Median/IQR scaling is suitable for distance-sensitive comparisons if scaling is "
        "used. Retain the six original predictors in the baseline. Treat numeric PCA as a sensitivity comparison and use "
        "original predictor inputs for feature explanations. "
        "[OneHotEncoder](https://scikit-learn.org/1.6/modules/generated/sklearn.preprocessing.OneHotEncoder.html) · "
        "[RobustScaler](https://scikit-learn.org/1.6/modules/generated/sklearn.preprocessing.RobustScaler.html) · "
        "[scikit-learn leakage guidance](https://scikit-learn.org/1.6/common_pitfalls.html#data-leakage)",
        "- Skip temporal smoothing and baseline subtraction for PERI_DEP. Each record is a questionnaire observation and the "
        "CSV has no participant-linked time axis or reference baseline. Smoothing across CSV rows would combine unrelated "
        "observations. For a future recovery dataset, record index and follow-up dates and compute change from a documented "
        "pre-index baseline using only information already available at the prediction date. "
        "[PERI_DEP data collection methods](https://doi.org/10.1016/j.dib.2025.111621)",
        "",
        "## Reproduce",
        "",
        "From `hercare_ml`, run `python -m training.peri_dep_audit`. Both artifacts contain aggregate counts only.",
        "",
    ])
    return "\n".join(findings)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", type=Path, default=ML_ROOT / "data/raw/peri_dep_dataset.csv")
    parser.add_argument("--output-dir", type=Path, default=ML_ROOT / "artifacts/experiments/peri_dep_audit")
    args = parser.parse_args()
    report = audit(args.input)
    args.output_dir.mkdir(parents=True, exist_ok=True)
    (args.output_dir / "audit.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    (args.output_dir / "README.md").write_text(render(report), encoding="utf-8")


if __name__ == "__main__":
    main()
