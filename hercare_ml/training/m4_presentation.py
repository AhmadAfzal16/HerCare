"""Generate fictional two-week follow-ups and train the M4 presentation model."""
from __future__ import annotations

import argparse
from datetime import date, timedelta
import json
from pathlib import Path

import numpy as np
import pandas as pd
from scipy.special import expit
from sklearn.impute import SimpleImputer
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import confusion_matrix, roc_auc_score, roc_curve
from sklearn.pipeline import make_pipeline
from sklearn.preprocessing import StandardScaler

from training.synthetic_m4 import DATA_KIND, HORIZON_DAYS, SCREEN_CUTOFF


FEATURES = (
    ("epds_latest", "Latest EPDS total", "EPDS", 0, 12, 1),
    ("epds_change", "Change since the previous EPDS", "EPDS", -30, 12, 1),
    ("mood_mean", "Average mood rating", "Mood", 1, 5, 0.1),
    ("mood_change", "Change in average mood", "Mood", -4, 4, 0.1),
    ("sleep_hours", "Average sleep hours", "Sleep", 0, 24, 0.1),
    ("sleep_quality", "Average sleep quality", "Sleep", 1, 5, 0.1),
    ("sleep_change_hours", "Change in average sleep hours", "Sleep", -24, 24, 0.1),
    ("text_analyzed_days", "Days with a text signal available", "Text", 0, 14, 1),
    ("text_distress_days", "Days with a recurring distress cue", "Text", 0, 14, 1),
)
FIELD_NAMES = [feature[0] for feature in FEATURES]
PARTITIONS = {"fit": 1200, "calibration": 400, "held_out": 500, "shifted": 500}


def generate_cohort(seed: int, participants: int, split: str):
    """Create dated summaries and separately observed fictional future totals."""
    rng = np.random.default_rng(seed)
    features, outcomes = [], []
    offsets = np.arange(-13, 1)
    shifted = split == "shifted"
    for i in range(participants):
        key = f"sim-{split}-{i:05d}"
        index = date(2025, 7, 1) + timedelta(days=int(rng.integers(0, 90)))
        current_state = rng.normal(8, 4.5)
        trend = rng.normal(0.2, 2.1)
        sleep_strain = rng.normal(0, 1)
        distress_tendency = rng.normal(0, 1)
        epds_latest = int(np.clip(np.rint(current_state + rng.normal(0, 1.4)), 0, 30))
        epds_previous = int(np.clip(np.rint(current_state - trend + rng.normal(0, 1.4)), 0, 30))
        if epds_latest >= SCREEN_CUTOFF:
            continue

        daily_state = current_state + trend * offsets / 7 + rng.normal(0, 0.8, size=len(offsets))
        daily_mood = np.clip(np.rint(4.35 - 0.17 * daily_state + rng.normal(0, 0.75, len(offsets))), 1, 5)
        daily_sleep = np.clip(
            7.75 - 0.105 * daily_state - 0.48 * sleep_strain + rng.normal(0, 0.76, len(offsets)), 1, 14,
        )
        daily_quality = np.clip(
            np.rint(4.65 - 0.14 * daily_state - 0.35 * sleep_strain + rng.normal(0, 0.68, len(offsets))),
            1, 5,
        )
        text_available = rng.random(len(offsets)) < rng.uniform(0.2, 0.8) if rng.random() < 0.73 else None
        if text_available is None:
            analyzed_days, distress_days = None, None
        else:
            text_probability = expit(-2.7 + 0.12 * daily_state + 0.56 * distress_tendency + 0.08 * trend)
            analyzed_days = int(text_available.sum())
            distress_days = int((text_available & (rng.random(len(offsets)) < text_probability)).sum())

        features.append({
            "participant_id": key,
            "split": split,
            "data_kind": DATA_KIND,
            "previous_epds_date": (index - timedelta(days=7)).isoformat(),
            "index_date": index.isoformat(),
            "input_window_start": (index - timedelta(days=13)).isoformat(),
            "input_window_end": index.isoformat(),
            "epds_latest": epds_latest,
            "epds_change": epds_latest - epds_previous,
            "mood_mean": round(float(daily_mood[-7:].mean()), 3),
            "mood_change": round(float(daily_mood[-7:].mean() - daily_mood[:7].mean()), 3),
            "sleep_hours": round(float(daily_sleep[-7:].mean()), 3),
            "sleep_quality": round(float(daily_quality[-7:].mean()), 3),
            "sleep_change_hours": round(float(daily_sleep[-7:].mean() - daily_sleep[:7].mean()), 3),
            "text_analyzed_days": analyzed_days,
            "text_distress_days": distress_days,
        })
        # The simulator defines the associations. The shifted cohort weakens
        # these assumed links and adds more unobserved outcome variation.
        links = 0.46 if shifted else 1.0
        future_state = 8 + 0.8 * (current_state - 8) + links * (
            0.96 * trend + 0.66 * sleep_strain + 0.84 * distress_tendency
        )
        future_epds = int(np.clip(np.rint(future_state + rng.normal(0, 4.9 if shifted else 3.5)), 0, 30))
        outcomes.append({
            "participant_id": key,
            "split": split,
            "data_kind": DATA_KIND,
            "index_date": index.isoformat(),
            "followup_date": (index + timedelta(days=HORIZON_DAYS)).isoformat(),
            "future_epds": future_epds,
            "target": int(future_epds >= SCREEN_CUTOFF),
        })
    return pd.DataFrame(features), pd.DataFrame(outcomes)


def fit_model(cohorts, fields, seed):
    fit_in, fit_out = cohorts["fit"]
    calibration_in, calibration_out = cohorts["calibration"]
    model = make_pipeline(
        SimpleImputer(strategy="median", keep_empty_features=True),
        StandardScaler(),
        LogisticRegression(C=0.5, max_iter=500, solver="liblinear", random_state=seed),
    ).fit(fit_in[fields], fit_out.target)
    calibration_prob = model.predict_proba(calibration_in[fields])[:, 1]
    false_positive, sensitivity, thresholds = roc_curve(calibration_out.target, calibration_prob)
    eligible = np.flatnonzero(np.isfinite(thresholds))
    best = eligible[np.argmax((sensitivity - false_positive)[eligible])]
    return model, float(thresholds[best])


def evaluate(cohort, model, fields, threshold):
    x, y = cohort
    probability = model.predict_proba(x[fields])[:, 1]
    tn, fp, fn, tp = (int(value) for value in confusion_matrix(y.target, probability >= threshold, labels=[0, 1]).ravel())
    return {
        "n": len(y),
        "positive": tp + fn,
        "accuracy": (tn + tp) / len(y),
        "sensitivity": tp / (tp + fn),
        "specificity": tn / (tn + fp),
        "roc_auc": float(roc_auc_score(y.target, probability)),
        "confusion": {"tn": tn, "fp": fp, "fn": fn, "tp": tp},
    }


def export_presentation(cohorts, model, threshold, seed):
    imputer = model.named_steps["simpleimputer"]
    scaler = model.named_steps["standardscaler"]
    logistic = model.named_steps["logisticregression"]
    features = [{
        "key": key, "label": label, "group": group, "min": low, "max": high, "step": step,
        "median": float(imputer.statistics_[i]), "mean": float(scaler.mean_[i]),
        "scale": float(scaler.scale_[i]), "coefficient": float(logistic.coef_[0, i]),
    } for i, (key, label, group, low, high, step) in enumerate(FEATURES)]
    intercept = float(logistic.intercept_[0])
    steady = dict(zip(FIELD_NAMES, (9, 1, 4.0, 0.2, 7.5, 4.0, 0.2, 8, 0), strict=True))
    disrupted = dict(steady, mood_mean=2.2, mood_change=-1.2,
                     sleep_hours=5.2, sleep_quality=2.1, sleep_change_hours=-1.5)
    examples = []
    for name, inputs in (
        ("Steady check-ins", steady),
        ("Lower mood and disrupted sleep", disrupted),
        ("Same check-ins with repeated distress cues", dict(disrupted, text_distress_days=5)),
    ):
        logit = intercept + sum(
            feature["coefficient"] * (inputs[feature["key"]] - feature["mean"]) / feature["scale"]
            for feature in features
        )
        probability = float(expit(logit))
        expected = model.predict_proba(pd.DataFrame([inputs], columns=FIELD_NAMES))[0, 1]
        if not np.isclose(probability, expected, rtol=0, atol=1e-12):
            raise ValueError("Portable M4 estimate differs from the fitted pipeline")
        examples.append({"name": name, "inputs": inputs, "probability": probability, "warning": probability >= threshold})

    experiments = {}
    for split in ("held_out", "shifted"):
        experiments[split] = evaluate(cohorts[split], model, FIELD_NAMES, threshold)
    screening_fields = FIELD_NAMES[:2]
    screening_model, screening_cutoff = fit_model(cohorts, screening_fields, seed)
    experiments["held_out_epds_only"] = evaluate(
        cohorts["held_out"], screening_model, screening_fields, screening_cutoff,
    )
    return {
        "schema_version": 1,
        "model_kind": "logistic_regression",
        "data_kind": DATA_KIND,
        "presentation_only": True,
        "deployment_eligible": False,
        "clinical_validation": False,
        "horizon_days": HORIZON_DAYS,
        "epds_cutoff": SCREEN_CUTOFF,
        "endpoint": {"epds_cutoff": SCREEN_CUTOFF, "index_epds_below": SCREEN_CUTOFF},
        "seed": seed,
        "generator_version": "m4-presentation-v1",
        "fit": {"regularization_c": 0.5, "threshold_method": "Maximum balanced accuracy on simulated calibration participants"},
        "partition_counts": {name: len(pair[0]) for name, pair in cohorts.items()},
        "intercept": intercept,
        "threshold": threshold,
        "features": features,
        "examples": examples,
        "metrics": experiments,
        "limitations": [
            "Inputs and follow-up outcomes are generated. Performance measures the simulator.",
            "This presentation artifact is excluded from care, recommendations and guardian actions.",
        ],
    }


def run(output_dir: Path, seed: int = 42):
    cohorts = {
        name: generate_cohort(seed + offset * 101, n, name)
        for offset, (name, n) in enumerate(PARTITIONS.items())
    }
    all_inputs = pd.concat((pair[0] for pair in cohorts.values()), ignore_index=True)
    all_outcomes = pd.concat((pair[1] for pair in cohorts.values()), ignore_index=True)
    if not all_inputs.participant_id.is_unique or not all_outcomes.participant_id.equals(all_inputs.participant_id):
        raise ValueError("Expected one paired forecast window per distinct fictional participant")
    gap = pd.to_datetime(all_outcomes.followup_date) - pd.to_datetime(all_inputs.index_date)
    if not (gap.dt.days == HORIZON_DAYS).all():
        raise ValueError("Synthetic follow-ups must occur exactly on day 14")
    if not all_inputs["text_analyzed_days"].isna().equals(all_inputs["text_distress_days"].isna()):
        raise ValueError("Optional text inputs must be known or missing together")
    text = all_inputs[["text_analyzed_days", "text_distress_days"]].dropna()
    if not (text["text_distress_days"] <= text["text_analyzed_days"]).all():
        raise ValueError("Flagged text days exceed the observed text days")
    model, threshold = fit_model(cohorts, FIELD_NAMES, seed)
    artifact = export_presentation(cohorts, model, threshold, seed)
    output_dir.mkdir(parents=True, exist_ok=True)
    all_inputs.to_csv(output_dir / "synthetic_features.csv", index=False)
    all_outcomes.to_csv(output_dir / "synthetic_outcomes.csv", index=False)
    (output_dir / "m4_presentation_model.json").write_text(
        json.dumps(artifact, indent=2, allow_nan=False) + "\n", encoding="utf-8",
    )
    return artifact


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-dir", required=True, type=Path)
    parser.add_argument("--seed", default=42, type=int)
    args = parser.parse_args()
    result = run(args.output_dir, args.seed)
    print(json.dumps({"partition_counts": result["partition_counts"], "metrics": result["metrics"]}, indent=2))
