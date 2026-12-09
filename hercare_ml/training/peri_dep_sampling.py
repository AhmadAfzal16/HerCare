"""Fit fold-local preprocessing and resampling on real training rows."""

from __future__ import annotations

import math

import numpy as np
import pandas as pd
from sklearn.decomposition import PCA

from .curated_data import RESEARCH_FEATURES


NUMERIC = ("age", "number_of_children")
BOUNDS = ((15, 55), (0, 20))
MISSING = "__missing__"


class FoldFeatures:
    def __init__(self, frame):
        present = frame[list(NUMERIC)]
        self.medians = present.median().to_dict()
        self.scales = (present.quantile(0.75) - present.quantile(0.25)).replace(0, 1).to_dict()
        self.categories = {
            feature: sorted(frame[feature].dropna().unique().tolist()) + [MISSING]
            for feature in RESEARCH_FEATURES if feature not in NUMERIC
        }
        self.pca = PCA(n_components=1, svd_solver="full").fit(self.numeric(frame))

    def numeric(self, frame):
        return np.column_stack([(frame[key].fillna(self.medians[key]) - self.medians[key]) /
                                self.scales[key] for key in NUMERIC])

    def transform(self, frame, mode="mixed", pca=False):
        values = self.numeric(frame)
        numeric_missing = [frame[feature].isna().to_numpy(dtype=float) for feature in NUMERIC]
        if pca:
            columns = [self.pca.transform(values), *numeric_missing]
        else:
            columns = [values[:, 0], numeric_missing[0], values[:, 1], numeric_missing[1]]
        if mode == "mixed":
            for feature, levels in self.categories.items():
                observed = frame[feature].astype(object).where(frame[feature].isin(levels), MISSING)
                columns.extend(observed.eq(level).to_numpy(dtype=float) for level in levels)
        return np.column_stack(columns)

    def portable_features(self):
        return [
            {"key": feature, "kind": "numeric", "median": self.medians[feature],
             "scale": self.scales[feature], "missing_indicator": True}
            if feature in NUMERIC else
            {"key": feature, "kind": "categorical", "levels": self.categories[feature]}
            for feature in RESEARCH_FEATURES
        ]


def _mixed_table(frame, encoding, scaled):
    table = pd.DataFrame(index=frame.index)
    for position, (feature, (lower, upper)) in enumerate(zip(NUMERIC, BOUNDS)):
        values = frame[feature].fillna(encoding.medians[feature])
        table[feature] = ((values - lower) / (upper - lower) if scaled else
                          (values - encoding.medians[feature]) / encoding.scales[feature])
        table[f"{feature}_missing"] = frame[feature].isna().astype(str)
    categories = [f"{key}_missing" for key in NUMERIC]
    for feature, levels in encoding.categories.items():
        table[feature] = frame[feature].astype(object).where(frame[feature].isin(levels), MISSING).astype(str)
        categories.append(feature)
    return table, categories


def _decode(table, encoding, scaled):
    decoded = pd.DataFrame(index=table.index)
    for feature, (lower, upper) in zip(NUMERIC, BOUNDS):
        values = table[feature].astype(float)
        values = ((upper - lower) * values + lower if scaled else
                  values * encoding.scales[feature] + encoding.medians[feature])
        decoded[feature] = values.round().clip(lower=lower, upper=upper).mask(
            table.get(f"{feature}_missing", pd.Series("False", index=table.index)).eq("True"))
    for feature, levels in encoding.categories.items():
        if feature in table:
            decoding = {str(level): level for level in levels if level != MISSING}
            decoded[feature] = table[feature].map(decoding)
        else:
            decoded[feature] = np.nan
    return decoded[RESEARCH_FEATURES]


def _conditional_gan(table, categorical, target, minority, extra, seed, epochs, wasserstein):
    import torch
    from torch import nn
    from torch.nn import functional as F

    torch.manual_seed(seed)
    blocks = [sorted(table[key].unique().tolist()) for key in categorical]
    matrix = [table[list(NUMERIC)].to_numpy()]
    for key, levels in zip(categorical, blocks):
        matrix.append(np.equal(table[key].to_numpy()[:, None], np.asarray(levels)).astype(float))
    real = torch.tensor(np.column_stack(matrix), dtype=torch.float32)
    labels = F.one_hot(torch.tensor(target, dtype=torch.long), 2).float()
    size = real.size(1)
    noise_size = 12
    generator = nn.Sequential(nn.Linear(noise_size + 2, 48), nn.LeakyReLU(0.2), nn.Linear(48, 48),
                              nn.LeakyReLU(0.2), nn.Linear(48, size))
    critic = nn.Sequential(nn.Linear(size + 2, 48), nn.LeakyReLU(0.2), nn.Linear(48, 24),
                           nn.LeakyReLU(0.2), nn.Linear(24, 1))
    generator_opt = torch.optim.Adam(generator.parameters(), lr=0.001, betas=(0.5, 0.9))
    critic_opt = torch.optim.Adam(critic.parameters(), lr=0.001, betas=(0.5, 0.9))

    def generate(condition):
        raw = generator(torch.cat((torch.randn(len(condition), noise_size), condition), dim=1))
        parts = raw.split([len(NUMERIC), *(len(levels) for levels in blocks)], dim=1)
        return torch.cat((parts[0].sigmoid(), *(F.gumbel_softmax(block, tau=0.8, hard=True)
                                               for block in parts[1:])), dim=1)

    def discriminate(rows, condition):
        return critic(torch.cat((rows, condition), dim=1))

    for _ in range(epochs):
        for positions in torch.randperm(len(real)).split(256):
            observed, condition = real[positions], labels[positions]
            generated = generate(condition).detach()
            real_logits = discriminate(observed, condition)
            fake_logits = discriminate(generated, condition)
            if wasserstein:
                mix = torch.rand(len(observed), 1)
                interpolation = (observed * mix + generated * (1 - mix)).requires_grad_(True)
                gradients = torch.autograd.grad(discriminate(interpolation, condition).sum(), interpolation,
                                                create_graph=True)[0]
                penalty = (gradients.norm(dim=1) - 1).square().mean()
                discriminator_loss = fake_logits.mean() - real_logits.mean() + 10 * penalty
            else:
                discriminator_loss = F.softplus(-real_logits).mean() + F.softplus(fake_logits).mean()
            critic_opt.zero_grad(set_to_none=True)
            discriminator_loss.backward()
            critic_opt.step()
            fake_logits = discriminate(generate(condition), condition)
            generator_loss = -fake_logits.mean() if wasserstein else F.softplus(-fake_logits).mean()
            generator_opt.zero_grad(set_to_none=True)
            generator_loss.backward()
            generator_opt.step()
    with torch.no_grad():
        condition = torch.zeros(extra, 2)
        condition[:, minority] = 1
        synthetic = generate(condition).numpy()
    result = pd.DataFrame(synthetic[:, :len(NUMERIC)], columns=list(NUMERIC))
    offset = len(NUMERIC)
    for key, levels in zip(categorical, blocks):
        following = offset + len(levels)
        result[key] = np.asarray(levels)[synthetic[:, offset:following].argmax(axis=1)]
        offset = following
    return result


def _ctgan(table, categorical, target, minority, extra, seed, epochs, quick):
    from ctgan import CTGAN
    from joblib import parallel_config

    labeled = table.assign(__label=np.asarray(target).astype(str))
    width = 32 if quick else 64
    model = CTGAN(epochs=epochs, batch_size=256, pac=8, enable_gpu=False,
                  embedding_dim=24, generator_dim=(width, width), discriminator_dim=(width, width))
    model.set_random_state(seed)
    # Outer folds can already run in parallel. CTGAN's own n_jobs=-1
    # preprocessing would start a separate pool inside each fold.
    with parallel_config(backend="sequential"):
        model.fit(labeled, [*categorical, "__label"])
    draws = []
    outstanding = extra
    for _ in range(8):
        sampled = model.sample(max(256, math.ceil(outstanding * 1.75)),
                               condition_column="__label", condition_value=str(minority))
        keep = sampled[sampled["__label"].astype(str).eq(str(minority))].iloc[:outstanding]
        draws.append(keep)
        outstanding -= len(keep)
        if outstanding == 0:
            break
    if outstanding:
        raise RuntimeError(f"CTGAN generated {extra - outstanding}/{extra} requested minority rows.")
    return pd.concat(draws, ignore_index=True).drop(columns="__label")


def _quality(original, synthetic):
    original_rows = set(map(tuple, original.fillna(MISSING).to_numpy()))
    generated_rows = list(map(tuple, synthetic.fillna(MISSING).to_numpy()))
    duplicates = sum(row in original_rows for row in generated_rows)
    return {"generated_rows": len(generated_rows), "unique_generated_patterns": len(set(generated_rows)),
            "matches_real_training_pattern": int(duplicates)}


def sample_arm(arm, frame, target, encoding, seed, gan_epochs, quick):
    from imblearn.over_sampling import RandomOverSampler, SMOTE, SMOTENC, SVMSMOTE

    counts = np.bincount(target, minlength=2)
    minority = int(np.argmin(counts))
    extra = int(counts.max() - counts.min())
    if not extra or arm in ("none", "weighted", "numeric_unresampled"):
        return frame, target, {"generated_rows": 0}
    if arm == "random_over":
        positions, y = RandomOverSampler(random_state=seed).fit_resample(np.arange(len(frame))[:, None], target)
        synthetic = frame.iloc[positions[len(frame):, 0]]
    elif arm in ("smote", "svm_smote", "smote_nc"):
        table, categories = _mixed_table(frame, encoding, scaled=False)
        if arm == "smote_nc":
            sampler = SMOTENC(categorical_features=categories, random_state=seed)
        else:
            sampler = (SMOTE if arm == "smote" else SVMSMOTE)(random_state=seed)
            table = table[list(NUMERIC)]
        sampled, y = sampler.fit_resample(table, target)
        synthetic = _decode(sampled.iloc[len(frame):], encoding, scaled=False)
    else:
        table, categories = _mixed_table(frame, encoding, scaled=True)
        if arm == "ctgan":
            generated = _ctgan(table, categories, target, minority, extra, seed, gan_epochs, quick)
        elif arm in ("cgan", "conditional_wgan_gp"):
            generated = _conditional_gan(table, categories, target, minority, extra, seed,
                                         gan_epochs, wasserstein=(arm == "conditional_wgan_gp"))
        else:
            raise ValueError(f"Unknown sampling arm: {arm}")
        synthetic = _decode(generated, encoding, scaled=True)
        y = np.concatenate((target, np.full(len(synthetic), minority)))
    if len(y) != len(frame) + len(synthetic) or not np.all(y[len(frame):] == minority):
        raise RuntimeError(f"{arm} produced unexpected row counts or labels")
    quality = _quality(frame, synthetic)
    quality.update({"target_class": minority, "requested_rows": extra})
    return pd.concat([frame, synthetic], ignore_index=True), y, quality
