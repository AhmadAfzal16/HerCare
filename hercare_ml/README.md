# HerCare M4 model service

This directory contains the isolated Python inference service and reproducible
training code for M4. Raw datasets and experimental artifacts are ignored by
Git. The reviewed baseline artifact and its metadata are versioned so a clean
deployment is reproducible without downloading health data at image-build time.

The public PERI_DEP record is cross-sectional. Its `Labelling` field describes
the current PHQ-9-derived state and is not a future outcome. Consequently:

- The legacy `training.train --task baseline` reproduces the checked-in artifact;
  its feature meanings and row split have known limitations documented in the audit.
- Legacy `--task trajectory` is disabled, including direct calls, because its
  row-random path could bypass prospective provenance and horizon checks. Use
  `training.forecast_train` with verified dated follow-ups and participant groups.
- A future scope alone is not sufficient for automated ML escalation: the
  Node service also requires `validation_status=externally_validated_and_approved`.
  The present runtime labels all available artifacts `research_only`, so no
  probability-based automatic guardian alert is enabled. Independent screening
  safety-item and explicit danger-rule handling remain in place.

For new PERI_DEP experiments, use the curated extraction/training recipe:

```powershell
.venv\Scripts\python -m training.curated_train --input data\raw\peri_dep_dataset.csv --output-dir artifacts\experiments\new_run_name
```

This selects exact source fields, removes repeated full source records, validates
labels, isolates repeated selected-feature patterns across partitions, fits
imputation only on training data, and balances training class weights. It compares
six source measurements with the three measurements that directly match app
inputs. Output includes selected CSV, processed matrices, audits and calibrated
research artifacts. Existing results are never overwritten. These artifacts use
`research_pipeline` and are deliberately incompatible with the live inference
loader; do not promote them without validation and a reviewed feature contract.
See `../ML_CURATED_TRAINING_REPORT.md` for the actual results and missing recovery data.

## PERI_DEP practice benchmark

Run the 27-column audit and grouped comparison from this directory:

```powershell
python -m pip install -r requirements-peri-dep-research.txt
python -m training.peri_dep_audit
python -m training.peri_dep_workplan --input data/raw/peri_dep_dataset.csv --output-dir artifacts/experiments/peri_dep_workplan --quick
```

Use a new output directory on each run. The practice comparison uses three
outer folds and two inner folds. Omit `--quick` for five outer folds, three
inner folds and a larger training budget. Add `--jobs 5` to fit the five
independent outer folds in parallel on a machine with enough CPU and memory.
The benchmark compares a logistic reference
with five small tabular neural classifiers, weighting, SMOTE variants, and
three conditional generators. An untouched real-data partition within each
outer fold provides calibration at the original class balance.

`report.json` records held-out scores and points to the ROC and SHAP figures
beside it. It also contains the portable logistic reference for the offline
practice app. The source rows, held-out profiles, and synthetic rows are
excluded from the app bundle. The reference targets the current PHQ-9 screening
label. Forecasting needs real linked follow-ups. Transfer learning needs
independent, comparable donor cohorts.

Research source/feature extraction (does not replace the deployed model):

```powershell
.venv\Scripts\python -m scripts.download_research_data
.venv\Scripts\python -m training.research_features --source bangladesh_ppd_v3 --input data\raw\bangladesh_ppd_v3\PPD_dataset_v3.csv --output-dir data\processed\new_bangladesh_run
.venv\Scripts\python -m scripts.export_research_catalog --output-dir data\processed\new_evidence_run
```

`research/source_catalog.json` distinguishes public, restricted and unverified
participant data for the 25 reviewed references. Published aggregate estimates
are evidence, not patient rows. Source-specific adapters preserve field meanings,
keep labels separate, audit arithmetic/category inconsistencies and leave null
predictors for training-only preprocessing. Research output directories are
ignored and must be new; no previous export is overwritten. The PeerJ supplement
download currently fails file-type validation when its link returns HTML.

`training.longitudinal_features` supports de-identified, consented, dated HerCare
exports with real earlier observations and actual later outcomes. It rejects
declared synthetic inputs and private content, checks availability timestamps,
separately gates usage/notification measurements by permission, and calculates
calendar-based 1/7/14/30-day features. No prospective source export was obtained
in this task; this is tested extraction infrastructure, not a trained recovery
model. See `../RESEARCH_EXTRACTION_REPORT.md` for schemas, outputs and limitations.

Setup and local verification:

```powershell
python -m venv .venv
.venv\Scripts\python -m pip install -r requirements-dev.txt
.venv\Scripts\python -m pytest
.venv\Scripts\python -m uvicorn app.main:app --host 127.0.0.1 --port 8001
```

## October 2026 workflow update

See [the implementation report](C:/Users/WSPL/Downloads/HerCare/ML_WORKFLOW_IMPLEMENTATION_REPORT.md)
for the scope mapping, measured results, consent safeguards and deployment limits.
The checked-in baseline weights are unchanged; the input mappings now preserve
the actual source meanings rather than substituting income or support identity.
The API exposes no fabricated clinical confidence.

Private authenticated endpoints now include `/v1/recovery` (descriptive change)
and `/v1/text/sentiment` (public-corpus sentiment, not clinical distress).
Provision the small CPU sentiment models before deploying that optional feature:

```powershell
.venv\Scripts\python -m scripts.download_sentiment_sources
.venv\Scripts\python -m training.sentiment_train --input-dir data\raw\sentiment --output-dir artifacts\sentiment\new_public_run
```

Training requires a new output directory. Set `SENTIMENT_MODEL_DIR` to that trusted
directory for a non-Docker service. The Dockerfile copies the operator-provisioned
`artifacts/sentiment/public_v2` directory, including the already trained local v2
models. A clean checkout contains only `.gitkeep`; provision the three models
from a reviewed training run before building an NLP-enabled image. Do not copy
private raw data or load externally supplied untrusted joblib files. Missing
models cause rule fallback; they do not block journal/chat saves. No Docker
image or deployed service was launched as part of this task.

Research collection and export are disabled by default, and remain disabled
in the actual local configuration. Do not enable them without an approved study,
separate participant consent and managed pseudonymization keys. The reviewed
public-data-only training runs do not use hospital or existing app-user records.

`training.event_features` converts a schema-2 authorized source-event export into
availability-aware weekly indices and real follow-up labels.
`training.forecast_train` now compares regularized logistic classification,
constrained random forests and small gradient-boosted trees using full nested
participant-grouped cross-validation (5 outer/3 inner by default). Training-only
calibration participants remain separate. It supports instrument-specific
incident future screen positivity and symptomatic future score worsening at
day 14 +/- 3, not score guessing or diagnosed depression onset. Exact versions,
languages, explicit research cutoffs, fresh compatible baselines, real later
outcomes and checksummed source-export tables are required. The other instrument
is an optional predictor only with its own explicit version/language and
freshness checks. No synthetic data or automatic promotion is enabled.

After an approved, authorized study provides actual follow-ups, extract and
train in new directories. These commands are documentation, not work performed
on private app records in this implementation:

```powershell
.venv\Scripts\python -m training.event_features --input approved_source_export.json --output-dir data\processed\new_followup_run
.venv\Scripts\python -m training.forecast_train --input-dir data\processed\new_followup_run --output-dir artifacts\experiments\new_incident_run --instrument phq9 --instrument-version-language phq9-v1:en --screen-positive-cutoff 10 --task incident_screen_positive
```

The version and cutoff above are illustrative declared research settings, not
a clinical policy recommendation; use the study's reviewed exact definitions.
For symptomatic score-increase research use `--task future_worsening` with an
explicit `--minimum-change-points`. A negative worsening label means not
worsening, not remission. See `../DEPRESSION_FORECAST_AND_MONITORING.md` for
the target definitions, data gaps and clinical promotion gates. No genuine
follow-up model is trained here. The 30-participant/100-row floor is a pilot
guard, not a power calculation; group/class/calibration checks may require more.

The mother-only `/v1/recovery` response adds `depression_monitoring`: separate
fresh EPDS/PHQ-9 trends, supporting mood/sleep observations, safety history and
an explicitly untrained/null future outlook. Bedtime/wake statistics are
circular (midnight wrap), not arithmetic clock means. Migration 017 adds only
future consented research sleep-clock snapshots; it was applied locally through
the normal migration runner on 2026-10-11 alongside M10 migration 018. Apply all
pending migrations normally in other deployment environments. Research remains
disabled and old snapshots are
not backfilled. Normal care summaries use existing sleep records immediately
after the updated code is deployed; research participation is not required.

Production must set `ENVIRONMENT=production`, `MODEL_PATH`, and a strong
`ML_SERVICE_TOKEN`. Keep this service on a private network behind the Node API;
mobile clients must never call it directly.

## M4 synthetic forecast experiment

Run from `hercare_ml` with its Python dependencies installed.

```powershell
.venv\Scripts\python -m training.synthetic_m4 --output-dir artifacts\experiments\new_m4_synthetic_run --seed 42 --participants 600
```

The command generates all records in memory and writes separate synthetic
feature, outcome, and partition CSVs, a JSON report, and an isolated model
artifact. It uses three prediction windows per simulated mother and separates
whole mothers across fitting, interval calibration, and testing. The second
test cohort weakens the simulated links and increases outcome noise. Use a new
output directory for each run.

The experiment compares carrying the latest EPDS score forward, EPDS-only
ridge regression, and ridge and gradient boosting with the full synthetic
feature set. A single predicted EPDS score yields four severity bands, new
screen positivity among mothers below the research cutoff at baseline, and
symptom direction under a four-point change rule. The report includes score
error, interval coverage, confusion matrices, per-class recall, and incident
AUROC. It also reports a synthetic probability calibration and the sensitivity
and false-alarm rate for a threshold chosen using only calibration participants.
These metrics measure the assumptions in the generator. Real-world
accuracy requires independent dated postpartum follow-ups. The live service
requires a different artifact contract and the real follow-up trainer
requires real consented source events.

## M4 14-day EPDS change preview

Train the three-class change model from `hercare_ml` using the project Python dependencies. The command generates reproducible paired index and day-14 scores, evaluates the declared holdouts and writes a portable Node artifact. Use a new output directory and review the evaluation before copying any artifact into a test backend.

```powershell
python -m training.m4_epds_change --output-dir artifacts/experiments/epds_change_run --artifact artifacts/experiments/epds_change_run/portable.json
```

See the [monitoring and validation guide](../M4_MONITORING_AND_VALIDATION.md) for results, deployment limitations and the optional development setting. The published aggregate report is in `research/m4_epds_change_evaluation.json`.

## M4 presentation forecast

The presentation model estimates whether a fictional mother with an index EPDS below 13 will have a follow-up EPDS of 13 or higher 14 days later. It uses earlier EPDS, mood, sleep and text-signal summaries. Training and testing use separate simulated participants. The reported results describe the simulation.

The public-source search found several partial matches. PocketPPD measured weekly EPDS and daily mood and sleep, and excluded language data. DAWN-P measured frequent postnatal symptoms using a modified EPDS and makes participant data available on request. The Copenhagen study measured a repeat EPDS after an average of 14.8 days, with access controlled and no intermediate observations. [PocketPPD protocol and limitations](https://arxiv.org/html/2607.17185v1) · [DAWN-P study](https://link.springer.com/article/10.1186/s12884-022-04756-2) · [Copenhagen study](https://pmc.ncbi.nlm.nih.gov/articles/PMC11757216/)

Run from `hercare_ml` with the project Python dependencies installed. Use a fresh output directory for a new run.

```powershell
python -m training.m4_presentation --output-dir artifacts/experiments/m4_presentation
Copy-Item artifacts/experiments/m4_presentation/m4_presentation_model.json ../hercare_practice_preview/assets/m4/m4_presentation_model.json
```

The generated feature and outcome CSVs preserve the prediction-date and follow-up boundary for checking the simulation. The portable artifact contains learned parameters and fictional examples. Open **Risk Insights → 14-day forecast** in the separate HerCare Practice project to inspect those examples.

For the presentation, switch from **Lower mood and disrupted sleep** to **Same check-ins with repeated distress cues**. The latest EPDS stays at 9, the mood and sleep inputs stay the same, and the number of days with a distress cue rises from zero to five. The changed estimate illustrates what the model learned from the simulator's assumptions about repeated distress cues.

The demo is independent of the live care, alerts, and recommendation flows. Real-data evaluation uses the consented research/export path and the separate future-screen training pipeline. It requires compatible dated follow-ups, pre-index features, and independent validation before a trained result can inform care.

## M4 10,000-record synthetic cohort

Each input row describes one fictional mother's records as of an index date. The columns summarize the input domains in HerCare Risk Insights. They include EPDS and PHQ-9 history and comparability, mood, energy, perceived support, diary sleep and its timing and interruptions, weekly context and recovery, profile and birth history, and permissioned text and phone aggregates. Coverage and missing values represent whether observations were available. See `schema.json` in the generated cohort for the feature groups and the fields used for modelling.

PocketPPD informed the use of repeated EPDS, brief mood and sleep reports, and phone-usage patterns. DAWN-P informed the use of repeated digital screening and variable check-in coverage. The generator uses fictional values and its own assumptions about how they relate to later scores. [PocketPPD study methods](https://arxiv.org/html/2607.17185v1#S4) · [DAWN-P study](https://link.springer.com/article/10.1186/s12884-022-04756-2)

Run from `hercare_ml` with the project Python dependencies installed.

```powershell
python -m training.m4_cohort --output-dir artifacts/experiments/m4_10000
python -m training.m4_cohort_fit --cohort-dir artifacts/experiments/m4_10000
```

The input CSV holds pre-index summaries. The paired outcome CSV holds the simulated EPDS measured exactly 14 days later and the label for EPDS 13 or higher. Both use an explicit synthetic provenance field. The 139 model inputs are distinct as complete vectors, with identifiers, dates, and governance fields excluded from the uniqueness check.

The model fits on 6,000 fictional participants. Of the next 1,500, 750 are used to select the model and 750 to calibrate its probabilities and choose the decision cutoff. The final evaluation uses 1,500 held-out participants and a separate 1,000-participant test with changed simulator assumptions. The fit report records the confusion counts, data checksums, and results among participants whose index EPDS was below 13. The trained artifact and its evaluation are for simulation and are kept outside HerCare's clinical model-loading path.

### Showing both forecasts in HerCare Practice

The presentation uses the nine-input logistic regression and calibrated tree model to estimate the same day-14 screening outcome for the same fictional profiles. The forecast page explains the recorded inputs and shows whether the models reach their respective thresholds. The two estimates are available in the model details. PERI_DEP and Bachpan keep their separate assessment horizons and research views.

Run from `hercare_ml` after generating both model artifacts.

```powershell
python -m training.m4_insight_export --cohort-dir artifacts/experiments/m4_10000 --logistic-json artifacts/experiments/m4_presentation/m4_presentation_model.json
Copy-Item artifacts/experiments/m4_10000/m4_insight_boosting.json ../hercare_practice_preview/assets/m4/m4_insight_boosting.json
```

The export includes tree splits, calibration, and frozen encoded inputs for the fictional profiles. Both models compute their estimates on the device. Live reports summarize the mother's observed screening changes and supporting signals through the existing monitoring and safety routes.

## Hum-Raaz M6 support service

The dedicated private `/v1/chatbot/reply` endpoint now supports three-language
source-card dialogue, bounded private history and separately consented aggregate
context. It is distinct from M7 guardian messaging. See the
[implementation/model card](C:/Users/WSPL/Downloads/HerCare/HUM_RAAZ_IMPLEMENTATION_AND_MODEL_CARD.md)
and [research review](C:/Users/WSPL/Downloads/HerCare/CHATBOT_RESEARCH_AND_PUBLICATION_REVIEW.md).

The custom retrieval ranker/index was trained on original engineering examples,
not patient records. The local Qwen model is pretrained and tested, not fine-tuned;
it can select only a known evidence ID or abstain, not write arbitrary medical
advice. Retrieval support remains available if the optional model process is off.
Default `CHATBOT_GENERATION_ENABLED=false` remains a deliberate operational
boundary, not a declaration of clinical readiness. Since M10 (2026-10-11),
eligible rule-based guardian alerts require the mother's separate, default-off
safe-recipient confirmation for the current link; Tier2/model flags alone are
insufficient. The old `CHATBOT_GUARDIAN_ALERTS_ENABLED` prototype gate is obsolete.

Reproduce the private-data-free retrieval comparison using a fresh directory:

```powershell
.venv\Scripts\python -m training.chatbot_train --output-dir artifacts\experiments\new_chatbot_run
.venv\Scripts\python -m scripts.chatbot_download
.venv\Scripts\python -X utf8 -m scripts.chatbot_smoke --output-dir artifacts\experiments\new_chatbot_smoke
```

The provisioning script downloads about 2.5GB of ignored, checksum-pinned server
weights plus a Windows CPU runtime. It starts no service. Reviewed retrieval
weights belong in `artifacts/chatbot/retrieval_v1/retrieval.joblib` or the operator's
`CHATBOT_RETRIEVER_PATH`. The Dockerfile includes the knowledge and provisioned
retrieval directory; it intentionally does not contain the Windows runtime or
large model weights. Linux/same-network-namespace model-process deployment is
described in the model card. No external AI provider key is required, but a strong
internal service token and stable conversation encryption keys remain mandatory.

Do not run legacy baseline training over the preserved checked-in weights.
Use curated research experiments for comparison and do not promote them without
external validation. Prospective research export remains off; saving a bot
conversation is never permission to use it as training data.
# M5 private voice transcripts (2026-10-11)

The same owned ML server now exposes authenticated POST /v1/audio/transcribe.
Install requirements-voice.txt and provision the public model using
python scripts/voice_download.py. Weights stay server-side under
artifacts/voice/small, outside Git/the mobile app. Docker installs pinned audio
dependencies but requires a separately provisioned read-only model mount.
See [M5 implementation/deployment](../M5_VOICE_IMPLEMENTATION_AND_DEPLOYMENT.md)
and voice.env.example. No Google Speech service/external provider key is used.
Internal service authentication and server compute remain required. ASR output
is a human-reviewed draft, not verified safety or clinical evidence.

## M9 public offline meditation assets (2026-10-12)

`scripts/meditation_audio.py` is an explicit build-time asset generator, not an
inference route. It reads the original Flutter English/Urdu caption catalog and
writes 24small monoAAC/M4Aclips plus text/audio SHA256 provenance. The shipped
clips work without a network, speech API, or TTS engine on the phone/server.
`--verify` checks every audio decode/hash without synthesis or speaker playback.
Only asset regeneration needs `requirements-meditation-assets.txt`; do not add
the GPL speech engine to the phone or normal server image. Synthetic speech and
unreviewed Urdu pronunciation are disclosed. See
[M9 implementation/deployment](../M9_IMPLEMENTATION_AND_DEPLOYMENT.md).
