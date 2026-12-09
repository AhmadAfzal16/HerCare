"""Aggregate ROC figures and exact six-original-field Shapley explanations."""

from __future__ import annotations

from math import comb

import numpy as np
import pandas as pd
from sklearn.metrics import roc_auc_score, roc_curve


def exact_shap(predict, heldout, background):
    fields = heldout.columns.tolist()
    size = len(fields)
    masks = range(1 << size)
    weights = np.array([1 / (size * comb(size - 1, count)) for count in range(size)])
    base = float(np.mean(predict(background)))
    baselines = [background.copy() for _ in masks]
    results = []
    for _, row in heldout.iterrows():
        blocks = []
        for mask, reference in zip(masks, baselines):
            columns = {field: row[field] for index, field in enumerate(fields) if mask & (1 << index)}
            blocks.append(reference.assign(**columns))
        merged = pd.concat(blocks, ignore_index=True)
        scores = np.concatenate([predict(merged.iloc[start:start + 512])
                                 for start in range(0, len(merged), 512)])
        expected = scores.reshape(len(masks), len(background)).mean(axis=1)
        effects = np.zeros(size)
        for mask in masks:
            for index in range(size):
                bit = 1 << index
                if not mask & bit:
                    effects[index] += weights[mask.bit_count()] * (expected[mask | bit] - expected[mask])
        if not np.isclose(base + effects.sum(), expected[-1], atol=1e-6):
            raise RuntimeError("Exact Shapley effects do not reconstruct the screening probability")
        results.append((base, float(expected[-1]), dict(zip(fields, effects.tolist()))))
    return results


def _plotting():
    import matplotlib

    matplotlib.use("Agg")
    import matplotlib.pyplot as plot

    return plot


def _save(plot, figure, output_dir, filename):
    figure.tight_layout()
    figure.savefig(output_dir / filename, dpi=150, bbox_inches="tight")
    plot.close(figure)
    return filename


def _label(name):
    return name.replace("_", " ").capitalize()


def roc_figures(output_dir, y, probabilities, fixed_ids):
    plot = _plotting()

    def draw(ids, title, path):
        figure, axis = plot.subplots(figsize=(7.4, 5.4))
        for key in ids:
            prediction = probabilities[key]
            fpr, tpr, _ = roc_curve(y, prediction)
            axis.plot(fpr, tpr, label=f"{_label(key)} ({roc_auc_score(y, prediction):.3f})")
        axis.plot([0, 1], [0, 1], linestyle=":", color="gray")
        axis.set(xlim=(0, 1), ylim=(0, 1.02), xlabel="False-positive rate", ylabel="Sensitivity", title=title)
        axis.legend(loc="lower right", fontsize=9)
        return _save(plot, figure, output_dir, path)

    return {"comparison": draw(fixed_ids, "Group-held-out PERI_DEP screening ROC", "roc_comparison.png"),
            "individual": {key: draw([key], f"PERI_DEP ROC · {_label(key)}", f"roc_{key}.png")
                           for key in probabilities}}


def shap_figures(output_dir, explanations):
    plot = _plotting()
    figures = {}
    for key, records in explanations.items():
        fields = list(records[0][2])
        values = np.asarray([[effects[field] for field in fields] for _, _, effects in records])
        order = np.argsort(np.mean(np.abs(values), axis=0))
        labels = [_label(fields[index]) for index in order]
        figure, axis = plot.subplots(figsize=(8.6, 4.5))
        for pos, index in enumerate(order):
            effect = values[:, index]
            # Assign points in nearby horizontal bins progressively above/below their row.
            edges = np.linspace(effect.min(), effect.max() + 1e-9, 13)
            y = np.zeros(len(effect))
            for bin_number in range(12):
                points = np.flatnonzero(np.searchsorted(edges[1:-1], effect, side="right") == bin_number)
                slots = np.arange(len(points)) - (len(points) - 1) / 2
                y[points] = slots * min(0.08, 0.62 / max(1, len(points)))
            axis.scatter(effect, pos + y, s=13, alpha=0.65, color="#356c84")
        axis.axvline(0, color="#77828b", linewidth=0.8)
        axis.set(yticks=range(len(labels)), yticklabels=labels, xlabel="Change in screening-label probability",
                 title=f"Original-field SHAP beeswarm · {_label(key)}")
        beeswarm = _save(plot, figure, output_dir, f"shap_beeswarm_{key}.png")

        figure, axis = plot.subplots(figsize=(8.6, 4.5))
        for pos, index in enumerate(order):
            effect = values[:, index]
            if np.ptp(effect) < 1e-12:
                axis.scatter(effect[0], pos, color="#356c84", s=18)
            else:
                axis.violinplot(effect, positions=[pos], vert=False, showmedians=True)
        axis.axvline(0, color="#77828b", linewidth=0.8)
        axis.set(yticks=range(len(labels)), yticklabels=labels, xlabel="Change in screening-label probability",
                 title=f"Original-field SHAP violin · {_label(key)}")
        violin = _save(plot, figure, output_dir, f"shap_violin_{key}.png")

        ordered = sorted(fields, key=lambda field: abs(records[0][2][field]), reverse=True)
        base, probability, effects = records[0]
        figure, axis = plot.subplots(figsize=(8.6, 4.5))
        start = base
        for pos, field in enumerate(ordered):
            effect = effects[field]
            following = start + effect
            axis.barh(pos, abs(effect), left=min(start, following), height=0.5,
                      color="#953f5d" if effect > 0 else "#21706b")
            axis.text(max(start, following), pos, f" {effect:+.3f}", va="center", fontsize=8)
            start = following
        axis.axvline(base, linestyle=":", color="#59636c", label=f"Background {base:.3f}")
        axis.axvline(probability, linestyle="--", color="#222833", label=f"Prediction {probability:.3f}")
        axis.invert_yaxis()
        axis.set(yticks=range(len(ordered)), yticklabels=[_label(field) for field in ordered],
                 xlabel="Screening-label probability", title=f"Held-out case SHAP waterfall · {_label(key)}")
        axis.margins(x=0.19)
        axis.legend(loc="best", fontsize=8)
        waterfall = _save(plot, figure, output_dir, f"shap_waterfall_{key}.png")
        figures[key] = {"beeswarm": beeswarm, "violin": violin, "waterfall": waterfall,
                        "heldout_rows_explained": len(records),
                        "mean_absolute_effect": dict(zip(fields, np.mean(np.abs(values), axis=0).tolist()))}
    return figures
