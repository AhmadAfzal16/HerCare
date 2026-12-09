"""Compare prespecified and development-selected cutoffs for the PERI_DEP workplan baseline."""

from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
from platform import python_version

import numpy as np
import pandas as pd
import scipy
import sklearn
from sklearn.metrics import (average_precision_score, brier_score_loss, confusion_matrix,
                             log_loss, roc_auc_score, roc_curve)

from .curated_data import RESEARCH_FEATURES, prepare_peri_dep
from .peri_dep_sampling import FoldFeatures
from .peri_dep_workplan import grouped_splits, trained_predictor


OUTER_FOLDS = 5
INNER_FOLDS = 3
CALIBRATION_FOLDS = 4
RATE_FLOOR = 0.70


def fit_predictor(frame, y, groups, development, seed):
    fit, cal = next(grouped_splits(development, y, groups, CALIBRATION_FOLDS, seed))
    training = frame.iloc[fit]
    predictor = trained_predictor("none", None, training, y[fit], FoldFeatures(training),
                                  frame.iloc[cal], y[cal], seed)
    return predictor, cal


def development_scores(frame, y, groups, development, fold_seed):
    probabilities = np.full(len(y), np.nan)
    partitions = grouped_splits(development, y, groups, INNER_FOLDS, fold_seed + 1)
    for fold, (inner_development, validation) in enumerate(partitions, start=1):
        predictor, _ = fit_predictor(frame, y, groups, inner_development, fold_seed + 10 + fold)
        probabilities[validation] = predictor(frame.iloc[validation])
    scores = probabilities[development]
    if not np.isfinite(scores).all():
        raise RuntimeError("Missing development out-of-fold scores")
    return scores


def select_threshold(y, probabilities):
    fpr, tpr, thresholds = roc_curve(y, probabilities, drop_intermediate=False)
    # Include the no-positive rule. Calibrated logistic scores are strictly below 1.
    thresholds[0] = 1.0
    # The more sensitive operating point wins ties in the Youden index.
    gain = tpr - fpr
    best = np.flatnonzero(np.isclose(gain, gain.max(), rtol=0, atol=1e-12))[-1]
    return float(thresholds[best])


def operating_point(y, positive):
    tn, fp, fn, tp = confusion_matrix(y, positive, labels=[0, 1]).ravel()
    sensitivity, specificity = tp / (tp + fn), tn / (tn + fp)
    return {
        "confusion_matrix": [[int(tn), int(fp)], [int(fn), int(tp)]],
        "predicted_positive": int(tp + fp), "predicted_negative": int(tn + fn),
        "accuracy": float((tp + tn) / len(y)),
        "balanced_accuracy": float((sensitivity + specificity) / 2),
        "sensitivity": float(sensitivity), "specificity": float(specificity),
    }


def roc_geometry(y, probabilities):
    fpr, sensitivity, _ = roc_curve(y, probabilities, drop_intermediate=False)
    specificity = 1 - fpr
    prevalence = y.mean()
    return {
        "rate_floor": RATE_FLOOR,
        "both_rates_reach_floor": bool(np.any((sensitivity >= RATE_FLOOR) & (specificity >= RATE_FLOOR))),
        "max_sensitivity_at_specificity_floor": float(sensitivity[specificity >= RATE_FLOOR].max()),
        "max_specificity_at_sensitivity_floor": float(specificity[sensitivity >= RATE_FLOOR].max()),
        "max_min_sensitivity_and_specificity": float(np.minimum(sensitivity, specificity).max()),
        "max_balanced_accuracy": float(((sensitivity + specificity) / 2).max()),
        "max_accuracy": float((prevalence * sensitivity + (1 - prevalence) * specificity).max()),
    }


def distribution(values):
    levels = dict(min=0, p01=0.01, p05=0.05, p25=0.25, median=0.50, p75=0.75,
                  p95=0.95, p99=0.99, max=1)
    result = dict(zip(levels, map(float, np.quantile(values, list(levels.values()))), strict=True))
    return {**result, "mean": float(np.mean(values))}


def reliability(y, probabilities):
    edges = np.arange(21) / 20
    assignments = np.digitize(probabilities, edges[1:-1])
    bins = []
    for index in np.unique(assignments):
        in_bin = assignments == index
        bins.append({"lower": float(edges[index]), "upper": float(edges[index + 1]),
                     "count": int(in_bin.sum()), "mean_score": float(probabilities[in_bin].mean()),
                     "positive_fraction": float(y[in_bin].mean())})
    return bins


def run(input_path, *, seed=42):
    prepared = prepare_peri_dep(pd.read_csv(input_path, encoding="utf-8-sig"))
    frame, y, groups = prepared.features, prepared.target.to_numpy(), prepared.groups.to_numpy()
    probabilities, raw_margins, thresholds, prevalence_scores = np.full((4, len(y)), np.nan)
    notes = []
    partitions = grouped_splits(np.arange(len(y)), y, groups, OUTER_FOLDS, seed)
    for fold, (development, heldout) in enumerate(partitions, start=1):
        fold_seed = seed + 100 * fold
        oof = development_scores(frame, y, groups, development, fold_seed)
        threshold = select_threshold(y[development], oof)
        predictor, cal = fit_predictor(frame, y, groups, development, fold_seed)
        test = frame.iloc[heldout]
        scores = predictor(test)
        margins = predictor.model.decision_function(predictor.features.transform(test))
        probabilities[heldout], raw_margins[heldout] = scores, margins
        thresholds[heldout], prevalence_scores[heldout] = threshold, y[development].mean()
        notes.append({
            "fold": fold, "heldout_rows": len(heldout), "heldout_prevalence": float(y[heldout].mean()),
            "calibration_rows": len(cal), "calibration_prevalence": float(y[cal].mean()),
            "calibration_slope": float(predictor.calibration.coef_[0, 0]),
            "development_oof_threshold": threshold,
            "development_oof_operating_point": operating_point(y[development], oof >= threshold),
            "heldout_score_distribution": distribution(scores),
            "heldout_auc": float(roc_auc_score(y[heldout], scores)),
            "heldout_raw_margin_auc": float(roc_auc_score(y[heldout], margins)),
            "heldout_roc_geometry": roc_geometry(y[heldout], scores),
        })
    if not np.isfinite([probabilities, raw_margins, thresholds, prevalence_scores]).all():
        raise RuntimeError("Missing outer held-out scores or thresholds")

    return {
        "schema_version": 1,
        "environment": {"python": python_version(), "numpy": np.__version__,
                        "pandas": pd.__version__, "scipy": scipy.__version__,
                        "scikit_learn": sklearn.__version__},
        "dataset": {"rows": len(y), "groups": len(set(groups)), "positive": int(y.sum()),
                    "negative": int(len(y) - y.sum()), "prevalence": float(y.mean()),
                    "features": RESEARCH_FEATURES,
                    "source_sha256": hashlib.sha256(input_path.read_bytes()).hexdigest()},
        "validation": {
            "seed": seed, "outer_folds": OUTER_FOLDS, "inner_folds": INNER_FOLDS,
            "model": "Unresampled six-feature workplan logistic regression with fold-local preprocessing",
            "grouping": "Identical six-feature patterns",
            "calibration": "Platt sigmoid fitted on the first validation split of a four-way grouped split of each fit's development groups",
            "threshold_selection": "Maximum Youden index on pooled three-fold development out-of-fold calibrated probabilities, with higher sensitivity as tie-breaker",
            "roc_geometry": "Descriptive operating-point feasibility on held-out scores. Test-derived decision thresholds are excluded.",
            "folds": notes,
        },
        "heldout_scores": {
            "distribution": distribution(probabilities),
            "negative_distribution": distribution(probabilities[y == 0]),
            "positive_distribution": distribution(probabilities[y == 1]),
            "roc_auc": float(roc_auc_score(y, probabilities)),
            "mean_fold_roc_auc": float(np.mean([note["heldout_auc"] for note in notes])),
            "raw_margin_roc_auc": float(roc_auc_score(y, raw_margins)),
            "mean_fold_raw_margin_roc_auc": float(np.mean([note["heldout_raw_margin_auc"] for note in notes])),
            "average_precision": float(average_precision_score(y, probabilities)),
            "brier_score": float(brier_score_loss(y, probabilities)),
            "log_loss": float(log_loss(y, probabilities)),
            "reliability_bins": reliability(y, probabilities),
        },
        "prevalence_only_scores": {
            "definition": "Each held-out row received the observed positive fraction from its outer development groups",
            "mean": float(prevalence_scores.mean()),
            "brier_score": float(brier_score_loss(y, prevalence_scores)),
            "log_loss": float(log_loss(y, prevalence_scores)),
            "no_skill_average_precision": float(y.mean()),
        },
        "operating_points": {
            "always_positive": operating_point(y, np.ones_like(y, dtype=bool)),
            "fixed_0_50": {"threshold": 0.50, **operating_point(y, probabilities >= 0.50)},
            "fixed_0_70": {"threshold": 0.70, **operating_point(y, probabilities >= 0.70)},
            "development_oof_youden": {"threshold_by_fold": [note["development_oof_threshold"] for note in notes],
                                       **operating_point(y, probabilities >= thresholds)},
        },
        "heldout_roc_geometry": roc_geometry(y, probabilities),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--seed", type=int, default=42)
    args = parser.parse_args()
    if args.output.exists():
        parser.error("Choose an unused output path to preserve existing results.")
    report = run(args.input, seed=args.seed)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with args.output.open("x", encoding="utf-8") as output:
        json.dump(report, output, indent=2, allow_nan=False)
        output.write("\n")
    print(args.output, flush=True)


if __name__ == "__main__":
    main()
