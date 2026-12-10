"""Generate a fully fictional, dated cohort for the 14-day M4 experiment."""
from __future__ import annotations

import argparse
from datetime import date, timedelta
import json
from pathlib import Path

import numpy as np
import pandas as pd

from training.synthetic_m4 import DATA_KIND, HORIZON_DAYS, SCREEN_CUTOFF, _bounded, _profile


PARTITIONS = {"fit": 6000, "tune": 1500, "test": 1500, "shifted": 1000}
KEY_COLUMNS = ["participant_id", "index_date", "split"]
GOVERNANCE_COLUMNS = [
    "data_kind", "input_window_start", "input_window_end", "text_opt_in", "phone_opt_in",
    "usage_access", "notification_access", "safety_priority", "epds_self_harm_flag", "phq9_self_harm_flag",
]
OUTCOME_COLUMNS = ["followup_date", "future_epds", "future_screen_positive_at_13"]
CATEGORICAL_COLUMNS = [
    "education_level", "household_type", "income_range", "primary_support", "mother_in_law_relationship",
    "delivery_method", "baby_gender", "epds_latest_language", "epds_previous_language",
    "phq9_latest_language", "phq9_previous_language", "epds_latest_version", "epds_previous_version",
    "phq9_latest_version", "phq9_previous_version", "epds_latest_scoring_version",
    "epds_previous_scoring_version", "phq9_latest_scoring_version", "phq9_previous_scoring_version",
]
EDUCATION_LEVELS = {
    "none": ("Uneducated",),
    "primary": ("Primary", "Middle"),
    "secondary": ("Matric", "Intermediate"),
    "higher": ("Graduation", "Masters"),
}
INCOME_RANGES = (
    "Under PKR 26,000",
    "PKR 26,000 – 50,000",
    "PKR 51,000 – 75,000",
    "PKR 76,000 – 100,000",
    "Above PKR 100,000",
)
SOURCES = [
    {
        "name": "PocketPPD",
        "url": "https://arxiv.org/html/2607.17185v1",
        "inspiration": "Frequent mood and sleep reports, awakenings, and aggregated phone behavior.",
    },
    {
        "name": "DAWN-P proof of concept",
        "url": "https://doi.org/10.1186/s12884-022-04756-2",
        "inspiration": "Repeated digital screening and variable participation across days.",
    },
]


def profile_features(rng, participant_number):
    profile = _profile(rng, "synthetic")
    education = EDUCATION_LEVELS[profile["education"]]
    support = profile["main_supporter"]
    fields = {
        "age": profile["age"],
        "months_since_birth": round(profile["postpartum_month_at_enrollment"], 2),
        "education_level": education[participant_number % len(education)],
        "household_type": profile["household_type"],
        "income_range": INCOME_RANGES[profile["monthly_income_band"] - 1],
        "primary_support": "husband" if support == "partner" else support,
        "mother_in_law_relationship": profile["mother_in_law_relationship"],
        "basic_needs_affordable": profile["basic_needs_affordable"],
        "delivery_method": profile["delivery_method"],
        "baby_gender": profile["baby_sex"],
        "parity": profile["previous_deliveries"],
        "number_of_children": profile["living_children"],
        "has_preeclampsia": profile["preeclampsia"],
        "has_postpartum_hemorrhage": profile["postpartum_hemorrhage"],
        "has_preterm_birth": profile["preterm_birth"],
        "has_gestational_diabetes": profile["gestational_diabetes"],
        "risk_context_age_days": int(rng.integers(0, 50)),
    }
    always = {"age", "months_since_birth"}
    observed = {name: value if name in always or rng.random() > 0.11 else None for name, value in fields.items()}
    return observed, profile


def screening_features(rng, state, trend, instrument, cap, cadence, required, language, *, at_index=False):
    observed = required or rng.random() < 0.86
    latest_age = None
    if observed:
        latest_age = 0 if at_index else int(rng.integers(0, cadence + 3))
    prior_age = latest_age + int(rng.integers(cadence - 4, cadence + 5)) if observed and rng.random() < 0.88 else None
    latest = _bounded(state + rng.normal(0, 1.45), cap) if observed else None
    prior = _bounded(state - trend * ((prior_age - latest_age) / 7) + rng.normal(0, 1.65), cap) if prior_age is not None else None
    latest_version = "sim-v1" if rng.random() < 0.9 else "sim-v2"
    prior_version = latest_version if rng.random() < 0.96 else "sim-v1" if latest_version == "sim-v2" else "sim-v2"
    latest_scoring = "sim-a"
    prior_scoring = "sim-a" if rng.random() < 0.97 else "sim-b"
    prior_language = language if rng.random() < 0.94 else "ur" if language == "en" else "en"
    fresh = observed and latest_age <= cadence
    comparable = (
        fresh and prior_age is not None and abs(prior_age - latest_age - cadence) <= 3
        and (language, latest_version, latest_scoring) == (prior_language, prior_version, prior_scoring)
    )
    third_age = prior_age + int(rng.integers(cadence - 3, cadence + 4)) if comparable and rng.random() < .77 else None
    third = _bounded(state - trend * ((third_age - latest_age) / 7) + rng.normal(0, 1.65), cap) if third_age is not None else None
    fields = {
        "latest": latest,
        "previous": prior,
        "third": third,
        "change": latest - prior if comparable else None,
        "latest_age_days": latest_age,
        "previous_age_days": prior_age,
        "third_age_days": third_age,
        "latest_language": language if observed else None,
        "previous_language": prior_language if prior_age is not None else None,
        "latest_version": latest_version if observed else None,
        "previous_version": prior_version if prior_age is not None else None,
        "latest_scoring_version": latest_scoring if observed else None,
        "previous_scoring_version": prior_scoring if prior_age is not None else None,
        "fresh": int(fresh),
        "comparable": int(comparable),
        "persistent_rise": int(latest > prior > third) if third is not None else None,
    }
    return {f"{instrument}_{name}": value for name, value in fields.items()}


def mean_observed(values, observed):
    return round(float(np.mean(values[observed])), 3) if observed.any() else None


def window_features(rng, days, phone_days, strain, name, *, phone_usage, notification_access, text_opt_in):
    mood_days = rng.random(14) < rng.uniform(0.28, 0.96)
    energy_days = mood_days & (rng.random(14) < 0.81)
    support_days = mood_days & (rng.random(14) < 0.79)
    sleep_days = rng.random(14) < rng.uniform(0.25, 0.94)
    sleep_mood_days = mood_days & (rng.random(14) < 0.6)
    support, sleep_strain, personal_distress = strain

    def ratings(mean, noise):
        return np.clip(np.rint(mean + rng.normal(0, noise, 14)), 1, 5)

    mood = ratings(4.1 - .14 * days, .88)
    energy = ratings(4.4 - .16 * days - .2 * sleep_strain, .82)
    support_rating = ratings(4.0 - .09 * days - .42 * support, .8)
    sleep_quality = ratings(4.55 - .14 * days - .36 * sleep_strain, .82)
    sleep_minutes = np.clip(np.rint(465 - 5.8 * days - 27 * sleep_strain + rng.normal(0, 56, 14)), 70, 850)
    awakenings = np.clip(np.rint(1.1 + .14 * days + .42 * sleep_strain + rng.normal(0, 1.1, 14)), 0, 16)
    awake = np.clip(np.rint(14 + 3.3 * days + 10 * sleep_strain + rng.normal(0, 21, 14)), 0, 270)
    # Distances from a habitual bedtime/wake time, rather than exact clock times.
    bedtime = np.abs(rng.normal(0, np.clip(26 + 2.5 * days + 11 * sleep_strain, 6, 110), 14))
    wake_time = np.abs(rng.normal(0, np.clip(32 + 2.1 * days + 12 * sleep_strain, 7, 110), 14))
    rating_days = sleep_days | sleep_mood_days
    observations = {
        "mood": (mood, mood_days),
        "energy": (energy, energy_days),
        "social_support": (support_rating, support_days),
        "sleep_quality": (sleep_quality, rating_days),
        "sleep_minutes": (sleep_minutes, sleep_days),
        "sleep_awakenings": (awakenings, sleep_days),
        "sleep_awake_minutes": (awake, sleep_days),
        "bedtime_variation_minutes": (bedtime, sleep_days),
        "wake_time_variation_minutes": (wake_time, sleep_days),
    }
    mood_sleep = {}
    for field, (values, coverage) in observations.items():
        mood_sleep[f"{field}_{name}"] = mean_observed(values, coverage)
        mood_sleep[f"{field}_days_{name}"] = int(coverage.sum())

    journal = (rng.random(14) < rng.uniform(0.15, 0.65)) if text_opt_in else np.zeros(14, bool)
    chat = (rng.random(14) < rng.uniform(0.12, 0.62)) if text_opt_in else np.zeros(14, bool)
    distress = (rng.random(14) < np.clip(.055 + .027 * days + .04 * personal_distress, .01, .85))
    text = {
        f"journal_signal_days_{name}": int(journal.sum()) if text_opt_in else None,
        f"humraaz_signal_days_{name}": int(chat.sum()) if text_opt_in else None,
        f"text_analyzed_days_{name}": int((journal | chat).sum()) if text_opt_in else None,
        f"text_distress_days_{name}": int(((journal | chat) & distress).sum()) if text_opt_in else None,
    }

    usage_days = rng.random(14) < 0.82 if phone_usage else np.zeros(14, bool)
    notification_days = rng.random(14) < 0.78 if notification_access else np.zeros(14, bool)
    screen = np.clip(np.rint(185 + 6.8 * phone_days + rng.normal(0, 60, 14)), 0, 750)
    social = np.minimum(screen, np.clip(np.rint(.29 * screen + 1.5 * phone_days + rng.normal(0, 25, 14)), 0, 350))
    late = np.minimum(screen, np.clip(np.rint(12 + 2.8 * phone_days + rng.normal(0, 21, 14)), 0, 170))
    switches = np.clip(np.rint(43 + 2.2 * phone_days + rng.normal(0, 24, 14)), 0, 310)
    phone = {
        f"phone_usage_days_{name}": int(usage_days.sum()) if phone_usage else None,
        f"phone_screen_minutes_{name}": mean_observed(screen, usage_days),
        f"phone_social_minutes_{name}": mean_observed(social, usage_days),
        f"phone_late_night_minutes_{name}": mean_observed(late, usage_days),
        f"phone_app_switches_{name}": mean_observed(switches, usage_days),
        f"notification_days_{name}": int(notification_days.sum()) if notification_access else None,
    }
    messages = rng.poisson(np.clip(11 + .18 * phone_days, 2, 22))[notification_days]
    observed_state = phone_days[notification_days]
    total = int(messages.sum())
    phone[f"notifications_seen_{name}"] = total + int(rng.poisson(7 * len(messages))) if notification_access else None
    phone[f"notifications_analyzed_{name}"] = total if notification_access else None
    for label, base, weight in (("negative", .075, .008), ("distress", .03, .006), ("abuse", .018, .003)):
        n = int(rng.binomial(messages, np.clip(base + weight * observed_state, .001, .55)).sum())
        phone[f"notification_{label}_count_{name}"] = n if notification_access else None
        phone[f"notification_{label}_ratio_{name}"] = round(n / total, 4) if total >= 5 else None
    return mood_sleep, text, phone


def checkin_features(rng, pressures, name):
    completed = rng.random(2) < rng.uniform(0.5, 0.95)
    data = {f"context_checkins_{name}": int(completed.sum())}
    for label, pressure in zip(("financial_strain", "relationship_strain", "support_gap", "recovery_difficulty"), pressures, strict=True):
        observed = completed & (rng.random(2) < 0.89)
        ratings = np.clip(np.rint(pressure + rng.normal(0, .55, 2)), 0, 3)
        data[f"{label}_{name}"] = mean_observed(ratings, observed)
        data[f"{label}_answers_{name}"] = int(observed.sum())
    return data


def generate_cohort(seed, counts=PARTITIONS, *, epds_at_index=False):
    rows, outcomes = [], []
    feature_groups = {}
    spacing_days = 150 if epds_at_index else 120
    namespace = f"sim-m4-change-{seed}" if epds_at_index else "sim-m4"
    for group_index, (split, count) in enumerate(counts.items()):
        rng = np.random.default_rng(np.random.SeedSequence([seed, group_index]))
        shifted = split == "shifted"
        for number in range(count):
            participant = f"{namespace}-{split}-{number + 1:05d}"
            index = date(2025, 1, 15) + timedelta(days=group_index * spacing_days + int(rng.integers(0, 90)))
            keys = {"participant_id": participant, "index_date": index.isoformat(), "split": split}
            profile, latent_profile = profile_features(rng, number)
            state = rng.normal(8.2 if shifted else 7.8, 4.5)
            trend = rng.normal(.25, 1.45)
            sleep_strain, personal_distress, family_pressure = rng.normal(0, 1, 3)
            financial = rng.normal(.65 + .7 * (1 - latent_profile["basic_needs_affordable"]), .57)
            relationship = rng.normal(.65 + .34 * family_pressure, .58)
            recovery = rng.normal(.75 + .055 * state + .25 * (latent_profile["delivery_method"] == "cesarean"), .58)
            pressures = [financial, relationship, .8 + .34 * family_pressure, recovery]
            language = "ur" if rng.random() < .72 else "en"
            screening = {
                **screening_features(rng, state, trend, "epds", 30, 7, True, language, at_index=epds_at_index),
                **screening_features(rng, .88 * state, .9 * trend, "phq9", 27, 14, False, language),
            }
            text_opt_in = rng.random() < (.49 if shifted else .67)
            phone_opt_in = rng.random() < (.45 if shifted else .66)
            usage_access = phone_opt_in and rng.random() < .76
            notification_access = phone_opt_in and rng.random() < .59
            epds_harm = screening["epds_latest"] > 0 and rng.random() < np.clip(.009 + max(state, 0) * .003, .005, .20)
            phq_harm = bool(screening["phq9_latest"]) and rng.random() < np.clip(.008 + max(state, 0) * .0025, .005, .20)
            controls = {
                "data_kind": DATA_KIND,
                "input_window_start": (index - timedelta(days=28)).isoformat(),
                "input_window_end": index.isoformat(),
                "text_opt_in": int(text_opt_in),
                "phone_opt_in": int(phone_opt_in),
                "usage_access": int(usage_access),
                "notification_access": int(notification_access),
                "safety_priority": int(epds_harm or phq_harm or rng.random() < .008),
                "epds_self_harm_flag": int(epds_harm),
                "phq9_self_harm_flag": int(phq_harm) if screening["phq9_latest"] is not None else None,
            }
            grouped = {"profile": profile, "screenings": screening, "mood_sleep_support": {}, "weekly_context": {}, "text": {}, "phone": {}}
            for label, offset in (("current", 0), ("prior", -14)):
                daily_state = state + trend * (np.arange(-14, 1) + offset) / 7 + rng.normal(0, 1.1, 15)
                mood_sleep, text, phone = window_features(
                    rng, daily_state[1:], daily_state[:-1], (family_pressure, sleep_strain, personal_distress), label,
                    phone_usage=usage_access, notification_access=notification_access, text_opt_in=text_opt_in,
                )
                grouped["mood_sleep_support"].update(mood_sleep)
                grouped["weekly_context"].update(checkin_features(rng, pressures, label))
                grouped["text"].update(text)
                grouped["phone"].update(phone)
            feature_groups = {key: list(value) for key, value in grouped.items()}
            rows.append({**keys, **controls, **{k: v for group in grouped.values() for k, v in group.items()}})
            signal = .43 if shifted else 1
            future_state = 8 + .77 * (state - 8) + signal * (
                .96 * trend + .72 * sleep_strain + .59 * personal_distress
                + .17 * max(financial, 0) + .36 * family_pressure
            )
            future = _bounded(future_state + rng.normal(0, 4.8 if shifted else 3.35))
            outcomes.append({
                **keys, "data_kind": DATA_KIND,
                "followup_date": (index + timedelta(days=HORIZON_DAYS)).isoformat(),
                "future_epds": future,
                "future_screen_positive_at_13": int(future >= SCREEN_CUTOFF),
            })
    return pd.DataFrame(rows), pd.DataFrame(outcomes), feature_groups


def run(output_dir, seed=42):
    inputs, outcomes, groups = generate_cohort(seed)
    predictors = [column for fields in groups.values() for column in fields]
    if len(inputs) != 10000 or not inputs.participant_id.is_unique or inputs.duplicated(subset=predictors).any():
        raise ValueError("Expected 10,000 unique fictional participants and feature vectors")
    if not inputs[KEY_COLUMNS].equals(outcomes[KEY_COLUMNS]):
        raise ValueError("Fictional predictors and outcomes do not align")
    if not (pd.to_datetime(outcomes.followup_date) - pd.to_datetime(inputs.index_date)).dt.days.eq(HORIZON_DAYS).all():
        raise ValueError("The fictional follow-up must be exactly 14 days later")
    for label in ("current", "prior"):
        for consent, prefix in (("text_opt_in", "text"), ("usage_access", "phone"), ("notification_access", "notification")):
            columns = [col for col in predictors if col.startswith(prefix + "_") and col.endswith(f"_{label}")]
            if not inputs.loc[inputs[consent].eq(0), columns].isna().all().all():
                raise ValueError(f"Signals were present without synthetic {consent}")
        if inputs[f"text_distress_days_{label}"].gt(inputs[f"text_analyzed_days_{label}"]).any():
            raise ValueError("Flagged days cannot exceed days from eligible text sources")
    output = Path(output_dir)
    output.mkdir(parents=True, exist_ok=True)
    inputs.to_csv(output / "synthetic_inputs.csv", index=False, lineterminator="\n")
    outcomes.to_csv(output / "synthetic_outcomes.csv", index=False, lineterminator="\n")
    schema = {
        "schema_version": 1,
        "data_kind": DATA_KIND,
        "generator_version": "m4-cohort-v1",
        "seed": seed,
        "horizon_days": HORIZON_DAYS,
        "epds_cutoff": SCREEN_CUTOFF,
        "partitions": PARTITIONS,
        "key_columns": KEY_COLUMNS,
        "governance_columns": GOVERNANCE_COLUMNS,
        "predictor_columns": predictors,
        "categorical_columns": CATEGORICAL_COLUMNS,
        "numeric_columns": [column for column in predictors if column not in CATEGORICAL_COLUMNS],
        "features_by_group": groups,
        "outcome_columns": OUTCOME_COLUMNS,
        "n_distinct_predictor_rows": len(inputs),
        "missingness": {column: int(inputs[column].isna().sum()) for column in predictors},
        "sources": SOURCES,
        "data_description": (
            "One fictional participant-index per row. Current and prior signals summarize successive "
            "14-day windows. Phone windows end on the day before index. Follow-up labels are synthetic. "
            "PocketPPD and DAWN-P supplied design inspiration only."
        ),
        "safety_context": "Safety and consent flags are recorded for audit and excluded from learned predictors.",
    }
    (output / "schema.json").write_text(json.dumps(schema, indent=2) + "\n", encoding="utf-8")
    return schema


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-dir", type=Path, required=True)
    parser.add_argument("--seed", type=int, default=42)
    args = parser.parse_args()
    result = run(args.output_dir, args.seed)
    print(f"{result['n_distinct_predictor_rows']} distinct rows, {len(result['predictor_columns'])} predictor columns.")
