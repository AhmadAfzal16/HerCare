"""Train and audit an experimental model for 14-day EPDS change."""

from __future__ import annotations

import argparse
from hashlib import sha256
import json
from pathlib import Path

import joblib
import numpy as np
import pandas as pd
from scipy.special import softmax
from sklearn.ensemble import HistGradientBoostingClassifier
from sklearn.metrics import accuracy_score, confusion_matrix, f1_score, precision_recall_fscore_support
from threadpoolctl import threadpool_limits

from training.m4_cohort import KEY_COLUMNS, PARTITIONS, generate_cohort
from training.synthetic_m4 import DATA_KIND, HORIZON_DAYS, SCREEN_CUTOFF


CLASSES = ("improving", "stable", "worsening")
MINIMUM_CHANGE_POINTS = 4
DEFAULT_COHORT_SEED = 20261210
MODEL_SEED = 173
MIN_WINDOW_DAYS = 6
SCREEN_FIELDS = (
    "epds_latest", "epds_previous", "epds_change", "epds_previous_age_days",
    "phq9_latest", "phq9_previous", "phq9_change", "phq9_latest_age_days",
)
FEATURES = SCREEN_FIELDS + (
    "mood_current", "mood_prior", "mood_days_current", "mood_days_prior",
    "sleep_minutes_current", "sleep_minutes_prior", "sleep_minutes_days_current", "sleep_minutes_days_prior",
    "sleep_quality_current", "sleep_quality_prior", "sleep_quality_days_current", "sleep_quality_days_prior",
    "energy_current", "energy_prior", "social_support_current", "social_support_prior",
    "text_distress_days_current", "text_distress_days_prior",
    "text_analyzed_days_current", "text_analyzed_days_prior",
)
WINDOW_FIELDS = ("mood", "sleep_minutes", "sleep_quality", "energy", "social_support")
MODEL_KIND = "multiclass_histogram_gradient_boosting"


def direction_labels(difference):
    return np.select(
        [difference <= -MINIMUM_CHANGE_POINTS, difference >= MINIMUM_CHANGE_POINTS],
        [0, 2],
        default=1,
    ).astype(int)


def validate_pairs(inputs, outcomes):
    for table in (inputs, outcomes):
        if (
            table[KEY_COLUMNS].isna().any().any()
            or not table["participant_id"].is_unique
            or not table["data_kind"].eq(DATA_KIND).all()
            or table["split"].value_counts().to_dict() != PARTITIONS
        ):
            raise ValueError("Expected one labeled cohort row per participant and disjoint declared partitions")

    if {"followup_date", "future_epds", "future_screen_positive_at_13"}.intersection(inputs):
        raise ValueError("The index table must exclude follow-up fields")
    if set(FEATURES).intersection(outcomes):
        raise ValueError("The outcome table must exclude predictors")
    pairs = inputs[KEY_COLUMNS].merge(
        outcomes[[*KEY_COLUMNS, "followup_date", "future_epds"]],
        on=KEY_COLUMNS, how="left", validate="one_to_one",
    )
    index = pd.to_datetime(pairs["index_date"], format="%Y-%m-%d")
    followup = pd.to_datetime(pairs["followup_date"], format="%Y-%m-%d")
    window_start = pd.to_datetime(inputs["input_window_start"], format="%Y-%m-%d").reset_index(drop=True)
    window_end = pd.to_datetime(inputs["input_window_end"], format="%Y-%m-%d").reset_index(drop=True)
    if not (
        inputs["epds_latest_age_days"].eq(0).all()
        and inputs["epds_latest"].isin(range(31)).all()
        and pairs["future_epds"].isin(range(31)).all()
        and (followup - index).dt.days.eq(HORIZON_DAYS).all()
        and window_end.eq(index).all()
        and (index - window_start).dt.days.eq(28).all()
    ):
        raise ValueError("Each observation must use an index-day EPDS, a pre-index window, and an exact day-14 EPDS")
    for label in ("current", "prior"):
        observed = inputs[f"text_analyzed_days_{label}"]
        distressed = inputs[f"text_distress_days_{label}"]
        if (
            not inputs.loc[inputs["text_opt_in"].eq(0), [observed.name, distressed.name]].isna().all().all()
            or not observed.isna().equals(distressed.isna())
            or not observed.dropna().between(0, 14).all()
            or not distressed.dropna().ge(0).all()
            or distressed.gt(observed).any()
        ):
            raise ValueError("Text aggregates must respect consent, recorded days and the input window")

    periods = {}
    previous_followup_end = None
    for name in PARTITIONS:
        rows = pairs["split"].eq(name)
        feature_start = window_start[rows].min()
        last_followup = followup[rows].max()
        if previous_followup_end is not None and feature_start <= previous_followup_end:
            raise ValueError("Later feature windows must start after the previous partition's last follow-up")
        periods[name] = {
            "input_start": feature_start.date().isoformat(),
            "index_start": index[rows].min().date().isoformat(),
            "index_end": index[rows].max().date().isoformat(),
            "followup_end": last_followup.date().isoformat(),
        }
        previous_followup_end = last_followup

    baseline = inputs["epds_latest"].reset_index(drop=True).to_numpy()
    return direction_labels(pairs["future_epds"].to_numpy() - baseline), periods


def runtime_features(inputs):
    """Use only live-mapped features and match the app's minimum coverage rules."""
    features = inputs[list(FEATURES)].astype(float)
    for instrument, cadence in (("epds", 7), ("phq9", 14)):
        latest_age = inputs[f"{instrument}_latest_age_days"]
        prior_age = inputs[f"{instrument}_previous_age_days"]
        compatible = (prior_age - latest_age).between(cadence - 3, cadence + 3)
        for field in ("language", "version", "scoring_version"):
            compatible &= inputs[f"{instrument}_latest_{field}"].eq(inputs[f"{instrument}_previous_{field}"])
        columns = [f"{instrument}_previous", f"{instrument}_change"]
        if instrument == "epds":
            columns.append("epds_previous_age_days")
        features.loc[~compatible, columns] = np.nan

    for window in ("current", "prior"):
        for field in WINDOW_FIELDS:
            value = f"{field}_{window}"
            count = inputs[f"{field}_days_{window}"]
            available = features[value].where(count.ge(MIN_WINDOW_DAYS))
            features[value] = np.floor(available * 10 + .5) / 10
    if np.isinf(features).any().any():
        raise ValueError("The model requires finite observed values or missing values")
    return features


def input_gate(inputs, features):
    has_mood_or_sleep = (
        features["mood_current"].between(1, 5)
        | features["sleep_quality_current"].between(1, 5)
        | features["sleep_minutes_current"].between(1, 1440)
    )
    return (
        inputs["epds_latest_age_days"].eq(0)
        & inputs["epds_fresh"].eq(1)
        & inputs["epds_comparable"].eq(1)
        & features["epds_latest"].between(0, SCREEN_CUTOFF - 1)
        & features["epds_previous"].between(0, 30)
        & has_mood_or_sleep
    )


def candidate_models():
    common = {"early_stopping": False, "random_state": MODEL_SEED, "min_samples_leaf": 40}
    return {
        "screen_history": (SCREEN_FIELDS, HistGradientBoostingClassifier(
            max_leaf_nodes=7, max_iter=100, l2_regularization=3, **common,
        )),
        "integrated_shallow": (FEATURES, HistGradientBoostingClassifier(
            max_leaf_nodes=7, max_iter=100, l2_regularization=3, **common,
        )),
        "integrated_balanced": (FEATURES, HistGradientBoostingClassifier(
            max_leaf_nodes=7, max_iter=100, l2_regularization=4, class_weight="balanced", **common,
        )),
        "integrated_balanced_regularized": (FEATURES, HistGradientBoostingClassifier(
            max_leaf_nodes=5, max_iter=75, l2_regularization=9, class_weight="balanced", **common,
        )),
    }


def metrics(actual, predicted):
    labels = range(len(CLASSES))
    precision, recall, f1, support = precision_recall_fscore_support(
        actual, predicted, labels=labels, zero_division=0,
    )
    return {
        "n": len(actual),
        "accuracy": float(accuracy_score(actual, predicted)),
        "macro_f1": float(f1_score(actual, predicted, labels=labels, average="macro", zero_division=0)),
        "confusion_matrix": confusion_matrix(actual, predicted, labels=labels).tolist(),
        "classes": {
            name: {"precision": float(precision[i]), "recall": float(recall[i]),
                   "f1": float(f1[i]), "support": int(support[i])}
            for i, name in enumerate(CLASSES)
        },
    }


def _export_tree(predictor):
    nodes = predictor.nodes
    if nodes["is_categorical"].any() or np.isnan(nodes["num_threshold"]).any():
        raise ValueError("Expected numeric thresholds for all tree splits")
    # An infinite split in scikit-learn separates missing values. Runtime
    # inputs reject infinities and route missing values by the saved branch.
    limit = np.finfo(np.float64).max
    return [
        [int(node["feature_idx"]), float(np.clip(node["num_threshold"], -limit, limit)),
         int(node["left"]), int(node["right"]), bool(node["missing_go_to_left"]),
         float(node["value"]) if node["is_leaf"] else None]
        for node in nodes
    ]


def export_estimator(fitted, fields, cohort_seed, cohort_sha256):
    if fitted.classes_.tolist() != list(range(len(CLASSES))) or any(
        len(estimators) != len(CLASSES) for estimators in fitted._predictors
    ):
        raise ValueError("Expected the three ordered EPDS change classes")
    return {
        "schema_version": 1,
        "model_kind": MODEL_KIND,
        "model_version": "m4-epds-change-v1",
        "data_kind": DATA_KIND,
        "clinical_validation": False,
        "deployment_eligible": False,
        "horizon_days": HORIZON_DAYS,
        "minimum_change_points": MINIMUM_CHANGE_POINTS,
        "classes": list(CLASSES),
        "cohort_seed": cohort_seed,
        "dataset_sha256": cohort_sha256,
        "numeric_keys": list(fields),
        "baseline": fitted._baseline_prediction.reshape(-1).tolist(),
        "trees": [[_export_tree(tree) for tree in iteration] for iteration in fitted._predictors],
    }


def portable_probabilities(artifact, values):
    raw = np.broadcast_to(artifact["baseline"], (len(values), len(CLASSES))).copy()
    for iteration in artifact["trees"]:
        for category, tree in enumerate(iteration):
            current = np.zeros(len(values), dtype=np.intp)
            unfinished = np.arange(len(values))
            while unfinished.size:
                next_indices = []
                for row in unfinished:
                    column, cutoff, left, right, missing_left, leaf = tree[current[row]]
                    if leaf is not None:
                        raw[row, category] += leaf
                    else:
                        value = values[row, column]
                        go_left = missing_left if np.isnan(value) else value <= cutoff
                        current[row] = left if go_left else right
                        next_indices.append(row)
                unfinished = np.array(next_indices, dtype=np.intp)
    return softmax(raw, axis=1)


def _write_json(path, value, *, compact=False):
    path.write_text(json.dumps(
        value, indent=None if compact else 2, separators=(",", ":") if compact else None, allow_nan=False,
    ) + "\n", encoding="utf-8")


def run(output_dir, artifact_path, seed=DEFAULT_COHORT_SEED):
    inputs, outcomes, _ = generate_cohort(seed, epds_at_index=True)
    labels, periods = validate_pairs(inputs, outcomes)
    features = runtime_features(inputs)
    eligible = input_gate(inputs, features)
    policy_eligible = eligible & inputs["safety_priority"].eq(0) & ~(
        inputs["phq9_fresh"].eq(1) & inputs["phq9_latest"].ge(10)
    )
    split = inputs["split"]
    fit = split.eq("fit")
    develop = split.eq("tune") & policy_eligible
    candidates = candidate_models()

    output_dir.mkdir(parents=True, exist_ok=True)
    input_path = output_dir / "cohort_inputs.csv"
    outcomes_path = output_dir / "cohort_followups.csv"
    inputs.to_csv(input_path, index=False, lineterminator="\n")
    outcomes.to_csv(outcomes_path, index=False, lineterminator="\n")
    hashes = {path.name: sha256(path.read_bytes()).hexdigest() for path in (input_path, outcomes_path)}

    with threadpool_limits(limits=2):
        dev_metrics = {}
        for name, (fields, model) in candidates.items():
            model.fit(features.loc[fit, list(fields)], labels[fit])
            dev_metrics[name] = metrics(labels[develop], model.predict(features.loc[develop, list(fields)]))
        selected = max(candidates, key=lambda name: dev_metrics[name]["macro_f1"])
        columns, model = candidates[selected]
        artifact = export_estimator(model, columns, seed, hashes)
        matrices = {}
        fixtures = []
        for name in ("test", "shifted"):
            mask = split.eq(name)
            current = features.loc[mask, list(columns)]
            expected = model.predict_proba(current)
            replay = portable_probabilities(artifact, current.to_numpy())
            np.testing.assert_allclose(replay, expected, rtol=0, atol=1e-12)
            predicted = replay.argmax(axis=1)
            stable = np.full(mask.sum(), 1)
            earlier = features.loc[mask, "epds_change"].fillna(0).to_numpy()
            trending = direction_labels(earlier)
            slices = {
                "all_paired": np.ones(mask.sum(), dtype=bool),
                "runtime_input_eligible": eligible[mask].to_numpy(),
                "suggestion_priority_eligible": policy_eligible[mask].to_numpy(),
            }
            matrices[name] = {
                "portable_probability_max_abs_error": float(np.max(np.abs(expected - replay))),
                "slices": {
                    label: {
                        "coverage": float(section.mean()),
                        "trained_model": metrics(labels[mask][section], predicted[section]),
                        "always_stable": metrics(labels[mask][section], stable[section]),
                        "repeat_recent_epds_change": metrics(labels[mask][section], trending[section]),
                    }
                    for label, section in slices.items()
                },
            }
            # These fixtures use held-out generated inputs. They remain local
            # and verify cross-runtime inference without identifying fields.
            for label in range(len(CLASSES)):
                matches = np.flatnonzero(slices["suggestion_priority_eligible"] & (predicted == label))
                if matches.size:
                    missing_counts = current.iloc[matches].isna().sum(axis=1).to_numpy()
                    pos = matches[missing_counts.argmax()]
                    row = features.loc[current.index[pos]]
                    fixtures.append({
                        "inputs": {
                            **{key: None if pd.isna(value) else float(value) for key, value in row.items()},
                            "epds_latest_age_days": 0,
                            "epds_fresh": 1,
                            "epds_comparable": 1,
                        },
                        "expected_probabilities": expected[pos].tolist(),
                        "expected_direction": CLASSES[label],
                        "partition": name,
                    })

    report = {
        "model_version": artifact["model_version"],
        "data_kind": DATA_KIND,
        "clinical_validation": False,
        "deployment_eligible": False,
        "horizon_days": HORIZON_DAYS,
        "minimum_change_points": MINIMUM_CHANGE_POINTS,
        "class_order": list(CLASSES),
        "class_definition": "Day-14 EPDS minus index-day EPDS. Up to -4 improving, at least +4 worsening, else stable.",
        "seed": seed,
        "partitions": PARTITIONS,
        "partition_dates": periods,
        "partition_class_counts": {
            name: dict(zip(CLASSES, np.bincount(labels[split.eq(name)], minlength=len(CLASSES)).tolist(), strict=True))
            for name in PARTITIONS
        },
        "data_sha256": hashes,
        "selected_model": selected,
        "numeric_fields": list(columns),
        "selection": "Fit partition only. Highest macro-F1 on eligible development participants after safety and screening priority exclusions.",
        "selection_metrics": dev_metrics,
        "evaluation": matrices,
        "limitations": [
            "All index observations and follow-up EPDS values are generated by the documented M4 simulator.",
            "The test and shifted partitions are participant-, date- and feature-window-isolated. They remain simulator evaluations.",
            "Input-eligible metrics use the portable backend input gate. The suggestion priority subset also excludes safety and elevated PHQ-9.",
            "The actual exercise decision separately requires an observed need. The simulator stores aggregates and does not evaluate that action.",
            "Four points is a research classification convention. Clinical validity requires independent real paired follow-ups.",
        ],
    }
    joblib.dump({"research_model": model, "metadata": report}, output_dir / "research_model.joblib")
    _write_json(output_dir / "evaluation.json", report)
    _write_json(output_dir / "parity-fixtures.json", fixtures)
    artifact_path.parent.mkdir(parents=True, exist_ok=True)
    _write_json(artifact_path, artifact, compact=True)
    return report


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-dir", required=True, type=Path)
    parser.add_argument("--artifact", required=True, type=Path)
    parser.add_argument("--seed", type=int, default=DEFAULT_COHORT_SEED)
    options = parser.parse_args()
    result = run(options.output_dir, options.artifact, options.seed)
    print(json.dumps({
        "selected_model": result["selected_model"],
        "evaluation": {
            name: {label: section["trained_model"] for label, section in report["slices"].items()}
            for name, report in result["evaluation"].items()
        },
    }, indent=2))
