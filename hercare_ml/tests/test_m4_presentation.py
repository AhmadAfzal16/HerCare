import json

import pandas as pd

from training.m4_presentation import FIELD_NAMES, run


def test_presentation_exports_independent_fictional_follow_ups(tmp_path):
    artifact = run(tmp_path)
    features = pd.read_csv(tmp_path / "synthetic_features.csv")
    outcomes = pd.read_csv(tmp_path / "synthetic_outcomes.csv")
    packaged = json.loads((tmp_path / "m4_presentation_model.json").read_text(encoding="utf-8"))

    assert artifact == packaged
    assert packaged["presentation_only"] and not packaged["deployment_eligible"]
    assert not packaged["clinical_validation"]
    assert [feature["key"] for feature in packaged["features"]] == FIELD_NAMES
    assert {"future_epds", "target", "followup_date"}.isdisjoint(features.columns)
    assert features["participant_id"].is_unique
    assert features["participant_id"].equals(outcomes["participant_id"])
    assert features["split"].equals(outcomes["split"])
    assert features["index_date"].equals(outcomes["index_date"])
    assert features["input_window_end"].equals(features["index_date"])
    assert features["epds_latest"].lt(packaged["epds_cutoff"]).all()
    assert outcomes["target"].eq(outcomes["future_epds"].ge(packaged["epds_cutoff"])).all()
    days_until_followup = pd.to_datetime(outcomes["followup_date"]) - pd.to_datetime(features["index_date"])
    assert days_until_followup.dt.days.eq(packaged["horizon_days"]).all()
    assert features["text_analyzed_days"].isna().equals(features["text_distress_days"].isna())
    text = features[["text_analyzed_days", "text_distress_days"]].dropna()
    assert len(text) < len(features)
    assert text["text_analyzed_days"].between(0, 14).all()
    assert text["text_distress_days"].between(0, text["text_analyzed_days"]).all()

    _, changed, repeated = packaged["examples"]
    changed_keys = {key for key in FIELD_NAMES if changed["inputs"][key] != repeated["inputs"][key]}
    assert changed_keys == {"text_distress_days"}
    assert repeated["probability"] > changed["probability"]
