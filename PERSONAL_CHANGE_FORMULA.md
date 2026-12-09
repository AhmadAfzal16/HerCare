# HerCare personal change formula prototype

This experimental Python calculation turns comparable past and current self-reported wellbeing records into an individual descriptive result. It is not connected to the live API, trained model, clinical risk bands, guardian alerts or Flutter screens. Those integrations need explicit outcome definitions and validation first. No real mother records were accessed to demonstrate this formula.

The proposed output is: **Your recorded wellbeing index is 2.0% higher than in the previous period, from 50.0 to 51.0 out of 100. Clinical significance has not been established.** This is not a statement that depression decreased by 2%, that treatment caused the change, or that a mother felt exactly 2% better.

## Calculation

Let `P` and `C` be adjacent reference and current windows of the same duration. Supported rolling window lengths are 7, 14, 28 and 30 days. A seven-day result updates daily using the latest seven days versus the preceding seven days. A 14-day comparison needs up to 28 days of records; a 30-day comparison spans up to 60 days. Calendar-month comparisons would need separate handling.

Choose the same set `K` of sufficiently observed components in both periods. Use the existing project's weights as an explicit research hypothesis: mood 0.4, energy 0.2, sleep quality 0.2, perceived support 0.2. They are not learned or clinically validated coefficients. Missing optional components are excluded from both periods. Only complete observations of this fixed component set are compared; missing days are not filled as normal. The default coverage gate of 70% is a prototype quality rule, not a validated clinical threshold.

For each observation:

`c_d = sum(w_k * rating_k,d) / sum(w_k), k in K`

For a period:

`W_period = 25 * (mean(c_d) - 1)`

This maps the observed 1-5 weighted average to a 0-100 wellbeing index, with higher meaning more favourable ratings. The new calculation is the comparison of these fixed-component period indices:

The 1-5 ratings are ordinal self-reports. Arithmetic averaging is a convenience of this candidate index; it does not establish that the psychological difference between each neighbouring rating is equal. The 0-100 display is an index scale, not a measured percentage of mental health.

`Absolute_change = W_current - W_previous`

`Relative_change_percent = 100 * (W_current - W_previous) / W_previous`

Percentage change is undefined when the reference index is zero; return the absolute change and no relative percentage. Do not clamp an increase to 100%: a relative increase can exceed 100% from a low baseline. Keep the baseline index visible so that such a result is interpretable.

If `W_previous=50` and `W_current=51`, the absolute increase is **1 index point**, while the relative increase is **2%**. These are different quantities. Never relabel 2 percentage points as 2% relative improvement.

The software returns the unrounded result, component set, normalised weights, observation counts, coverage, variability, and slope using actual elapsed days. A display may round to one decimal place. A tiny numerical increase alone does not justify meaningful clinical improvement.

## How the other formulas contribute

The individual result is a collection of interpretable measurements, not a sum of quantities with incompatible units:

| Formula family | Role in the combined result |
| --- | --- |
| Weighted composite, window mean, relative/absolute change | Produce the proposed personal wellbeing-index change. |
| Coverage, variation and calendar-time slope | Describe data sufficiency, fluctuation and observed trend; these are not confidence probabilities. |
| EPDS/PHQ-9 score difference and percentage change | Separate dated symptom comparison. The caller must select actual completed assessments of the same instrument and version. |
| PHQ-9 response/remission conventions | Separate monitoring fields for an initially elevated PHQ-9; they do not apply to the wellbeing index. |
| Reliable Change Index | Separate statistical-change check if a defensible matching reliability reference and baseline SD are supplied. No such real reference is fabricated. |
| Safety response | Independent required-support flag. A higher wellbeing index cannot cancel it. |
| EWMA, sleep duration/efficiency, sleep-mood association, notification ratios and activity benefit | Contextual measurements and future candidate features. Not wired into this prototype's scalar result; their effect directions and weights need longitudinal evidence. |
| Logistic forecasts, mixed models and trajectory classes | Future learned outputs requiring labelled follow-up participants. Cannot be created from the daily index or from fictional model coefficients. |
| Population odds ratios and controlled-study treatment effects | Research evidence/evaluation quantities. They are not person-level additions to a wellbeing percentage. |

If wellbeing rises while questionnaire symptoms worsen, the prototype returns `mixed_signals=true`. Preserve that conflict in any future display: do not describe overall mental-health improvement. The prototype does not use a threshold to interpret small changes as clinically significant, and it does not estimate a measurement uncertainty interval.

## Constructed example tested

Each seven-day window has five recorded days and two missing days. In the reference period all four daily components equal 3. In the current period all values remain 3, except energy equals 4 on one recorded day. The weights yield `mean(c_previous)=3.00` and `mean(c_current)=3.04`, so the indices are 50 and 51 and relative change is 2%.

This example deliberately shows how little a small index change can represent. The unit test verifies arithmetic and missing-day handling; it provides no evidence that this pattern represents an important clinical change.

## Evidence and validation

The change calculation combines conventional arithmetic with the project's existing unvalidated composite. Its use here is a proposed application method, not evidence of a novel mathematical discovery or established therapeutic effectiveness.

Published symptom response/remission conventions are described by [Coley et al. (2020)](https://psychiatryonline.org/doi/10.1176/appi.ps.201900295). Reliable change is based on [Jacobson and Truax (1991)](https://pubmed.ncbi.nlm.nih.gov/2002127/). Their clinical interpretation must not be transferred to this arbitrary 0-100 daily index. See [the research inventory](C:/Users/WSPL/Downloads/HerCare/HERCARE_DATA_AND_RECOVERY_RESEARCH.md) for all candidate formula families and limitations.

Before promotion to a live clinical interpretation, compare this candidate against mood-only tracking and questionnaire-only change; test alternative weights, missingness sensitivity, test-retest behaviour and agreement with independent symptom/functional outcomes. Split by participant and time, measure uncertainty and false reassurance, and assess whether the result is understandable. Testing arithmetic is different from validating the health construct or intervention benefit.

## Code

- [Reference calculation](C:/Users/WSPL/Downloads/HerCare/hercare_ml/app/personal_change.py).
- [Meaningful arithmetic and boundary tests](C:/Users/WSPL/Downloads/HerCare/hercare_ml/tests/test_personal_change.py).

From `hercare_ml`, run `.venv\Scripts\python.exe -m pytest tests/test_personal_change.py` to verify the isolated prototype. This does not retrain or launch the app.
