"""Extract the prenatal, month-three and month-six screens from Bachpan V4.0."""
from __future__ import annotations

import argparse
from hashlib import md5, sha256
import json
from pathlib import Path

import pandas as pd


SOURCE_MD5 = "b9a93a11e889f8996d68baa7d44579ec"
SOURCE = {
    "doi": "10.7910/DVN/IJE2PC",
    "url": "https://doi.org/10.7910/DVN/IJE2PC",
    "download_url": "https://dataverse.harvard.edu/api/access/datafile/14364014",
    "codebook_url": "https://dataverse.harvard.edu/file.xhtml?fileId=14364013",
    "version": "4.0",
    "license": "CC0 1.0",
}
# Dataverse variable numbers differ from standard PHQ-9 symptom order.
PHQ_ITEMS = ("phq6", "phq7", "phq3", "phq1", "phq2", "phq8", "phq5", "phq4", "phq9")
MONTH3_ITEMS = tuple(f"phq9_3m_item_{i}" for i in range(1, 10))
VISITS = {0: "baseline", 1: "3m", 2: "6m"}
CONTEXT = {
    "momAge0": "age_years",
    "wifeEducYr0": "education_years",
    "livCh": "children_count",
    "totalPeople0": "household_size",
}


def prepare(raw_path: Path, output_path: Path, audit_path: Path):
    raw = raw_path.read_bytes()
    if md5(raw, usedforsecurity=False).hexdigest() != SOURCE_MD5:
        raise ValueError("Input does not match the published Bachpan V4.0 TSV checksum")
    columns = ["id", "timepoint", "clusterCode", "arm", "missing", "phqTotal", *CONTEXT, *PHQ_ITEMS]
    data = pd.read_csv(raw_path, sep="\t", usecols=columns, dtype={"id": str, "clusterCode": str})
    data = data.loc[data.timepoint.isin(VISITS)].copy()
    if data[["id", "clusterCode", "arm"]].isna().any().any() or data.duplicated(["id", "timepoint"]).any():
        raise ValueError("Missing identifiers or duplicate Bachpan visits")
    if data.groupby("id")[["clusterCode", "arm"]].nunique().gt(1).any().any():
        raise ValueError("Bachpan participant identifiers disagree across visits")
    items = data[list(PHQ_ITEMS)]
    if (~items.isin(range(4)) & items.notna()).any().any():
        raise ValueError("Invalid PHQ-9 item value")
    data["total"] = items.sum(axis=1, min_count=9)
    if not data.total.fillna(-1).eq(data.phqTotal.fillna(-1)).all():
        raise ValueError("Recalculated PHQ-9 total differs from study total")
    if (data.total.notna() & data.missing.ne(0)).any():
        raise ValueError("A complete screen was flagged as a missing visit")

    visits = {label: data.loc[data.timepoint.eq(code)].set_index("id") for code, label in VISITS.items()}
    baseline = visits["baseline"]
    prepared = baseline[["clusterCode", "arm", *CONTEXT]].rename(
        columns={"clusterCode": "cluster_id", **CONTEXT},
    )
    prepared.index.name = "participant_id"
    prepared["arm"] = prepared.arm.map({0: "usual_care", 1: "intervention"})
    if prepared.arm.isna().any():
        raise ValueError("An unexpected Bachpan study assignment was found")
    household_zero = prepared.household_size.eq(0)
    prepared.loc[household_zero, "household_size"] = pd.NA
    for label, visit in visits.items():
        if set(visit.index) != set(prepared.index):
            raise ValueError("Unexpected participant roster across Bachpan visits")
        prepared[f"phq9_{label}"] = visit.total
    prepared[list(MONTH3_ITEMS)] = visits["3m"][list(PHQ_ITEMS)].set_axis(MONTH3_ITEMS, axis=1)
    output_path.parent.mkdir(parents=True, exist_ok=True)
    prepared.sort_index().to_csv(output_path)

    audit = {
        "source": {**SOURCE, "raw_md5": SOURCE_MD5, "raw_sha256": sha256(raw).hexdigest()},
        "prepared_sha256": sha256(output_path.read_bytes()).hexdigest(),
        "n_participants": len(prepared),
        "visit_codes": VISITS,
        "complete_phq9_screens": {label: int(visit.total.notna().sum()) for label, visit in visits.items()},
        "complete_3m_and_6m_pairs": int(prepared[["phq9_3m", "phq9_6m"]].notna().all(axis=1).sum()),
        "item_source_order": list(PHQ_ITEMS),
        "phq9_total_disagreements": 0,
        "household_size_zero_as_missing": int(household_zero.sum()),
    }
    audit_path.parent.mkdir(parents=True, exist_ok=True)
    audit_path.write_text(json.dumps(audit, indent=2) + "\n", encoding="utf-8")
    return audit


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--audit", required=True, type=Path)
    args = parser.parse_args()
    result = prepare(args.source, args.output, args.audit)
    print(json.dumps({key: result[key] for key in ("n_participants", "complete_phq9_screens", "complete_3m_and_6m_pairs")}))
