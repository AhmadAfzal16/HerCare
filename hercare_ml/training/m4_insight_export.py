"""Export verified on-device boosting inference for bundled fictional M4 profiles."""
from __future__ import annotations

import argparse
from hashlib import sha256
import json
from pathlib import Path

import joblib
import numpy as np
import pandas as pd
from scipy.special import expit
from sklearn.calibration import CalibratedClassifierCV
from sklearn.ensemble import HistGradientBoostingClassifier
from sklearn.frozen import FrozenEstimator
from sklearn.pipeline import Pipeline
from threadpoolctl import threadpool_limits

from training.m4_cohort_fit import load_cohort
from training.synthetic_m4 import DATA_KIND, HORIZON_DAYS, SCREEN_CUTOFF


FILENAME = "m4_insight_boosting.json"


def _shared_metadata(metadata):
    return (
        metadata.get("data_kind") == DATA_KIND
        and metadata.get("deployment_eligible") is False
        and metadata.get("clinical_validation") is False
        and metadata.get("horizon_days") == HORIZON_DAYS
        and metadata.get("epds_cutoff") == SCREEN_CUTOFF
    )


def _matched_profiles(features, partitions, examples):
    eligible = (
        partitions.eq("fit") & features.epds_comparable.eq(1)
        & features.epds_latest.lt(SCREEN_CUTOFF)
        & features.phq9_latest.between(0, 9)
        & features.mood_days_current.ge(7) & features.mood_days_prior.ge(7)
        & features.sleep_minutes_days_current.ge(7) & features.sleep_minutes_days_prior.ge(7)
    )
    if not eligible.any():
        raise ValueError("The synthetic cohort has no complete fictional background profile")
    # Select a common background by availability. Never select by output score.
    background = features.loc[eligible].iloc[0].to_dict()
    profiles = []
    for example in examples:
        x = example["inputs"]
        previous_epds = x["epds_latest"] - x["epds_change"]
        if not 0 <= previous_epds <= 30 or not 0 <= x["epds_latest"] < SCREEN_CUTOFF:
            raise ValueError("The fictional index and prior EPDS scores must be consistent")
        text_days, distress_days = x["text_analyzed_days"], x["text_distress_days"]
        if not 0 <= distress_days <= text_days <= 14:
            raise ValueError("Distress days cannot exceed observed text days")
        # The smaller model summarizes seven-day mood and sleep windows. The
        # wider model averages those two weeks, extending the earlier level to
        # its preceding fortnight. Background fields stay fixed across cases.
        profiles.append({
            **background,
            "epds_latest": x["epds_latest"],
            "epds_previous": previous_epds,
            "epds_third": np.nan,
            "epds_change": x["epds_change"],
            "epds_latest_age_days": 1,
            "epds_previous_age_days": 8,
            "epds_third_age_days": np.nan,
            "epds_persistent_rise": np.nan,
            "mood_current": round(x["mood_mean"] - 0.5 * x["mood_change"], 6),
            "mood_prior": round(x["mood_mean"] - x["mood_change"], 6),
            "sleep_minutes_current": round(60 * (x["sleep_hours"] - 0.5 * x["sleep_change_hours"]), 6),
            "sleep_minutes_prior": round(60 * (x["sleep_hours"] - x["sleep_change_hours"]), 6),
            "sleep_quality_current": x["sleep_quality"],
            "journal_signal_days_current": min(text_days, 5),
            "humraaz_signal_days_current": max(text_days - 5, 0),
            "text_analyzed_days_current": text_days,
            "text_distress_days_current": distress_days,
        })

    matched = pd.DataFrame(profiles, columns=features.columns)
    left, right = matched.iloc[-2], matched.iloc[-1]
    changes = left.index[~(left.eq(right) | (left.isna() & right.isna()))].tolist()
    if changes != ["text_distress_days_current"]:
        raise ValueError("The paired fictional profiles must differ only in distress days")
    return matched


def _export_estimator(model):
    if (
        not isinstance(model, CalibratedClassifierCV)
        or len(model.calibrated_classifiers_) != 1
        or model.classes_.tolist() != [0, 1]
    ):
        raise ValueError("Expected one binary, calibrated histogram boosting pipeline")
    calibration = model.calibrated_classifiers_[0]
    frozen = calibration.estimator
    if not isinstance(frozen, FrozenEstimator) or not isinstance(frozen.estimator, Pipeline):
        raise ValueError("The calibrated estimator must contain the fitted feature pipeline")
    pipeline = frozen.estimator
    boosting = pipeline.steps[-1][1]
    if not isinstance(boosting, HistGradientBoostingClassifier) or len(calibration.calibrators) != 1:
        raise ValueError("Expected a histogram classifier and one calibration component")
    sigmoid = calibration.calibrators[0]
    if model.method != "sigmoid":
        raise ValueError("Expected sigmoid calibration")

    trees = []
    for iteration in boosting._predictors:
        if len(iteration) != 1:
            raise ValueError("Expected one tree per binary boosting iteration")
        nodes = iteration[0].nodes
        if nodes["is_categorical"].any() or not np.isfinite(nodes["num_threshold"]).all():
            raise ValueError("Portable trees require finite numeric split thresholds")
        tree = [
            [
                int(node["feature_idx"]),
                float(node["num_threshold"]),
                int(node["left"]),
                int(node["right"]),
                bool(node["missing_go_to_left"]),
                float(node["value"]) if node["is_leaf"] else None,
            ]
            for node in nodes
        ]
        trees.append(tree)
    return pipeline[:-1], {
        "feature_count": int(boosting.n_features_in_),
        "baseline": float(boosting._baseline_prediction.item()),
        # sklearn stores the signs for expit(-(a * margin + b)).
        "raw_calibration_coefficient": float(-sigmoid.a_),
        "raw_calibration_intercept": float(-sigmoid.b_),
        "trees": trees,
    }


def _portable_probabilities(model, encoded):
    raw = []
    for row in encoded:
        margin = model["baseline"]
        for tree in model["trees"]:
            index = 0
            while True:
                column, cutoff, left, right, missing_left, leaf = tree[index]
                if leaf is not None:
                    margin += leaf
                    break
                value = row[column]
                take_left = missing_left if np.isnan(value) else value <= cutoff
                index = left if take_left else right
        raw.append(margin)
    return expit(model["raw_calibration_coefficient"] * np.array(raw) + model["raw_calibration_intercept"])


def _export_practice_preprocessing(preprocess, feature_count):
    """Record the fitted transforms in the same order the trees expect them."""
    columns = preprocess.named_steps["columntransformer"]
    numeric, categorical = columns.transformers_
    numeric_steps = numeric[1].named_steps
    numeric_imputer = numeric_steps["simpleimputer"]
    scaler = numeric_steps["standardscaler"]
    categorical_steps = categorical[1].named_steps
    categorical_imputer = categorical_steps["simpleimputer"]
    encoder = categorical_steps["onehotencoder"]

    indicators = numeric_imputer.indicator_.features_.tolist()
    if (
        numeric[0] != "numeric" or categorical[0] != "categorical"
        or not np.isnan(numeric_imputer.missing_values) or numeric_imputer.strategy != "median"
        or not numeric_imputer.keep_empty_features or not numeric_imputer.add_indicator
        or not scaler.with_mean or not scaler.with_std
        or not np.isnan(categorical_imputer.missing_values) or categorical_imputer.strategy != "constant"
        or categorical_imputer.fill_value != "__missing__" or categorical_imputer.add_indicator
        or encoder.drop is not None or encoder.handle_unknown != "ignore"
        or encoder.min_frequency is not None or encoder.max_categories is not None
        or len(numeric[2]) + len(indicators) != scaler.n_features_in_
        or scaler.n_features_in_ + sum(len(group) for group in encoder.categories_) != feature_count
    ):
        raise ValueError("Unsupported fitted preprocessing for the practice forecast")

    return {
        "numeric_keys": numeric[2],
        "medians": numeric_imputer.statistics_.tolist(),
        "indicator_indexes": indicators,
        "means": scaler.mean_.tolist(),
        "scales": scaler.scale_.tolist(),
        "categories": {
            key: values.tolist() for key, values in zip(categorical[2], encoder.categories_, strict=True)
        },
    }


def run(cohort_dir, logistic_json, output, *, practice_preprocessing=False):
    features, _, partitions, _, _, checksums = load_cohort(cohort_dir)
    # Use the artifact produced locally by training.m4_cohort_fit.
    artifact = joblib.load(cohort_dir / "m4_10000_research_model.joblib")
    metadata = artifact["metadata"]
    if not _shared_metadata(metadata) or metadata["dataset_sha256"] != checksums:
        raise ValueError("The classifier must match the labeled fictional cohort")
    if metadata["feature_names"] != features.columns.tolist():
        raise ValueError("The classifier and cohort predictor fields differ")
    logistic_raw = logistic_json.read_bytes()
    logistic = json.loads(logistic_raw)
    if not (
        _shared_metadata(logistic) and logistic.get("presentation_only") is True
        and logistic.get("model_kind") == "logistic_regression"
    ):
        raise ValueError("Expected the bundled fictional logistic profiles")
    examples = logistic["examples"]
    names = [example["name"] for example in examples]
    if len(names) < 3 or len(set(names)) != len(names):
        raise ValueError("Expected distinct names for the fictional profiles")

    estimator = artifact["research_pipeline"]
    threshold = float(artifact["decision_threshold"])
    if not 0 < threshold < 1:
        raise ValueError("The decision threshold must lie inside the probability range")
    preprocess, portable = _export_estimator(estimator)
    matched = _matched_profiles(features, partitions, examples)
    held_out = features.loc[partitions.eq("test")].head(32)
    with threadpool_limits(limits=2):
        verification = pd.concat([matched, held_out], ignore_index=True)
        encoded = preprocess.transform(verification)
        actual = _portable_probabilities(portable, encoded)
        expected = estimator.predict_proba(verification)[:, 1]
        np.testing.assert_allclose(actual, expected, rtol=0, atol=1e-12)
    profiles = []
    count = len(examples)
    for example, row, probability in zip(examples, encoded[:count], expected[:count], strict=True):
        profiles.append({
            "name": example["name"],
            "logistic_inputs": example["inputs"],
            "encoded_inputs": [None if np.isnan(value) else float(value) for value in row],
            "expected_probability": float(probability),
        })
    result = {
        "schema_version": 1,
        "data_kind": DATA_KIND,
        "presentation_only": True,
        "deployment_eligible": False,
        "clinical_validation": False,
        "horizon_days": HORIZON_DAYS,
        "epds_cutoff": SCREEN_CUTOFF,
        "model_kind": "histogram_gradient_boosting",
        "model_version": metadata["model_version"],
        "logistic_asset_sha256": sha256(logistic_raw).hexdigest(),
        "threshold": threshold,
        **portable,
        "profiles": profiles,
    }
    if practice_preprocessing:
        result["practice_preprocessing"] = _export_practice_preprocessing(preprocess, portable["feature_count"])
        # The inputs are synthetic. Verify the complete Dart path on three
        # records not used to fit or select this estimator.
        result["practice_preprocessing_examples"] = [
            {
                "inputs": {key: value for key, value in row.items() if pd.notna(value)},
                "expected_probability": float(probability),
            }
            for row, probability in zip(held_out.head(3).to_dict("records"), expected[count:count + 3], strict=True)
        ]
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(result, separators=(",", ":"), allow_nan=False) + "\n", encoding="utf-8")
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cohort-dir", required=True, type=Path)
    parser.add_argument("--logistic-json", required=True, type=Path)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--practice-preprocessing", action="store_true")
    args = parser.parse_args()
    result = run(
        args.cohort_dir, args.logistic_json, args.output or args.cohort_dir / FILENAME,
        practice_preprocessing=args.practice_preprocessing,
    )
    for profile in result["profiles"]:
        print(f"{profile['name']}: {profile['expected_probability']:.6f}")
