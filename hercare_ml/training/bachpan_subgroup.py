"""Evaluate screening forecasts for Bachpan mothers below 10 at month three."""
from __future__ import annotations

import argparse
from dataclasses import dataclass
import json
from pathlib import Path

import numpy as np
from sklearn.base import clone
from sklearn.ensemble import GradientBoostingClassifier
from sklearn.impute import SimpleImputer
from sklearn.metrics import roc_auc_score, roc_curve
from sklearn.model_selection import StratifiedGroupKFold
from sklearn.pipeline import make_pipeline

from training.bachpan_forecast import (
    FEATURE_PROFILES, PHQ9_CUTOFF, binary_metrics, bootstrap_intervals, pipeline, read_cohort,
)
from training.bachpan_peri_dep import COMPONENTS, add_peri_dep_components
from training.bachpan_prepare import MONTH3_ITEMS
from training.forecast_train import grouped_folds


@dataclass(frozen=True)
class Candidate:
    name: str
    columns: tuple[str, ...]
    estimator: object


def candidate_models():
    history = FEATURE_PROFILES["screen_history"]
    profiles = {
        "screen_history": history,
        "screen_and_context": FEATURE_PROFILES["screen_and_context"],
        "symptom_items": ("phq9_3m", "phq9_baseline", *MONTH3_ITEMS),
        "peri_dep": history + COMPONENTS,
    }
    for profile, columns in profiles.items():
        for c in (0.03, 0.1, 0.3, 1.0):
            yield Candidate(f"logistic/{profile}/C={c:g}", columns, pipeline(c))
    for profile in ("screen_history", "symptom_items"):
        for depth in (1, 2):
            estimator = make_pipeline(
                SimpleImputer(strategy="median", keep_empty_features=True),
                GradientBoostingClassifier(
                    max_depth=depth, n_estimators=55, min_samples_leaf=20, learning_rate=0.05, random_state=42,
                ),
            )
            yield Candidate(f"boosting/{profile}/depth={depth}", profiles[profile], estimator)


def weaker_rate_cutoff(y, scores):
    false_positive, sensitivity, cutoffs = roc_curve(y, scores, drop_intermediate=False)
    specificity = 1.0 - false_positive
    best = max(
        np.flatnonzero(np.isfinite(cutoffs)),
        key=lambda i: (min(sensitivity[i], specificity[i]), sensitivity[i] + specificity[i], sensitivity[i]),
    )
    return float(cutoffs[best])


def inner_partitions(y, groups, eligible, seed):
    # The four strata help distribute both outcomes inside and outside the target subgroup.
    strata = y * 2 + eligible
    splitter = StratifiedGroupKFold(n_splits=4, shuffle=True, random_state=seed)
    folds = list(splitter.split(np.zeros(len(y)), strata, groups))
    for fit, validation in folds:
        if np.intersect1d(groups[fit], groups[validation]).size:
            raise ValueError("Overlapping village clusters in development folds")
        if any(np.unique(y[part][eligible[part]]).size != 2 for part in (fit, validation)):
            raise ValueError("Each inner split needs both screening outcomes in the subgroup")
    return folds


def tune(frame, y, eligible, folds, *, subgroup_only):
    best_auc = -np.inf
    best = None
    for candidate in candidate_models():
        values = frame[list(candidate.columns)]
        predictions = np.full(len(y), np.nan)
        for fit, validation in folds:
            train = fit[eligible[fit]] if subgroup_only else fit
            valid = validation[eligible[validation]]
            model = clone(candidate.estimator).fit(values.iloc[train], y[train])
            predictions[valid] = model.predict_proba(values.iloc[valid])[:, 1]
        scores = predictions[eligible]
        if not np.isfinite(scores).all():
            raise ValueError("Every development participant in the subgroup needs one prediction")
        auc = roc_auc_score(y[eligible], scores)
        if auc > best_auc:
            best_auc = auc
            best = candidate, scores
    candidate, scores = best
    cutoff = weaker_rate_cutoff(y[eligible], scores)
    fit = eligible if subgroup_only else np.ones(len(y), dtype=bool)
    model = clone(candidate.estimator).fit(frame.loc[fit, list(candidate.columns)], y[fit])
    return candidate, model, cutoff, float(best_auc)


def summarize(y, flags, scores, draws):
    return {
        **binary_metrics(y, flags, scores),
        "group_bootstrap_95_ci": bootstrap_intervals(y, flags, scores, draws),
    }


def run(input_path, audit_path, previous_report_path, peri_dep_paths, one_month, *, seed=42):
    frame, labels, group_field, dataset = read_cohort(input_path, audit_path)
    if group_field != "cluster_id":
        raise ValueError("This evaluation requires independently held-out village clusters")
    previous = json.loads(previous_report_path.read_text(encoding="utf-8"))
    if previous["dataset"]["prepared_sha256"] != dataset["prepared_sha256"]:
        raise ValueError("The previous comparison must use the same audited Bachpan cohort")
    if previous["evaluation"]["seed"] != seed or previous["evaluation"]["group_field"] != group_field:
        raise ValueError("The previous comparison must use the same held-out group assignment")
    frame, source = add_peri_dep_components(frame, *peri_dep_paths)
    if previous["peri_dep_transfer"]["source_sha256"] != source["source_sha256"]:
        raise ValueError("The previous comparison must use the same PERI_DEP source")
    y = labels.to_numpy()
    groups = frame[group_field].to_numpy()
    eligible = frame.phq9_3m.lt(PHQ9_CUTOFF).to_numpy()
    outer = grouped_folds(labels, frame[group_field], 5, seed, "Bachpan outer")
    methods = {"tuned": True, "full_cohort": False}
    predictions = {name: np.full(len(frame), np.nan) for name in methods}
    flags = {name: np.zeros(len(frame), dtype=bool) for name in methods}
    coverage = np.zeros(len(frame), dtype=int)
    fold_log = []
    for number, (train, holdout) in enumerate(outer, 1):
        train_frame = frame.iloc[train].reset_index(drop=True)
        test = holdout[eligible[holdout]]
        coverage[test] += 1
        tuning = inner_partitions(y[train], groups[train], eligible[train], seed + number * 10)
        selections = {}
        for name, subgroup_only in methods.items():
            candidate, model, cutoff, development_auc = tune(
                train_frame, y[train], eligible[train], tuning, subgroup_only=subgroup_only,
            )
            scores = model.predict_proba(frame.iloc[test][list(candidate.columns)])[:, 1]
            predictions[name][test] = scores
            flags[name][test] = scores >= cutoff
            selections[name] = {
                "model": candidate.name,
                "features": list(candidate.columns),
                "threshold": cutoff,
                "development_auc": development_auc,
            }
        fold_log.append({
            "fold": number,
            "n_training_clusters": len(set(groups[train])),
            "n_held_out_clusters": len(set(groups[test])),
            "n_held_out_subgroup": len(test),
            "n_held_out_positive": int(y[test].sum()),
            "selections": selections,
        })
    if not np.array_equal(coverage, eligible.astype(int)):
        raise ValueError("Expected one held-out prediction per eligible participant")

    target = y[eligible]
    target_groups = groups[eligible]
    indexes = [np.flatnonzero(target_groups == group) for group in np.unique(target_groups)]
    rng = np.random.default_rng(seed + 90)
    samples = rng.integers(0, len(indexes), size=(1000, len(indexes)))
    draws = [np.concatenate([indexes[i] for i in sample]) for sample in samples]
    labels_by_model = {
        "tuned": "Trained on mothers below 10",
        "full_cohort": "Full cohort with a subgroup cutoff",
    }
    models = {
        name: {
            "label": labels_by_model[name],
            "metrics": summarize(target, flags[name][eligible], predictions[name][eligible], draws),
        }
        for name in methods
    }
    previous_metrics = previous["models"]["peri_dep_transfer"]["subgroups"]["month3_below10"]
    if previous_metrics["n"] != len(target) or previous_metrics["n_positive"] != int(target.sum()):
        raise ValueError("Previous model subgroup counts do not match this evaluation")
    models["previous"] = {"label": "Previous Bachpan + PERI_DEP", "metrics": previous_metrics}
    models["majority"] = {
        "label": "Always predict below 10",
        "metrics": summarize(target, np.zeros(len(target), dtype=bool), None, draws),
    }
    for result in models.values():
        metrics = result["metrics"]
        metrics["above_70_both"] = min(metrics["sensitivity"], metrics["specificity"]) > 0.70
    return {
        "schema_version": 1,
        "status": "evaluated",
        "research_only": True,
        "dataset": {
            "n_analyzed": len(target),
            "n_positive": int(target.sum()),
            "n_clusters": len(indexes),
            "source_url": dataset["source_url"],
            "prepared_sha256": dataset["prepared_sha256"],
        },
        "endpoint": {
            "predictor_visit_months": 3,
            "outcome_visit_months": 6,
            "index_phq9_below": PHQ9_CUTOFF,
            "outcome_phq9_at_least": PHQ9_CUTOFF,
        },
        "evaluation": {
            "n_folds": len(outer),
            "n_inner_folds": 4,
            "seed": seed,
            "method": "Out-of-fold results in the original five village-cluster splits. Model selection uses four inner village-cluster folds and subgroup ROC AUC.",
            "threshold_method": "For each outer fold, choose the cutoff that maximizes the lower of sensitivity and specificity on inner subgroup predictions.",
            "uncertainty_method": "Percentile intervals from 1,000 village-cluster bootstrap draws of fixed held-out predictions.",
            "folds": fold_log,
        },
        "models": models,
        "one_month": one_month,
    }


def main():
    from training.bachpan_one_month import audit_one_month

    parser = argparse.ArgumentParser(description=__doc__)
    for flag in ("input", "audit", "raw-bachpan", "previous-report", "peri-dep-oversampled", "peri-dep-original", "output"):
        parser.add_argument(f"--{flag}", type=Path, required=True)
    args = parser.parse_args()
    report = run(
        args.input, args.audit, args.previous_report, (args.peri_dep_oversampled, args.peri_dep_original),
        audit_one_month(args.raw_bachpan),
    )
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(report, indent=2, ensure_ascii=False, allow_nan=False) + "\n", encoding="utf-8")
    for name, result in report["models"].items():
        metrics = result["metrics"]
        print(f"{name}: sensitivity={metrics['sensitivity']:.1%}, specificity={metrics['specificity']:.1%}, "
              f"accuracy={metrics['accuracy']:.1%}")


if __name__ == "__main__":
    main()
