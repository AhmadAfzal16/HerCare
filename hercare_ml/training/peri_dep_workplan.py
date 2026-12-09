"""Run grouped, nested PERI_DEP current-screening experiments and export aggregate results."""

from __future__ import annotations

import argparse
import hashlib
import json
from concurrent.futures import ProcessPoolExecutor
from dataclasses import dataclass
from functools import partial
from pathlib import Path

import numpy as np
import pandas as pd
import torch
from scipy.special import expit
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import average_precision_score
from sklearn.model_selection import StratifiedGroupKFold

from .curated_data import RESEARCH_FEATURES, prepare_peri_dep
from .curated_train import evaluate
from .peri_dep_neural import NEURAL_MODELS, fit_classifier
from .peri_dep_sampling import FoldFeatures, sample_arm


ARMS = ("none", "weighted", "random_over", "numeric_unresampled", "smote", "svm_smote",
        "smote_nc", "cgan", "conditional_wgan_gp", "ctgan")
NUMERIC_ARMS = {"numeric_unresampled", "smote", "svm_smote"}
THRESHOLD = 0.5
LOGISTIC_ID = "logistic_baseline"


@dataclass(frozen=True)
class Specification:
    architecture: str
    width: int
    epochs: int
    pca: bool


@dataclass
class Prediction:
    model: object
    features: FoldFeatures
    mode: str
    pca: bool
    calibration: LogisticRegression

    def __call__(self, frame):
        margins = self.model.decision_function(self.features.transform(frame, self.mode, self.pca))
        return self.calibration.predict_proba(margins.reshape(-1, 1))[:, 1]


def grouped_splits(indices, y, groups, splits, seed):
    splitter = StratifiedGroupKFold(n_splits=splits, shuffle=True, random_state=seed)
    for train, validation in splitter.split(indices, y[indices], groups[indices]):
        train, validation = indices[train], indices[validation]
        if set(groups[train]) & set(groups[validation]):
            raise RuntimeError("A feature pattern crosses split boundaries")
        if len(np.unique(y[train])) != 2 or len(np.unique(y[validation])) != 2:
            raise RuntimeError("Both screening classes are required in every real partition")
        yield train, validation


def sample_partitions(frame, target, partitions, arm, seed, gan_epochs, quick):
    for index, (fit, real_validation) in enumerate(partitions):
        real_train = frame.iloc[fit]
        encoding = FoldFeatures(real_train)
        sampled, labels, quality = sample_arm(arm, real_train, target[fit], encoding,
                                              seed + index, gan_epochs, quick)
        mode = "numeric" if arm in NUMERIC_ARMS else "mixed"
        designs = {pca: (encoding.transform(sampled, mode, pca),
                         encoding.transform(frame.iloc[real_validation], mode, pca))
                   for pca in (False, True)}
        yield labels, target[real_validation], designs, quality


def candidate_grid(quick):
    settings = [(12, 3), (12, 5)] if quick else [(12, 14), (24, 26)]
    return [Specification(model, width, epochs, pca)
            for model in NEURAL_MODELS for width, epochs in settings for pca in (False, True)]


def tune(arm, sampled_partitions, candidates, seed):
    scores = {}
    for candidate in candidates:
        per_split = []
        for index, (labels, validation, designs, _) in enumerate(sampled_partitions):
            training, heldout = designs[candidate.pca]
            model = fit_classifier(candidate.architecture, training, labels, width=candidate.width,
                                   epochs=candidate.epochs, seed=seed + index, weighted=(arm == "weighted"))
            per_split.append(float(average_precision_score(validation, model.decision_function(heldout))))
        scores[candidate] = float(np.mean(per_split))
    return scores


def trained_predictor(arm, candidate, training, labels, encoding, real_cal, y_cal, seed):
    mode = "numeric" if arm in NUMERIC_ARMS else "mixed"
    pca = candidate.pca if candidate else False
    design = encoding.transform(training, mode, pca)
    if candidate:
        model = fit_classifier(candidate.architecture, design, labels, width=candidate.width,
                               epochs=candidate.epochs, seed=seed, weighted=(arm == "weighted"))
    else:
        model = LogisticRegression(C=1.0, max_iter=1000).fit(design, labels)
    cal_logits = model.decision_function(encoding.transform(real_cal, mode, pca)).reshape(-1, 1)
    calibration = LogisticRegression(C=1.0, max_iter=1000).fit(cal_logits, y_cal)
    return Prediction(model, encoding, mode, pca, calibration)


def portable(frame, y, baseline_margins):
    encoding = FoldFeatures(frame)
    design = encoding.transform(frame)
    model = LogisticRegression(C=1.0, max_iter=1000).fit(design, y)
    calibrator = LogisticRegression(C=1.0, max_iter=1000).fit(baseline_margins[:, None], y)
    slope = calibrator.coef_[0, 0]
    coefficients = (slope * model.coef_[0]).tolist()
    intercept = float(slope * model.intercept_[0] + calibrator.intercept_[0])
    expected = calibrator.predict_proba(model.decision_function(design)[:, None])[:, 1]
    if not np.allclose(expit(design @ coefficients + intercept), expected):
        raise RuntimeError("Portable full-data coefficients did not reproduce Python predictions")
    return {"schema_version": 1, "kind": "logistic", "features": encoding.portable_features(),
            "coefficients": coefficients, "intercept": intercept, "threshold": THRESHOLD,
            "fit": "Refit on all curated rows. Sigmoid calibration uses raw grouped out-of-fold margins.",
            "evaluation_id": LOGISTIC_ID}


def choice_record(selected, scores):
    best_no_pca = max(score for candidate, score in scores.items() if not candidate.pca)
    best_pca = max(score for candidate, score in scores.items() if candidate.pca)
    return {"architecture": selected.architecture, "width": selected.width, "epochs": selected.epochs,
            "pca": selected.pca, "inner_average_precision": scores[selected],
            "best_inner_average_precision_without_pca": best_no_pca,
            "best_inner_average_precision_with_one_component": best_pca}


def write_json_atomic(path, data):
    temporary = path.with_suffix(".tmp")
    temporary.write_text(json.dumps(data, indent=2, allow_nan=False) + "\n", encoding="utf-8")
    temporary.replace(path)


def initialize_checkpoints(directory, source_sha256, quick, baseline_only, seed):
    directory.mkdir(parents=True, exist_ok=True)
    modules = ("peri_dep_workplan.py", "peri_dep_sampling.py", "peri_dep_neural.py",
               "peri_dep_figures.py", "curated_data.py", "curated_train.py")
    fingerprint = hashlib.sha256()
    for module in modules:
        fingerprint.update(Path(__file__).with_name(module).read_bytes())
    signature = {"source_sha256": source_sha256, "code_sha256": fingerprint.hexdigest(),
                 "seed": seed, "quick": quick, "baseline_only": baseline_only}
    manifest = directory / "manifest.json"
    if not manifest.exists():
        write_json_atomic(manifest, signature)
    elif json.loads(manifest.read_text(encoding="utf-8")) != signature:
        raise ValueError("Checkpoint input, code or settings differ. Use a new checkpoint directory.")


def fit_outer_fold(partition, *, frame, y, groups, outer_count, inner_count, seed,
                   quick, candidates, arms, fixed_models, gan_epochs, checkpoint_dir):
    from .peri_dep_figures import exact_shap

    torch.set_num_threads(1)
    fold, (development, heldout) = partition
    probabilities, shap_values = {}, {}
    fold_seed = seed + 100 * fold
    train, cal = next(grouped_splits(development, y, groups, 4, fold_seed))
    inner = list(grouped_splits(train, y, groups, inner_count, fold_seed + 1))
    outer_encoding = FoldFeatures(frame.iloc[train])
    real_cal = frame.iloc[cal]
    test = frame.iloc[heldout]
    generator = np.random.default_rng(fold_seed)
    background = frame.iloc[generator.choice(train, size=min(32, len(train)), replace=False)]
    explain = frame.iloc[generator.choice(heldout, size=min(12 if quick else 24, len(heldout)), replace=False)]
    fold_note = {"fold": fold, "fit_records": len(train), "calibration_records": len(cal),
                 "test_records": len(heldout), "fit_groups": len(set(groups[train])),
                 "calibration_groups": len(set(groups[cal])), "test_groups": len(set(groups[heldout])),
                 "one_component_real_training_explained_variance_ratio":
                     float(outer_encoding.pca.explained_variance_ratio_[0]), "arms": {}}
    checkpoint = None if checkpoint_dir is None else checkpoint_dir / f"fold-{fold}.json"

    def save_progress():
        if checkpoint is not None:
            write_json_atomic(checkpoint, {
                "heldout": heldout.tolist(),
                "probabilities": {key: values.tolist() for key, values in probabilities.items()},
                "baseline_margins": baseline_margins.tolist(),
                "shap_values": shap_values, "fold_note": fold_note,
            })

    if checkpoint is not None and checkpoint.exists():
        saved = json.loads(checkpoint.read_text(encoding="utf-8"))
        if saved["heldout"] != heldout.tolist():
            raise RuntimeError(f"Checkpoint for outer fold {fold} uses different held-out records.")
        probabilities = {key: np.asarray(values) for key, values in saved["probabilities"].items()}
        baseline_margins = np.asarray(saved["baseline_margins"])
        shap_values, fold_note = saved["shap_values"], saved["fold_note"]
        print(f"Outer fold {fold}/{outer_count} · resumed {len(fold_note['arms'])}/{len(arms)} arms",
              flush=True)
    else:
        baseline = trained_predictor("none", None, frame.iloc[train], y[train], outer_encoding,
                                     real_cal, y[cal], fold_seed)
        probabilities[LOGISTIC_ID] = baseline(test)
        baseline_margins = baseline.model.decision_function(outer_encoding.transform(test))
        shap_values[LOGISTIC_ID] = exact_shap(baseline, explain, background)
        save_progress()
    for arm in arms:
        if arm in fold_note["arms"]:
            continue
        print(f"Outer fold {fold}/{outer_count} · {arm}", flush=True)
        sampled = list(sample_partitions(frame, y, inner, arm, fold_seed, gan_epochs, quick))
        scores = tune(arm, sampled, candidates, fold_seed)
        selected = max(scores, key=scores.get)
        augmented, labels, quality = sample_arm(arm, frame.iloc[train], y[train], outer_encoding,
                                                fold_seed, gan_epochs, quick)
        by_model = {}
        if arm == "none":
            for architecture in fixed_models:
                pick = max((spec for spec in scores if spec.architecture == architecture), key=scores.get)
                predictor = trained_predictor(arm, pick, augmented, labels, outer_encoding,
                                              real_cal, y[cal], fold_seed)
                probabilities[architecture] = predictor(test)
                by_model[pick] = predictor
        winner = by_model.get(selected)
        if winner is None:
            winner = trained_predictor(arm, selected, augmented, labels, outer_encoding,
                                       real_cal, y[cal], fold_seed)
        result_id = f"{arm}_nested"
        probabilities[result_id] = winner(test)
        shap_values[result_id] = exact_shap(winner, explain, background)
        fold_note["arms"][arm] = {**choice_record(selected, scores), "outer_training_sampling": quality,
                                  "inner_training_sampling": [part[3] for part in sampled]}
        if by_model:
            fold_note["unresampled_classifiers"] = {spec.architecture: choice_record(spec, scores)
                                                     for spec in by_model}
        save_progress()
    return heldout, probabilities, baseline_margins, shap_values, fold_note


def run(input_path, output_dir, *, quick=False, seed=42, baseline_only=False, jobs=1, checkpoint_dir=None):
    from .peri_dep_figures import roc_figures, shap_figures

    if output_dir.exists():
        raise ValueError("Choose a new output directory to preserve existing results.")
    if jobs < 1:
        raise ValueError("At least one fold worker is required.")
    source_sha256 = hashlib.sha256(input_path.read_bytes()).hexdigest()
    if checkpoint_dir is not None:
        initialize_checkpoints(checkpoint_dir, source_sha256, quick, baseline_only, seed)
    prepared = prepare_peri_dep(pd.read_csv(input_path, encoding="utf-8-sig"))
    frame, y, groups = prepared.features, prepared.target.to_numpy(), prepared.groups.to_numpy()
    outer_count, inner_count = (3, 2) if quick else (5, 3)
    gan_epochs = 3 if quick else 30
    candidates = candidate_grid(quick)
    arms = () if baseline_only else ARMS
    fixed_models = () if baseline_only else NEURAL_MODELS
    ids = [LOGISTIC_ID, *fixed_models, *(f"{arm}_nested" for arm in arms)]
    probabilities = {key: np.full(len(y), np.nan) for key in ids}
    baseline_margins = np.full(len(y), np.nan)
    explanation_ids = [LOGISTIC_ID, *(f"{arm}_nested" for arm in arms)]
    shap_values = {key: [] for key in explanation_ids}
    fold_notes = []
    partitions = list(enumerate(grouped_splits(np.arange(len(y)), y, groups, outer_count, seed), start=1))
    fit = partial(fit_outer_fold, frame=frame, y=y, groups=groups,
                  outer_count=outer_count, inner_count=inner_count, seed=seed, quick=quick,
                  candidates=candidates, arms=arms, fixed_models=fixed_models, gan_epochs=gan_epochs,
                  checkpoint_dir=checkpoint_dir)

    def collect(folds):
        for heldout, predictions, margins, explanations, note in folds:
            for key, prediction in predictions.items():
                probabilities[key][heldout] = prediction
            baseline_margins[heldout] = margins
            for key, values in explanations.items():
                shap_values[key].extend(values)
            fold_notes.append(note)

    if jobs == 1:
        collect(map(fit, partitions))
    else:
        with ProcessPoolExecutor(max_workers=min(jobs, len(partitions))) as pool:
            collect(pool.map(fit, partitions))
    if any(not np.isfinite(values).all() for values in probabilities.values()):
        raise RuntimeError("Each pipeline must produce a finite prediction for every held-out row.")

    output_dir.mkdir(parents=True)
    results = {key: evaluate(y, prediction, THRESHOLD) for key, prediction in probabilities.items()}
    try:
        figures = {"roc": roc_figures(output_dir, y, probabilities, [LOGISTIC_ID, *fixed_models]),
                   "shap": shap_figures(output_dir, shap_values)}
    except ImportError as error:
        figures = {"status": "blocked", "reason": str(error)}
    report = {
        "schema_version": 1,
        "target": {"id": "current_screen_label", "task": "Cross-sectional PHQ-9 screening-label classification",
                   "positive_label": "Recorded PHQ-9 at least 10", "negative_label": "Recorded PHQ-9 below 10",
                   "positive_class": 1, "negative_class": 0},
        "dataset": {"records": len(y), "groups": len(set(groups)), "positive": int(y.sum()),
                    "negative": int(len(y) - y.sum()), "features": RESEARCH_FEATURES,
                    "source_id": "Zenodo 11403247",
                    "source_sha256": source_sha256,
                    "curation": prepared.audit},
        "validation": {"outer_folds": outer_count, "inner_folds": inner_count, "seed": seed,
                       "grouping": "Exact curated feature patterns; source participant IDs unavailable",
                       "mode": "baseline_only" if baseline_only else "bounded_quick" if quick else "full_grid",
                       "selection": "Average precision in grouped inner folds; all options use the same outer cases",
                       "calibration": "Platt sigmoid on a separate natural-distribution real grouped partition per outer fold",
                       "gan_epochs": gan_epochs, "folds": fold_notes},
        "results": results,
        "arm_winners": {arm: f"{arm}_nested" for arm in arms},
        "portable_baseline": portable(frame, y, baseline_margins),
        "figures": figures,
        "gates": {
            "forecast": {"status": "blocked", "reason": "No participant-linked, dated follow-up screening outcomes."},
            "transfer": {"status": "blocked", "reason": "No verified, licensed donor cohorts with compatible predictors and outcomes have been provided."},
        },
        "scope": {"resampling": "Only fold fit data. SMOTE and SVMSMOTE use identical numeric-only predictors. Synthetic records are excluded from calibration, evaluation and export.",
                  "pca": "Compare 0 (none) or 1 component for two numeric fields, keeping missing flags and any categorical inputs. An elbow cannot be identified from two fields.",
                  "conditional_gans": "Compare vector cGAN, conditional WGAN-GP and CTGAN. Rows are tabular, with no spatial or temporal convolution axis.",
                  "fixed_roc_classifiers": [LOGISTIC_ID, *fixed_models],
                  "shap": "Exact six-field interventional Shapley values for each prediction wrapper using real, same-fold training background and a small real outer test sample. Signs are probability-scale effects; sampling correlation limits causal interpretation."},
    }
    path = output_dir / "report.json"
    write_json_atomic(path, report)
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", type=Path, required=True)
    parser.add_argument("--output-dir", type=Path, required=True)
    parser.add_argument("--quick", action="store_true", help="Fewer folds and training epochs for a bounded run")
    parser.add_argument("--seed", type=int, default=42)
    parser.add_argument("--jobs", type=int, default=1, help="Run independent outer folds in this many workers")
    parser.add_argument("--baseline-only", action="store_true", help="Only the portable logistic comparator")
    parser.add_argument("--checkpoint-dir", type=Path,
                        help="Local directory for intermediate fold outputs. Use the same directory to resume.")
    args = parser.parse_args()
    run(args.input, args.output_dir, quick=args.quick, seed=args.seed,
        baseline_only=args.baseline_only, jobs=args.jobs, checkpoint_dir=args.checkpoint_dir)
    print(args.output_dir / "report.json", flush=True)


if __name__ == "__main__":
    main()
