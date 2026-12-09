"""Check whether Bachpan can support a 21–45 day postpartum PHQ-9 forecast."""
from __future__ import annotations

import argparse
from hashlib import md5
from io import BytesIO
import json
from pathlib import Path

import pandas as pd

from training.bachpan_prepare import SOURCE, SOURCE_MD5, VISITS


WINDOW_DAYS = (21, 45)
PHQ_CUTOFF = 10


def audit_one_month(raw_path: Path) -> dict:
    """Return aggregate timing and outcome counts from the verified public release."""
    raw = raw_path.read_bytes()
    checksum = md5(raw, usedforsecurity=False).hexdigest()
    if checksum != SOURCE_MD5:
        raise ValueError("Input does not match the published Bachpan V4.0 TSV checksum")

    columns = ["id", "timepoint", "phqTotal", "daysFromBaseline", "doi", "childAgeMnths"]
    data = pd.read_csv(BytesIO(raw), sep="\t", usecols=columns, dtype={"id": str})
    data = data.loc[data.timepoint.map(VISITS).isin(("3m", "6m"))].copy()
    data["interview_date"] = pd.to_datetime(data.doi, format="%Y-%m-%d", errors="raise")
    paired = data.pivot(index="id", columns="timepoint")
    scores = paired["phqTotal"]
    complete = scores[1].notna() & scores[2].notna()
    calendar_gap = (paired["interview_date"][2] - paired["interview_date"][1]).dt.days
    recorded_gap = paired["daysFromBaseline"][2] - paired["daysFromBaseline"][1]
    if not calendar_gap[complete].eq(recorded_gap[complete]).all() or not calendar_gap[complete].gt(0).all():
        raise ValueError("The Bachpan follow-up interval is missing or disagrees with the interview dates")

    below_cutoff = complete & scores[1].lt(PHQ_CUTOFF)
    within_window = calendar_gap.between(*WINDOW_DAYS)
    eligible = below_cutoff & within_window
    later_positive = scores[2].ge(PHQ_CUTOFF)
    one_month_old = scores[1].notna() & paired["childAgeMnths"][1].eq(1)
    pairs = int(eligible.sum())
    outcome_positive = int((eligible & later_positive).sum())

    return {
        "status": "insufficient_data",
        "title": "One-month forecast feasibility",
        "message": (
            f"{pairs} mothers who scored below {PHQ_CUTOFF} at the nominal three-month visit "
            f"had a repeat PHQ-9 within {WINDOW_DAYS[0]}–{WINDOW_DAYS[1]} days. "
            f"{outcome_positive} screened positive at follow-up. The sample cannot support "
            "a reliable one-month sensitivity and specificity benchmark."
        ),
        "source_url": SOURCE["url"],
        "study_design_url": "https://www.bachpanstudy.com/study-design",
        "window_days": list(WINDOW_DAYS),
        "pairs": pairs,
        "outcome_positive": outcome_positive,
        "candidate_pairs": int(below_cutoff.sum()),
        "median_gap_days": int(calendar_gap[below_cutoff].median()),
        "all_paired_screens": int(complete.sum()),
        "pairs_in_window_before_index_filter": int((complete & within_window).sum()),
        "whole_month_index": {
            "screened": int(one_month_old.sum()),
            "repeat_within_window": int((one_month_old & complete & within_window).sum()),
            "note": "This release has no scheduled one-month postpartum PHQ-9 visit.",
        },
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", required=True, type=Path)
    args = parser.parse_args()
    print(json.dumps(audit_one_month(args.source), ensure_ascii=False, indent=2))
