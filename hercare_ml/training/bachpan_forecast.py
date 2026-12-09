"""Evaluate a research-only Bachpan 3-to-6-month postpartum PHQ-9 forecast."""
from __future__ import annotations

import argparse
from dataclasses import dataclass
from hashlib import sha256
import json
from pathlib import Path

import numpy as np
import pandas as pd
from scipy import __version__ as scipy_version
from scipy.special import expit
from sklearn import __version__ as sklearn_version
from sklearn.impute import SimpleImputer
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import average_precision_score, brier_score_loss, log_loss, roc_auc_score
from sklearn.pipeline import make_pipeline
from sklearn.preprocessing import StandardScaler

from training.bachpan_peri_dep import COMPONENTS, add_peri_dep_components
from training.bachpan_prepare import MONTH3_ITEMS
from training.forecast_train import grouped_folds


PHQ9_CUTOFF = 10
REGULARIZATION_GRID = (0.03, 0.1, 0.3, 1.0, 3.0)
THRESHOLD_GRID = np.arange(2, 33) / 40
ARMS = {
    "usual_care": "Enhanced usual care cluster",
    "intervention": "Thinking Healthy Programme cluster",
    "unknown": "Cluster assignment unavailable",
}

# Before model fitting, the only allowable fields are documented measurements
# from pregnancy or month three. Assignment is retained for subgroup reporting.
FEATURES = {
    "phq9_3m": ("3-month PHQ-9", 0, 27),
    "phq9_baseline": ("Prenatal PHQ-9", 0, 27),
    "phq2_3m": ("3-month PHQ-2", 0, 6),
    "age_years": ("Maternal age at enrollment", 18, 65),
    "education_years": ("Years of education at enrollment", 0, 35),
    "children_count": ("Living children at enrollment", 0, 20),
    "household_size": ("Household size at enrollment", 0, 60),
}
FEATURE_PROFILES = {
    "last_score": ("phq9_3m",),
    "screen_history": ("phq9_3m", "phq9_baseline", "phq2_3m"),
    "screen_and_context": tuple(FEATURES),
}


def read_cohort(input_path: Path, audit_path: Path):
    audit = json.loads(audit_path.read_text(encoding="utf-8-sig"))
    source = audit["source"]
    prepared_sha = sha256(input_path.read_bytes()).hexdigest()
    if prepared_sha != audit.get("prepared_sha256"):
        raise ValueError("Prepared Bachpan CSV differs from the audited extraction")
    if source.get("doi", "").lower().removeprefix("https://doi.org/") != "10.7910/dvn/ije2pc":
        raise ValueError("Expected the audited Bachpan longitudinal cohort")
    frame = pd.read_csv(input_path, dtype=str, encoding="utf-8-sig", keep_default_na=False)
    if frame.empty or frame.participant_id.eq("").any() or frame.participant_id.duplicated().any():
        raise ValueError("Expected one row per named Bachpan participant")
    frame = frame.sort_values("participant_id", kind="stable").reset_index(drop=True)
    bounds = {
        "phq9_6m": (0, 27),
        **{key: (0, 3) for key in MONTH3_ITEMS},
        **{key: (minimum, maximum) for key, (_, minimum, maximum) in FEATURES.items() if key != "phq2_3m"},
    }
    for key, (minimum, maximum) in bounds.items():
        if key not in frame and key not in {"phq9_3m", "phq9_6m"}:
            continue
        numeric = pd.to_numeric(frame[key].replace("", np.nan), errors="raise")
        observed = numeric.dropna()
        if not (observed.between(minimum, maximum) & observed.mod(1).eq(0)).all():
            raise ValueError(f"Out-of-range or nonintegral Bachpan value in {key}")
        frame[key] = numeric
    mood_items = list(MONTH3_ITEMS[:2])
    if set(mood_items).issubset(frame):
        frame["phq2_3m"] = frame[mood_items].sum(axis=1, min_count=2)
    if "arm" not in frame:
        frame["arm"] = "unknown"
    frame["arm"] = frame["arm"].replace("", "unknown")
    if not frame["arm"].isin(ARMS).all():
        raise ValueError("Expected canonical Bachpan assignment labels")
    missing_index = frame.phq9_3m.isna()
    missing_outcome = ~missing_index & frame.phq9_6m.isna()
    eligible = frame.loc[~(missing_index | missing_outcome)].reset_index(drop=True)
    if eligible.empty:
        raise ValueError("No genuine paired 3- and 6-month Bachpan PHQ-9 assessments")

    group_field = "cluster_id"
    if group_field not in eligible or eligible[group_field].eq("").any():
        group_field = "participant_id"
    elif (eligible.loc[eligible.arm.ne("unknown")].groupby(group_field).arm.nunique() > 1).any():
        raise ValueError("Bachpan cluster IDs conflict with the cluster-level assignments")
    y = eligible.phq9_6m.ge(PHQ9_CUTOFF).astype(int)
    counts = {
        "name": "Bachpan cohort, rural Pakistan",
        "source_url": source["url"],
        "source_doi": source["doi"],
        "source_version": source["version"],
        "source_license": source["license"],
        "source_sha256": source["raw_sha256"],
        "codebook_url": source["codebook_url"],
        "prepared_sha256": prepared_sha,
        "n_source": len(frame),
        "n_analyzed": len(eligible),
        "n_excluded_no_3m_phq9": int(missing_index.sum()),
        "n_excluded_no_6m_phq9": int(missing_outcome.sum()),
        "n_positive": int(y.sum()),
        "n_clusters": int(eligible.cluster_id.nunique()) if group_field == "cluster_id" else None,
        "arms": {
            arm: {"label": label, "n": int(member.sum()), "n_positive": int(y[member].sum())}
            for arm, label in ARMS.items() if (member := eligible.arm.eq(arm)).any()
        },
    }
    return eligible, y, group_field, counts


def binary_metrics(y, predictions, scores=None, *, probabilities=False):
    y, predictions = np.asarray(y), np.asarray(predictions, dtype=bool)
    tn = int(((y == 0) & ~predictions).sum())
    fp = int(((y == 0) & predictions).sum())
    fn = int(((y == 1) & ~predictions).sum())
    tp = int(((y == 1) & predictions).sum())

    def ratio(numerator, denominator):
        return numerator / denominator if denominator else None

    sensitivity, specificity = ratio(tp, tp + fn), ratio(tn, tn + fp)
    discrimination = scores is not None and tp + fn > 0 and tn + fp > 0
    return {
        "n": len(y),
        "n_positive": tp + fn,
        "accuracy": ratio(tn + tp, len(y)),
        "sensitivity": sensitivity,
        "specificity": specificity,
        "balanced_accuracy": (sensitivity + specificity) / 2 if discrimination or (tp + fn and tn + fp) else None,
        "precision": ratio(tp, tp + fp),
        "npv": ratio(tn, tn + fn),
        "f1": ratio(2 * tp, 2 * tp + fp + fn),
        "roc_auc": float(roc_auc_score(y, scores)) if discrimination else None,
        "average_precision": float(average_precision_score(y, scores)) if discrimination else None,
        "brier": float(brier_score_loss(y, scores)) if probabilities and len(y) else None,
        "confusion": {"tn": tn, "fp": fp, "fn": fn, "tp": tp},
    }


def threshold_for(y, probabilities):
    gains = [
        ((probabilities[y == 1] >= cutoff).mean() + (probabilities[y == 0] < cutoff).mean()) / 2
        for cutoff in THRESHOLD_GRID
    ]
    best = np.isclose(gains, max(gains), rtol=0, atol=1e-12)
    return float(min(THRESHOLD_GRID[best], key=lambda cutoff: (abs(cutoff - 0.5), cutoff)))


def pipeline(c):
    return make_pipeline(
        SimpleImputer(strategy="median", keep_empty_features=True),
        StandardScaler(),
        LogisticRegression(C=c, solver="lbfgs", max_iter=500),
    )


@dataclass
class TrainedForecast:
    name: str
    columns: tuple[str, ...]
    c: float
    model: object
    calibration_intercept: float
    calibration_slope: float
    threshold: float
    selected_loss: float

    def predict(self, frame):
        logits = self.model.decision_function(frame[list(self.columns)])
        return expit(self.calibration_intercept + self.calibration_slope * logits)


def train_on_groups(frame, y, groups, seed, feature_profiles=FEATURE_PROFILES):
    fit, calibration = grouped_folds(y, groups, 4, seed, "calibration")[0]
    x_fit = frame.iloc[fit].reset_index(drop=True)
    y_fit = y.iloc[fit].reset_index(drop=True)
    fit_groups = groups.iloc[fit].reset_index(drop=True)
    tuning = grouped_folds(y_fit, fit_groups, 3, seed + 1, "tuning")
    profiles = {}
    for name, profile in feature_profiles.items():
        columns = tuple(column for column in profile if column in x_fit and x_fit[column].notna().any())
        if columns not in profiles.values():
            profiles[name] = columns

    candidates = []
    for name, columns in profiles.items():
        subset = x_fit[list(columns)]
        for c in REGULARIZATION_GRID:
            predictions = np.full(len(y_fit), np.nan)
            for train, validation in tuning:
                model = pipeline(c).fit(subset.iloc[train], y_fit.iloc[train])
                predictions[validation] = model.predict_proba(subset.iloc[validation])[:, 1]
            candidates.append((float(log_loss(y_fit, predictions)), name, columns, c))
    selected_loss, name, columns, c = min(candidates, key=lambda entry: entry[0])
    model = pipeline(c).fit(x_fit[list(columns)], y_fit)

    calibration_y = y.iloc[calibration].to_numpy()
    logits = model.decision_function(frame.iloc[calibration][list(columns)]).reshape(-1, 1)
    sigmoid = LogisticRegression(C=1.0, max_iter=500).fit(logits, calibration_y)
    intercept, slope = float(sigmoid.intercept_[0]), float(sigmoid.coef_[0, 0])
    if slope <= 0:
        # Preserve risk ordering if a small calibration partition is uninformative.
        intercept, slope = 0.0, 1.0
    threshold = threshold_for(calibration_y, expit(intercept + slope * logits.ravel()))
    result = TrainedForecast(name, columns, c, model, intercept, slope, threshold, selected_loss)
    return result, fit, calibration


def partition_counts(y, groups, indices):
    return {
        "n": len(indices),
        "n_positive": int(y.iloc[indices].sum()),
        "n_groups": int(groups.iloc[indices].nunique()),
    }


def bootstrap_intervals(y, predictions, scores, draws):
    values = {key: [] for key in ("accuracy", "sensitivity", "specificity", "balanced_accuracy", "roc_auc")}
    for indices in draws:
        sampled_scores = None if scores is None else scores[indices]
        metrics = binary_metrics(y[indices], predictions[indices], sampled_scores)
        for key in values:
            if metrics[key] is not None:
                values[key].append(metrics[key])
    return {key: np.quantile(scores_for_metric, [0.025, 0.975]).tolist()
            for key, scores_for_metric in values.items() if scores_for_metric}


def paired_balanced_accuracy(y, baseline, transfer, draws):
    def difference(indices):
        labels = y[indices]
        correct_gain = (transfer[indices] == labels).astype(int) - (baseline[indices] == labels)
        return float((correct_gain[labels == 1].mean() + correct_gain[labels == 0].mean()) / 2)

    differences = [difference(indices) for indices in draws if np.unique(y[indices]).size == 2]
    return {
        "difference": difference(np.arange(len(y))),
        "group_bootstrap_95_ci": np.quantile(differences, [0.025, 0.975]).tolist(),
    }


def portable_model(trained, dataset_hash):
    scaler, imputer, model = (trained.model[name] for name in ("standardscaler", "simpleimputer", "logisticregression"))
    intercept = trained.calibration_intercept + trained.calibration_slope * model.intercept_[0]
    coefficients = trained.calibration_slope * model.coef_[0]
    features = []
    for idx, key in enumerate(trained.columns):
        label, lower, upper = FEATURES[key]
        features.append({
            "key": key, "label": label, "min": lower, "max": upper,
            "median": float(imputer.statistics_[idx]), "mean": float(scaler.mean_[idx]),
            "scale": float(scaler.scale_[idx]), "coefficient": float(coefficients[idx]),
        })
    examples = []
    for label, early, prenatal, mood in [("Lower example scores", 3, 5, 1), ("Higher example scores", 14, 16, 4)]:
        values = {"phq9_3m": early, "phq9_baseline": prenatal, "phq2_3m": mood,
                  "age_years": 27, "education_years": 8, "children_count": 2, "household_size": 6}
        inputs = {key: values[key] for key in trained.columns}
        score = intercept + sum(
            feature["coefficient"] * (inputs[feature["key"]] - feature["mean"]) / feature["scale"]
            for feature in features
        )
        probability = float(expit(score))
        expected = trained.predict(pd.DataFrame([inputs]))[0]
        if not np.isclose(probability, expected, rtol=0, atol=1e-12):
            raise ValueError("Portable Bachpan coefficients differ from the fitted pipeline")
        examples.append({"label": label, "inputs": inputs,
                         "probability": probability, "positive": probability >= trained.threshold})
    return {
        "schema_version": 1,
        "dataset_sha256": dataset_hash,
        "research_only": True,
        "threshold": trained.threshold,
        "intercept": float(intercept),
        "features": features,
        "examples": examples,
    }


def run(input_path: Path, audit_path: Path, out_dir: Path, *, peri_dep_paths=None, seed=42):
    if out_dir.exists():
        raise FileExistsError("Choose a new experiment directory for the Bachpan run")
    frame, y, group_field, dataset = read_cohort(input_path, audit_path)
    feature_trials = {"logistic": ("Regularized logistic forecast", FEATURE_PROFILES)}
    transfer_audit = None
    if peri_dep_paths is not None:
        frame, transfer_audit = add_peri_dep_components(frame, *peri_dep_paths)
        for kind, label, extra in (
            ("bachpan_items", "Bachpan forecast with month-three items", MONTH3_ITEMS),
            ("peri_dep_transfer", "Bachpan forecast with PERI_DEP components", COMPONENTS),
        ):
            feature_trials[kind] = (
                label,
                {name: profile + extra for name, profile in FEATURE_PROFILES.items()},
            )
    groups = frame[group_field]
    outer = grouped_folds(y, groups, 5, seed, "outer estimation")
    last_scores = frame.phq9_3m.to_numpy()
    majority = np.zeros(len(frame), dtype=bool)
    probabilities = {name: np.full(len(frame), np.nan) for name in feature_trials}
    flags = {name: np.zeros(len(frame), dtype=bool) for name in feature_trials}
    covered = np.zeros(len(frame), dtype=int)
    folds = []
    for idx, (train, test) in enumerate(outer, start=1):
        train_frame = frame.iloc[train].reset_index(drop=True)
        train_y = y.iloc[train].reset_index(drop=True)
        train_groups = groups.iloc[train].reset_index(drop=True)
        majority[test] = y.iloc[train].mean() > 0.5
        covered[test] += 1
        selections = {}
        for name, (_, profiles) in feature_trials.items():
            trained, fit, calibration = train_on_groups(train_frame, train_y, train_groups, seed + idx * 10, profiles)
            probabilities[name][test] = trained.predict(frame.iloc[test])
            flags[name][test] = probabilities[name][test] >= trained.threshold
            selections[name] = {
                "selected_profile": trained.name,
                "selected_features": list(trained.columns),
                "selected_c": trained.c,
                "inner_log_loss": trained.selected_loss,
                "threshold": trained.threshold,
            }
        folds.append({
            "fold": idx,
            "partitions": {
                name: partition_counts(y, groups, indices)
                for name, indices in (("fit", train[fit]), ("calibration_and_threshold", train[calibration]), ("held_out", test))
            },
            **selections["logistic"],
            "model_selections": selections,
        })
    if not (covered == 1).all() or not all(np.isfinite(scores).all() for scores in probabilities.values()):
        raise ValueError("Expected exactly one held-out prediction per Bachpan participant and model")

    rng = np.random.default_rng(seed + 1337)
    group_codes, unique_groups = pd.factorize(groups)
    group_indexes = [np.flatnonzero(group_codes == code) for code in range(len(unique_groups))]
    sample_group_codes = rng.integers(0, len(unique_groups), size=(1000, len(unique_groups)))
    draws = [np.concatenate([group_indexes[code] for code in draw]) for draw in sample_group_codes]
    subgroups = {
        "month3_below10": last_scores < PHQ9_CUTOFF,
        "month3_at_least10": last_scores >= PHQ9_CUTOFF,
        **{arm: frame.arm.eq(arm).to_numpy() for arm in dataset["arms"]},
    }
    models = {}
    y_array = y.to_numpy()
    for name, label, predictions, scores in (
        ("majority", "Training-set majority class", majority, None),
        ("last_phq9", "3-month PHQ-9 at the cutoff of 10", last_scores >= PHQ9_CUTOFF, last_scores),
        *((name, label, flags[name], probabilities[name]) for name, (label, _) in feature_trials.items()),
    ):
        is_forecast = name in feature_trials
        metrics = binary_metrics(y_array, predictions, scores, probabilities=is_forecast)
        metrics["group_bootstrap_95_ci"] = bootstrap_intervals(y_array, predictions, scores, draws)
        models[name] = {
            "label": label,
            "metrics": metrics,
            "subgroups": {
                key: binary_metrics(y_array[mask], predictions[mask], None if scores is None else scores[mask],
                                    probabilities=is_forecast)
                for key, mask in subgroups.items() if mask.any()
            },
        }

    report = {
        "schema_version": 1,
        "status": "evaluated",
        "research_only": True,
        "dataset": dataset,
        "endpoint": {
            "predictor_visit_months": 3,
            "outcome_visit_months": 6,
            "outcome_phq9_at_least": PHQ9_CUTOFF,
        },
        "evaluation": {
            "method": "Nested grouped cross-validation with one held-out prediction per participant",
            "group_field": group_field,
            "n_folds": len(outer),
            "seed": seed,
            "scikit_learn_version": sklearn_version,
            "scipy_version": scipy_version,
            "score_threshold_method": "Highest balanced accuracy on separate outer-training calibration groups over cutoffs 0.05–0.80 in steps of 0.025, ties closest to 0.50",
            "tuning": "Three-fold grouped inner cross-validation, selecting feature profile and logistic C by log loss",
            "calibration": "Sigmoid on grouped outer-training calibration holdout, with uncalibrated fallback if the slope is nonpositive",
            "uncertainty_method": "Exploratory percentile intervals from 1,000 group-bootstrap resamples of fixed held-out predictions",
            "folds": folds,
        },
        "models": models,
        "limitations": [
            "The target is a positive PHQ-9 screen at six months. Clinical diagnosis requires a separate assessment.",
            "The subgroup below 10 at month three measures subsequent threshold crossing. It can include women with earlier depression.",
            "The study ran in one rural Pakistani setting and oversampled women with prenatal depression. Baseline risk may differ in HerCare users.",
            "The cohort spans Thinking Healthy Programme and enhanced usual care cluster assignments. Individual enrollment in the intervention and actual treatment exposure may vary.",
            "Only women with observed screens at both visits contribute to evaluation. Follow-up attrition can change the observed case mix.",
            "Internal held-out groups come from the same study. External validation and clinical utility remain unestablished.",
            "Bootstrap intervals are conditional on the fitted cross-validation predictions. Subgroup results are exploratory.",
        ],
    }
    if group_field == "participant_id":
        report["limitations"].append("Some verified village cluster IDs were unavailable. Participant separation does not ensure village separation.")
    if transfer_audit is not None:
        transfer_audit["balanced_accuracy_vs_logistic"] = paired_balanced_accuracy(
            y_array, flags["logistic"], flags["peri_dep_transfer"], draws,
        )
        report["peri_dep_transfer"] = transfer_audit
        report["limitations"].append(
            "PERI_DEP uses a combined EPDS–PHQ questionnaire with no matching follow-up target. "
            "The transfer comparison tests an exploratory representation based on shared symptom wording."
        )
    demo, _, _ = train_on_groups(frame, y, groups, seed + 1000)
    model_json = portable_model(demo, dataset["prepared_sha256"])
    out_dir.mkdir(parents=True, exist_ok=False)
    for path, artifact in ((out_dir / "report.json", report), (out_dir / "model.json", model_json)):
        path.write_text(json.dumps(artifact, indent=2, ensure_ascii=False, allow_nan=False) + "\n", encoding="utf-8")
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", type=Path, required=True)
    parser.add_argument("--audit", type=Path, required=True)
    parser.add_argument("--output-dir", type=Path, required=True)
    parser.add_argument("--peri-dep-oversampled", type=Path)
    parser.add_argument("--peri-dep-original", type=Path)
    args = parser.parse_args()
    if bool(args.peri_dep_oversampled) != bool(args.peri_dep_original):
        parser.error("Provide both published PERI_DEP files for the transfer comparison")
    peri_dep_paths = (args.peri_dep_oversampled, args.peri_dep_original) if args.peri_dep_oversampled else None
    report = run(args.input, args.audit, args.output_dir, peri_dep_paths=peri_dep_paths)
    for name, result in report["models"].items():
        metrics = result["metrics"]
        print(f"{name}: accuracy={metrics['accuracy']:.1%}, sensitivity={metrics['sensitivity']:.1%}, "
              f"specificity={metrics['specificity']:.1%}")


if __name__ == "__main__":
    main()
