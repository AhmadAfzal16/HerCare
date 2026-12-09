"""Audit PERI_DEP oversampling and transfer an unlabeled symptom representation."""
from __future__ import annotations

from hashlib import md5, sha256

import pandas as pd
from sklearn.decomposition import PCA

from training.bachpan_prepare import MONTH3_ITEMS
from training.peri_dep_audit import PHQ_ITEMS, PHQ_TOTAL


SOURCE_URL = "https://zenodo.org/records/11403247"
OVERSAMPLED_MD5 = "9c990f86b3f4f72b3928c380ec9c4c6d"
ORIGINAL_MD5 = "faa6365185f0aaaa88f4a8ba74f11c95"
AFFORDABILITY = "Sufficient Money for Basic Needs"
COMPONENTS = ("peri_dep_pc1", "peri_dep_pc2", "peri_dep_pc3")
NUMERIC_FIELDS = (
    "Age", "Gestational Age", "Number of sons", "Number of daughters",
    "Total Number of Children", "Gravida", PHQ_TOTAL, *PHQ_ITEMS,
)


def read_release(path, checksum):
    raw = path.read_bytes()
    if md5(raw, usedforsecurity=False).hexdigest() != checksum:
        raise ValueError(f"{path.name} differs from the published PERI_DEP release")
    data = pd.read_csv(path, dtype=str, encoding="utf-8-sig")
    data.columns = data.columns.str.strip()
    data = data.apply(lambda column: column.str.strip())
    for name in NUMERIC_FIELDS:
        # The oversampling export changes the formatting of some numeric values.
        # Numeric comparison treats the original 7 and the exported 7.0 alike.
        values = pd.to_numeric(data[name], errors="coerce")
        data[name] = values.astype("Float64")
    return data, sha256(raw).hexdigest()


def add_peri_dep_components(frame, oversampled_path, original_path):
    oversampled, source_sha = read_release(oversampled_path, OVERSAMPLED_MD5)
    original, _ = read_release(original_path, ORIGINAL_MD5)
    distinct = oversampled.drop_duplicates()
    comparison = sorted(set(oversampled.columns) - {AFFORDABILITY})
    reference = original[comparison].drop_duplicates()
    overlap = distinct[comparison].merge(reference, how="left", indicator=True, validate="many_to_one")
    n_matched = int(overlap["_merge"].eq("both").sum())
    if n_matched != len(distinct):
        raise ValueError("Unexpected unmatched records in the published oversampling export")

    source_items = list(PHQ_ITEMS)
    # The recoded affordability field and all labels are excluded from fitting.
    # Collapse duplicates again in case they differ only in that recoded field.
    source = distinct.drop_duplicates(subset=comparison)[source_items].dropna()
    if not source.isin(range(4)).all().all():
        raise ValueError("Unexpected PERI_DEP symptom code")
    target = frame[list(MONTH3_ITEMS)]
    if target.isna().any().any():
        raise ValueError("PERI_DEP representation requires nine observed Bachpan month-three items")
    projection = PCA(n_components=len(COMPONENTS), svd_solver="full").fit(source.to_numpy(dtype=float))
    projected = projection.transform(target.to_numpy(dtype=float))
    result = frame.assign(**dict(zip(COMPONENTS, projected.T, strict=True)))
    audit = {
        "source_url": SOURCE_URL,
        "source_md5": OVERSAMPLED_MD5,
        "source_sha256": source_sha,
        "n_source_rows": len(oversampled),
        "n_source_columns": len(oversampled.columns),
        "n_repeated_rows": len(oversampled) - len(distinct),
        "n_distinct_rows": len(distinct),
        "n_distinct_matched_to_original": n_matched,
        "n_reference_rows": len(original),
        "n_rows_used_for_pca": len(source),
        "oversampling_field": AFFORDABILITY,
        "method": "Three PCA components fit on nine source symptom items. Apply to Bachpan month-three items in canonical PHQ-9 order.",
        "excluded_from_pca": [AFFORDABILITY, PHQ_TOTAL, "Labelling"],
        "explained_variance_ratio": projection.explained_variance_ratio_.tolist(),
        "predictors": list(COMPONENTS),
    }
    return result, audit
