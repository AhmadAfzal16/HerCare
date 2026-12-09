"""Small tabular classifiers for the PERI_DEP screening experiment."""

from __future__ import annotations

import numpy as np
import torch
from torch import nn
from torch.nn import functional as F


NEURAL_MODELS = ("mlp", "neural_additive", "tabular_resnet", "tabnet_style", "ft_transformer")


class AdditiveFeatures(nn.Module):
    def __init__(self, features, width):
        super().__init__()
        self.input_weight = nn.Parameter(torch.randn(features, width) * 0.2)
        self.input_bias = nn.Parameter(torch.zeros(features, width))
        self.output_weight = nn.Parameter(torch.randn(features, width) * 0.2)

    def forward(self, x):
        hidden = F.gelu(x.unsqueeze(-1) * self.input_weight + self.input_bias)
        return (hidden * self.output_weight).sum(-1)


class ResidualBlock(nn.Module):
    def __init__(self, width):
        super().__init__()
        self.branch = nn.Sequential(nn.LayerNorm(width), nn.Linear(width, width * 2),
                                    nn.GELU(), nn.Dropout(0.10), nn.Linear(width * 2, width))

    def forward(self, x):
        return x + self.branch(x)


def sparsemax(logits):
    sorted_logits = torch.sort(logits, descending=True, dim=-1).values
    ranks = torch.arange(1, logits.size(-1) + 1, device=logits.device, dtype=logits.dtype)
    sums = sorted_logits.cumsum(-1)
    support = (1 + ranks * sorted_logits > sums).sum(-1, keepdim=True).clamp_min(1)
    boundary = (sums.gather(-1, support - 1) - 1) / support
    return (logits - boundary).clamp_min(0)


class SparseSteps(nn.Module):
    """A lightweight TabNet-style encoder with sequential sparse feature masks."""

    def __init__(self, features, width):
        super().__init__()
        self.first = nn.Linear(features, features)
        self.shared = nn.Sequential(nn.Linear(features, width * 2), nn.GLU())
        self.next_mask = nn.Linear(width, features)
        self.decisions = nn.ModuleList(nn.Linear(width, width) for _ in range(2))

    def forward(self, x):
        first_mask = sparsemax(self.first(x))
        first = self.shared(x * first_mask)
        second_mask = sparsemax(self.next_mask(first) * (1.5 - first_mask))
        second = self.shared(x * second_mask)
        return F.relu(self.decisions[0](first)) + F.relu(self.decisions[1](second))


class FeatureTransformer(nn.Module):
    def __init__(self, features, width):
        super().__init__()
        self.weights = nn.Parameter(torch.randn(features, width) * 0.1)
        self.biases = nn.Parameter(torch.randn(features, width) * 0.1)
        self.cls = nn.Parameter(torch.randn(1, 1, width) * 0.1)
        self.attention = nn.TransformerEncoderLayer(
            d_model=width, nhead=4, dim_feedforward=width * 2,
            dropout=0.10, batch_first=True, norm_first=True, activation="gelu",
        )

    def forward(self, x):
        tokens = x.unsqueeze(-1) * self.weights + self.biases
        tokens = torch.cat((self.cls.expand(x.size(0), -1, -1), tokens), dim=1)
        # This single encoder layer ultimately reads only the CLS output.
        # Keep all input tokens as keys/values and skip the other queries.
        layer = self.attention
        normalized = layer.norm1(tokens)
        attention, _ = layer.self_attn(
            normalized[:, :1], normalized, normalized, need_weights=False,
        )
        cls = tokens[:, :1] + layer.dropout1(attention)
        hidden = layer.linear1(layer.norm2(cls))
        mlp = layer.linear2(layer.dropout(layer.activation(hidden)))
        return (cls + layer.dropout2(mlp))[:, 0]


class Classifier(nn.Module):
    def __init__(self, architecture, features, width):
        super().__init__()
        match architecture:
            case "mlp":
                self.encoder = nn.Sequential(nn.Linear(features, width), nn.GELU(), nn.Dropout(0.10),
                                             nn.Linear(width, width), nn.GELU())
            case "neural_additive":
                self.encoder = AdditiveFeatures(features, width)
            case "tabular_resnet":
                self.encoder = nn.Sequential(nn.Linear(features, width), ResidualBlock(width),
                                             ResidualBlock(width), nn.LayerNorm(width))
            case "tabnet_style":
                self.encoder = SparseSteps(features, width)
            case "ft_transformer":
                self.encoder = FeatureTransformer(features, width)
            case _:
                raise ValueError(f"Unknown architecture: {architecture}")
        self.head = nn.Linear(features if architecture == "neural_additive" else width, 1)

    def forward(self, x):
        return self.head(self.encoder(x)).squeeze(-1)

    def decision_function(self, x):
        self.eval()
        with torch.no_grad():
            return self(torch.as_tensor(x, dtype=torch.float32)).numpy().astype(float)


def fit_classifier(architecture, x, y, *, width, epochs, seed, weighted):
    torch.manual_seed(seed)
    model = Classifier(architecture, x.shape[1], width)
    optimizer = torch.optim.AdamW(model.parameters(), lr=0.003, weight_decay=0.01)
    x = torch.as_tensor(x, dtype=torch.float32)
    labels = torch.as_tensor(np.asarray(y), dtype=torch.float32)
    weights = None
    if weighted:
        counts = torch.bincount(labels.long(), minlength=2)
        weights = len(labels) / (2.0 * counts[labels.long()])
    for _ in range(epochs):
        for batch in torch.randperm(len(labels)).split(512):
            per_row = F.binary_cross_entropy_with_logits(model(x[batch]), labels[batch], reduction="none")
            loss = per_row.mean() if weights is None else (per_row * weights[batch]).mean()
            optimizer.zero_grad(set_to_none=True)
            loss.backward()
            optimizer.step()
    return model
