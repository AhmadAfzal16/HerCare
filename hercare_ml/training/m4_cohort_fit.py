"""Train and evaluate a research-only classifier on the 10,000 fictional M4 records."""

from __future__ import annotations

import argparse
from hashlib import sha256
import json
from pathlib import Path

import joblib
import numpy as np
import pandas as pd
from sklearn.calibration import CalibratedClassifierCV
from sklearn.compose import ColumnTransformer
from sklearn.ensemble import HistGradientBoostingClassifier
from sklearn.frozen import FrozenEstimator
from sklearn.impute import SimpleImputer
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import average_precision_score, brier_score_loss, confusion_matrix, roc_auc_score, roc_curve
from sklearn.model_selection import train_test_split
from sklearn.pipeline import make_pipeline
from sklearn.preprocessing import OneHotEncoder, StandardScaler
from threadpoolctl import threadpool_limits

from training.synthetic_m4 import DATA_KIND, HORIZON_DAYS, SCREEN_CUTOFF


KEYS = ["participant_id", "index_date", "split"]
TARGET = "future_screen_positive_at_13"
PARTITIONS = {"fit": 6000, "tune": 1500, "test": 1500, "shifted": 1000}
SCREEN_FIELDS = ("epds_latest", "epds_previous", "epds_change")
TRAINING_SEED = 42


def load_cohort(cohort_dir: Path):
    inputs_path = cohort_dir / "synthetic_inputs.csv"
    outcomes_path = cohort_dir / "synthetic_outcomes.csv"
    schema_path = cohort_dir / "schema.json"
    schema = json.loads(schema_path.read_text(encoding="utf-8"))
    columns = schema["predictor_columns"]
    categories = schema["categorical_columns"]
    governance = set(schema.get("governance_columns", []))
    denied = set(KEYS) | {"data_kind"} | governance | set(schema["outcome_columns"])
    if (
        len(columns) != len(set(columns))
        or set(columns) & denied
        or any(name.lower().startswith(("future_", "followup_", "outcome_", "safety_")) for name in columns)
        or not set(categories).issubset(columns)
        or not set(SCREEN_FIELDS[:2]).issubset(columns)
    ):
        raise ValueError("The schema must declare distinct, pre-index predictors without ID, future or safety fields")

    inputs = pd.read_csv(inputs_path, dtype={"participant_id": str, **dict.fromkeys(categories, str)})
    outcomes = pd.read_csv(outcomes_path, dtype={"participant_id": str})
    for table in (inputs, outcomes):
        if (
            table[KEYS].isna().any().any()
            or not table["participant_id"].is_unique
            or not table["data_kind"].eq(DATA_KIND).all()
            or table["split"].value_counts().to_dict() != PARTITIONS
        ):
            raise ValueError("Expected one synthetic row per participant in the declared 10,000-row partitions")
    pairs = inputs.merge(
        outcomes[[*KEYS, "followup_date", "future_epds", TARGET]], on=KEYS, validate="one_to_one",
    )
    if len(pairs) != len(inputs):
        raise ValueError("Inputs and outcomes must have the same participants, index dates and partitions")
    index_dates = pd.to_datetime(pairs["index_date"], format="%Y-%m-%d")
    followup_dates = pd.to_datetime(pairs["followup_date"], format="%Y-%m-%d")
    future = pairs["future_epds"]
    if not (
        (followup_dates - index_dates).dt.days.eq(HORIZON_DAYS).all()
        and future.isin(range(31)).all()
        and pairs[TARGET].eq(future.ge(SCREEN_CUTOFF).astype(int)).all()
    ):
        raise ValueError("Outcomes must be day-14 EPDS totals and matching threshold labels")

    features = pairs[columns].copy()
    numeric = [name for name in columns if name not in categories]
    features[numeric] = features[numeric].apply(pd.to_numeric, errors="raise")
    if np.isinf(features[numeric]).any().any() or features.duplicated().any():
        raise ValueError("Expected finite observed values and distinct model inputs without metadata")
    latest = features["epds_latest"]
    if not latest.dropna().isin(range(31)).all():
        raise ValueError("Observed index EPDS must be an integer from 0 to 30")

    ranges = {}
    previous_followup_end = None
    for name in PARTITIONS:
        mask = pairs["split"].eq(name)
        start, end = index_dates[mask].min(), index_dates[mask].max()
        outcome_end = followup_dates[mask].max()
        if previous_followup_end is not None and start <= previous_followup_end:
            raise ValueError("Partitions must advance in time after the preceding follow-ups")
        ranges[name] = {
            "index_start": start.date().isoformat(),
            "index_end": end.date().isoformat(),
            "followup_end": outcome_end.date().isoformat(),
        }
        previous_followup_end = outcome_end

    hashes = {
        path.name: sha256(path.read_bytes()).hexdigest()
        for path in (inputs_path, outcomes_path, schema_path)
    }
    return features, pairs[TARGET].astype(int), pairs["split"], categories, ranges, hashes


def model_pipeline(features, categories, estimator):
    categorical = [field for field in features if field in categories]
    numeric = [field for field in features if field not in categories]
    numeric_pipeline = make_pipeline(
        SimpleImputer(strategy="median", add_indicator=True, keep_empty_features=True),
        StandardScaler(),
    )
    category_pipeline = make_pipeline(
        SimpleImputer(strategy="constant", fill_value="__missing__"),
        OneHotEncoder(handle_unknown="ignore", sparse_output=False),
    )
    preprocess = ColumnTransformer([
        ("numeric", numeric_pipeline, numeric),
        ("categorical", category_pipeline, categorical),
    ])
    return make_pipeline(preprocess, estimator)


def measures(target, probabilities, threshold):
    negative, false_positive, false_negative, positive = confusion_matrix(
        target, probabilities >= threshold, labels=(0, 1),
    ).ravel().tolist()
    sensitivity = positive / (positive + false_negative) if positive + false_negative else None
    specificity = negative / (negative + false_positive) if negative + false_positive else None
    has_both_classes = target.nunique() == 2
    return {
        "n": len(target),
        "positive": positive + false_negative,
        "accuracy": (positive + negative) / len(target),
        "sensitivity": sensitivity,
        "specificity": specificity,
        "balanced_accuracy": (sensitivity + specificity) / 2 if has_both_classes else None,
        "roc_auc": float(roc_auc_score(target, probabilities)) if has_both_classes else None,
        "average_precision": float(average_precision_score(target, probabilities)) if has_both_classes else None,
        "brier": float(brier_score_loss(target, probabilities)),
        "confusion": {"tn": negative, "fp": false_positive, "fn": false_negative, "tp": positive},
    }


def calibrate(pipeline, features, target, calibration):
    calibrated = CalibratedClassifierCV(FrozenEstimator(pipeline), method="sigmoid")
    calibrated.fit(features.loc[calibration], target.loc[calibration])
    probabilities = calibrated.predict_proba(features.loc[calibration])[:, 1]
    false_positive, true_positive, thresholds = roc_curve(target.loc[calibration], probabilities)
    feasible = np.flatnonzero(np.isfinite(thresholds))
    best = feasible[np.argmax((true_positive - false_positive)[feasible])]
    return calibrated, float(thresholds[best])


def train(cohort_dir: Path, output_dir: Path | None = None):
    features, target, split, categories, ranges, hashes = load_cohort(cohort_dir)
    fit = split.eq("fit")
    tune = split.eq("tune")
    selection, calibration = train_test_split(
        features.index[tune], test_size=0.5, stratify=target[tune], random_state=TRAINING_SEED,
    )
    columns = features.columns.tolist()
    screening = [name for name in SCREEN_FIELDS if name in columns]
    candidates = {
        "epds_only": (
            screening, LogisticRegression(C=0.5, solver="liblinear", max_iter=600, random_state=TRAINING_SEED),
        ),
    }
    candidates.update({
        f"logistic_c{strength}": (
            columns, LogisticRegression(C=strength, solver="liblinear", max_iter=600, random_state=TRAINING_SEED),
        )
        for strength in (0.1, 0.5, 1.0)
    })
    candidates.update({
        f"histogram_boosting_{leaves}_leaves": (
            columns, HistGradientBoostingClassifier(
                max_iter=110, max_leaf_nodes=leaves, min_samples_leaf=35, l2_regularization=1.0,
                early_stopping=False, random_state=TRAINING_SEED,
            ),
        )
        for leaves in (7, 15)
    })
    learned = {}
    tuning = {}
    with threadpool_limits(limits=2):
        for name, (fields, estimator) in candidates.items():
            pipeline = model_pipeline(fields, categories, estimator)
            pipeline.fit(features.loc[fit, fields], target[fit])
            probabilities = pipeline.predict_proba(features.loc[selection, fields])[:, 1]
            tuning[name] = {
                "roc_auc": float(roc_auc_score(target.loc[selection], probabilities)),
                "average_precision": float(average_precision_score(target.loc[selection], probabilities)),
            }
            learned[name] = pipeline

        selected = max((name for name in candidates if name != "epds_only"),
                       key=lambda name: tuning[name]["average_precision"])
        fitted, thresholds, evaluation = {}, {}, {}
        below_cutoff = features["epds_latest"].lt(SCREEN_CUTOFF)
        for name, pipeline in learned.items():
            fields = candidates[name][0]
            model, threshold = calibrate(pipeline, features[fields], target, calibration)
            fitted[name], thresholds[name] = model, threshold
            result = {}
            for label, mask in (
                ("fit", fit),
                ("tune_selection", selection),
                ("tune_calibration", calibration),
                ("held_out", split.eq("test")),
                ("shifted", split.eq("shifted")),
                ("held_out_incident", split.eq("test") & below_cutoff),
            ):
                probabilities = model.predict_proba(features.loc[mask, fields])[:, 1]
                result[label] = measures(target[mask], probabilities, threshold)
            evaluation[name] = result

    report = {
        "model_version": "m4-synthetic-10000-v1",
        "data_kind": DATA_KIND,
        "deployment_eligible": False,
        "clinical_validation": False,
        "target": TARGET,
        "target_definition": "Generated EPDS total at least 13 exactly 14 days after the index date",
        "horizon_days": HORIZON_DAYS,
        "epds_cutoff": SCREEN_CUTOFF,
        "n_rows": len(features),
        "feature_names": columns,
        "feature_count": len(columns),
        "dataset_sha256": hashes,
        "partitions": PARTITIONS,
        "periods": ranges,
        "selected_model": selected,
        "selected_model_family": type(candidates[selected][1]).__name__,
        "selection": {
            "method": "Best average precision among the preset full-input models on the selection subset of tune",
            "selection_n": len(selection),
            "calibration_n": len(calibration),
            "metrics": tuning,
        },
        "threshold_selection": "Sigmoid calibration and maximum balanced accuracy on the calibration subset of tune",
        "thresholds": thresholds,
        "metrics": evaluation,
        "model_parameters": {name: estimator.get_params() for name, (_, estimator) in candidates.items()},
        "seed": TRAINING_SEED,
        "limitations": [
            "All outcomes and predictors are generated. These results measure performance under simulated assumptions.",
            "The held-out incident subgroup has an observed index EPDS below 13 and uses the same decision threshold.",
            "This artifact is for synthetic research and presentation. It is excluded from care, recommendations and guardian actions.",
        ],
    }
    output = output_dir if output_dir is not None else cohort_dir
    output.mkdir(parents=True, exist_ok=True)
    joblib.dump(
        {"research_pipeline": fitted[selected], "metadata": report, "decision_threshold": thresholds[selected]},
        output / "m4_10000_research_model.joblib",
    )
    (output / "m4_10000_fit_report.json").write_text(
        json.dumps(report, indent=2, allow_nan=False) + "\n", encoding="utf-8",
    )
    return report


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cohort-dir", type=Path, required=True)
    parser.add_argument("--output-dir", type=Path)
    args = parser.parse_args()
    result = train(args.cohort_dir, args.output_dir)
    selected_name = result["selected_model"]
    print(json.dumps({"selected_model": selected_name, "metrics": result["metrics"][selected_name]}, indent=2))
