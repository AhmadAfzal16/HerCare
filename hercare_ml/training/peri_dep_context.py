"""Compare six HerCare fields with additional PERI_DEP context on grouped held-out rows."""

from __future__ import annotations

import argparse
import hashlib
import io
import json
from pathlib import Path
from statistics import mean

import numpy as np
import pandas as pd
from sklearn.compose import ColumnTransformer
from sklearn.impute import MissingIndicator, SimpleImputer
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import average_precision_score, roc_auc_score
from sklearn.model_selection import GridSearchCV, StratifiedGroupKFold
from sklearn.pipeline import Pipeline
from sklearn.preprocessing import OneHotEncoder, RobustScaler
from threadpoolctl import threadpool_limits

from .curated_data import MISSING_TOKENS, RESEARCH_FEATURES, prepare_peri_dep
from .peri_dep_audit import FIELDS, TARGET, valid_numbers
from .peri_dep_sampling import NUMERIC


CONTEXT_FIELDS = {
    "gestational_age": "Gestational Age",
    "gravida": "Gravida",
    "partner_education": "Husband Education",
    "working_status": "Working Status",
    "physical_health": "Physical Health",
    "previous_miscarriage": "Previous Miscarriage",
}
OUTER_FOLDS = 5
INNER_FOLDS = 3
REGULARIZATION = (0.1, 1.0, 10.0)
MISSING = "__missing__"


def prepare_context(source_bytes: bytes):
    raw = pd.read_csv(io.BytesIO(source_bytes), dtype="string", keep_default_na=False)
    prepared = prepare_peri_dep(raw)
    raw.columns = raw.columns.str.strip()
    cleaned = raw.apply(lambda values: values.str.strip().str.casefold())
    cleaned = cleaned.mask(cleaned.isin(MISSING_TOKENS), pd.NA)
    retained = cleaned.loc[cleaned[TARGET].isin(FIELDS[TARGET].categories)].drop_duplicates()
    retained = retained.reset_index(drop=True)
    if retained[TARGET].to_list() != prepared.target.map({0: "not", 1: "depressed"}).to_list():
        raise RuntimeError("The normalized context rows do not align with the six-field benchmark.")

    frame = prepared.features.copy()
    for name, source in CONTEXT_FIELDS.items():
        spec = FIELDS[source]
        values = retained[source]
        frame[name] = (valid_numbers(values, spec.bounds) if spec.bounds is not None
                       else values.where(values.isin(spec.categories)))
    missing_context = {name: int(frame[name].isna().sum()) for name in CONTEXT_FIELDS}
    numeric = {*NUMERIC, "gestational_age"}
    for name in frame.columns.difference(numeric):
        frame[name] = frame[name].astype("string").fillna(MISSING)
    return frame, prepared.target.to_numpy(), prepared.groups.to_numpy(), missing_context


def grouped_splits(y, groups, count, seed):
    """Apply the main benchmark's split recipe without importing its neural runner."""
    splitter = StratifiedGroupKFold(n_splits=count, shuffle=True, random_state=seed)
    for fit, heldout in splitter.split(y, y, groups):
        if set(groups[fit]) & set(groups[heldout]):
            raise RuntimeError("A six-field pattern occurs in multiple partitions.")
        if len(np.unique(y[fit])) != 2 or len(np.unique(y[heldout])) != 2:
            raise RuntimeError("Both labels are required in every partition.")
        yield fit, heldout


def evaluate_fields(frame, y, fit, heldout, inner, columns):
    numeric = [name for name in columns if name in (*NUMERIC, "gestational_age")]
    categorical = [name for name in columns if name not in numeric]
    scaled = Pipeline([
        ("scale", RobustScaler()),
        ("impute", SimpleImputer(strategy="median", keep_empty_features=True)),
    ])
    encode = ColumnTransformer([
        ("numeric", scaled, numeric),
        ("missing", MissingIndicator(features="all"), numeric),
        ("categorical", OneHotEncoder(handle_unknown="ignore"), categorical),
    ])
    model = Pipeline([
        ("encode", encode),
        ("logistic", LogisticRegression(max_iter=1000)),
    ])
    search = GridSearchCV(model, {"logistic__C": REGULARIZATION}, cv=inner,
                          scoring="average_precision", error_score="raise", n_jobs=1)
    features = frame[columns]
    search.fit(features.iloc[fit], y[fit])
    scores = search.decision_function(features.iloc[heldout])
    return {
        "selected_c": search.best_params_["logistic__C"],
        "roc_auc": roc_auc_score(y[heldout], scores),
        "average_precision": average_precision_score(y[heldout], scores),
    }


def run(path: Path, seed: int) -> dict:
    source_bytes = path.read_bytes()
    frame, y, groups, missing_context = prepare_context(source_bytes)
    variants = {
        "six_fields": list(RESEARCH_FEATURES),
        "six_fields_plus_context": [*RESEARCH_FEATURES, *CONTEXT_FIELDS],
    }
    folds = []
    for fold, (development, heldout) in enumerate(grouped_splits(y, groups, OUTER_FOLDS, seed), 1):
        fold_seed = seed + 100 * fold
        relative_fit, _ = next(grouped_splits(y[development], groups[development], 4, fold_seed))
        fit = development[relative_fit]
        inner = list(grouped_splits(y[fit], groups[fit], INNER_FOLDS, fold_seed + 1))
        folds.append({
            "fold": fold,
            "fit_rows": len(fit),
            "heldout_rows": len(heldout),
            "heldout_prevalence": float(y[heldout].mean()),
            **{name: evaluate_fields(frame, y, fit, heldout, inner, columns)
               for name, columns in variants.items()},
        })
    metrics = ("roc_auc", "average_precision")
    averages = {name: {metric: mean(fold[name][metric] for fold in folds) for metric in metrics}
                for name in variants}
    return {
        "scope": "Cross-sectional PHQ-9 screening sensitivity analysis on PERI_DEP. The additional "
                 "survey fields are outside M4's current six-input research configuration. Participant "
                 "identities and future outcomes are unavailable.",
        "source_sha256": hashlib.sha256(source_bytes).hexdigest(),
        "records": len(y),
        "positive": int(y.sum()),
        "seed": seed,
        "outer_folds": OUTER_FOLDS,
        "inner_folds": INNER_FOLDS,
        "variants": variants,
        "additional_source_fields": CONTEXT_FIELDS,
        "missing_or_unrecognized_additional_values": missing_context,
        "regularization_grid": REGULARIZATION,
        "method": "Same grouped split recipe as the main workplan, including the reserved calibration "
                  "partition. Inner average precision selects C. Outer test folds provide non-calibrated "
                  "ranking metrics. Grouping uses the original six fields for both variants. PHQ-9 items, "
                  "total and label are excluded from all predictors.",
        "mean_outer_fold_metrics": averages,
        "mean_context_minus_six_fields": {
            metric: averages["six_fields_plus_context"][metric] - averages["six_fields"][metric]
            for metric in metrics
        },
        "folds": folds,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", type=Path, default=Path("data/raw/peri_dep_dataset.csv"))
    parser.add_argument("--seed", type=int, default=42)
    parser.add_argument("--output", type=Path, help="Write the aggregate JSON report to this path.")
    args = parser.parse_args()
    with threadpool_limits(limits=1):
        report = run(args.input, args.seed)
    output = json.dumps(report, indent=2) + "\n"
    if args.output is None:
        print(output, end="")
    else:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(output, encoding="utf-8")


if __name__ == "__main__":
    main()
