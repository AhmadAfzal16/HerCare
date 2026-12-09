# PERI_DEP screening benchmark

The experiment uses six HerCare onboarding or optional model inputs to classify PERI_DEP's combined EPDS–PHQ screening label at the same assessment. PERI_DEP has 14,008 raw rows and 7,008 retained rows after normalized full-record deduplication. The retained positive class is 4,541 rows and the negative class is 2,467 rows. A recorded composite score of 10 or higher reproduces the positive class. The source screening items and total are excluded from predictors. [Source dataset paper](https://doi.org/10.1016/j.dib.2025.111621) · [Dataset archive](https://zenodo.org/records/11403247) · [Column audit](../artifacts/experiments/peri_dep_audit/README.md)

```mermaid
flowchart TD
    A[Original PERI_DEP questionnaire rows] --> B[Validate fields and labels<br/>Remove exact normalized duplicates]
    B --> C[Select six predictors and group equal input patterns]
    C --> D[Outer development groups]
    C --> E[Untouched outer test groups]
    D --> F[Inner training and validation groups]
    F --> G[Fit imputation, scale, encoding and optional PCA on real fit rows<br/>Resample fit rows only]
    G --> H[Compare architectures and preprocessing by inner average precision]
    H --> I[Refit selected pipeline on outer fit groups]
    D --> J[Separate real calibration groups]
    I --> K[Fit sigmoid calibration]
    J --> K
    K --> L[Evaluate on real outer test groups]
    E --> L
    L --> M[ROC, confusion metrics and original-field SHAP]
```

## Preprocessing

- **Age and number of children** use fold-fitted medians, median/IQR scaling, and separate missing indicators. The age of 3 becomes unknown by the shared feature contract. Valid Tukey tail values remain in the sample. Exact source ranges and counts are in the column audit. [NIST outlier guidance](https://www.itl.nist.gov/div898/handbook/eda/section3/eda35h.htm) · [RobustScaler](https://scikit-learn.org/stable/modules/generated/sklearn.preprocessing.RobustScaler.html)
- **Education, household type, affordability, and relationship quality** are encoded by level. Missing or unseen levels map to an explicit unknown. The ordinal level order does not impose a linear effect. [OneHotEncoder](https://scikit-learn.org/stable/modules/generated/sklearn.preprocessing.OneHotEncoder.html)
- **PCA** is evaluated as an optional one-component projection of the two numeric predictors, alongside both original numeric predictors. Missing indicators and applicable categorical columns remain available. Two numeric predictors supply only two possible explained-variance points, so a scree elbow cannot be estimated. [PCA estimator](https://scikit-learn.org/stable/modules/generated/sklearn.decomposition.PCA.html)
- **Temporal smoothing and baseline correction** are inapplicable to these undated, unlinked questionnaire rows. Forecast training requires a separately defined longitudinal cohort with comparable prior and future screens. [PERI_DEP data collection methods](https://doi.org/10.1016/j.dib.2025.111621)

## Model selection and evaluation

The reference is regularized logistic regression. The five neural candidates are an MLP, a neural additive network, a tabular residual network, a small TabNet-style network, and a feature-tokenizing transformer. Controls include training without resampling, weighted loss, random oversampling, and an unresampled numeric-only reference. Standard SMOTE and SVM-SMOTE share the same numeric predictors. SMOTE-NC handles the mixed predictors. The three generators are a vector cGAN, a conditional WGAN-GP, and CTGAN. Their samples are eligible only inside the relevant training partition. [SMOTE](https://doi.org/10.1613/jair.953) · [SVM-based oversampling](https://doi.org/10.1504/IJKESDP.2011.039875) · [Conditional GAN](https://arxiv.org/abs/1411.1784) · [WGAN-GP](https://proceedings.neurips.cc/paper/2017/hash/892c3b1c6dccd52936e27cbd0ff683d6-Abstract.html) · [CTGAN](https://proceedings.neurips.cc/paper/2019/hash/254ed7d2de3b23ab10936522dd547b78-Abstract.html)

A small grid compares widths, epochs and PCA using inner average precision. This keeps the comparison reproducible with a fixed search budget. Identical curated feature patterns remain in one group. Participant identifiers are unavailable, so patient-level independence remains unverified. Threshold metrics use 0.50 after sigmoid calibration unless otherwise marked by the report. Compare sensitivity, specificity, balanced accuracy and the confusion matrix alongside AUROC and average precision. In the retained cohort an always-positive rule yields 64.8% accuracy and 50% balanced accuracy. [Nested cross-validation](https://doi.org/10.1186/1471-2105-7-91) · [Resampling leakage guidance](https://imbalanced-learn.org/stable/common_pitfalls.html)

For explanations, exact interventional Shapley values enumerate the subsets of the original features and call the full pipeline. This accommodates imputation, one-hot encoding, PCA and calibration without attempting to invert component-level attribution. The local waterfall shows one held-out case. The global beeswarm and violin show the distribution across a subset of held-out cases, with real backgrounds drawn from the corresponding training folds. These characterize model behavior. [SHAP](https://proceedings.neurips.cc/paper/2017/hash/8a20a8621978632d76c43dfd28b67767-Abstract.html)

## Why the 0.50 cutoff predicts positive

Within the grouped 5×3 logistic diagnostic, held-out probabilities ranged from 0.579 to 0.726. They clustered near the source prevalence of 0.648, with very similar medians across the two classes. Each outer classifier’s sigmoid calibration used separate real development groups at their original prevalence. When the predictors carry little ranking signal, the resulting estimates tend to stay near that prevalence. The raw logistic margins also had weak ranking. In this cohort, 3,766 of 7,008 records shared their exact six-input pattern with at least one record from the opposite class. [Cutoff and calibration diagnostic](../artifacts/experiments/peri_dep_threshold_diagnostic/report.json) · [Van den Goorbergh et al. on resampling and thresholds](https://doi.org/10.1093/jamia/ocac093)

| Logistic cutoff | Accuracy | Balanced accuracy | Sensitivity | Specificity |
| --- | ---: | ---: | ---: | ---: |
| Fixed 0.50 | 64.80% | 50.00% | 100.00% | 0.00% |
| Fixed 0.70 | 35.33% | 49.89% | 0.70% | 99.07% |
| Selected on development folds | 54.89% | 51.78% | 62.30% | 41.26% |

For the third row, each outer fold’s cutoff was chosen on three inner out-of-fold predictions using Youden’s index. Outer test labels were used to evaluate the frozen cutoff. In a separate descriptive check of the held-out ROC, there was no point with sensitivity and specificity both at least 70%. Inspecting the held-out ROC characterizes the score distribution. It does not establish a deployable cutoff. [Threshold selection documentation](https://scikit-learn.org/stable/modules/classification_threshold.html)

An exploratory comparison used the same grouped 5×3 design to add gestational age, gravida, partner education, working status, physical health and prior miscarriage. Mean outer-fold AUC rose from 0.522 to 0.528. The same-visit question items, total and label remained outside predictors. [Context sensitivity analysis](../artifacts/experiments/peri_dep_context/report.json)

## A prospective M4 performance target

Accuracy equals the positive prevalence times sensitivity plus the negative prevalence times specificity. At the PERI_DEP class mix, 80% sensitivity and 70% specificity yield 76.5% accuracy. With both rates at 70%, accuracy is exactly 70%. A future cohort can have a different class mix. Report both rates and their uncertainty along with calibration and balanced accuracy.

1. **Define the future outcome before collection.** For incident positivity, use a completed day-14 follow-up screen among mothers whose index screen was below the chosen cutoff. For worsening, use a separate outcome and a minimum meaningful increase selected in advance. Keep missing follow-up outcomes unknown. Store instrument, language, scoring revision, time administered and time available.
2. **Start with a prior-screen baseline.** Compare a fixed latest-screen predictor and regularized logistic regression with added pre-index symptom trends, mood, sleep, energy, perceived support and coverage. Add opt-in text signals only in an incremental comparison. Apply the feature availability timestamp to journal summaries, corrected sleep entries and other delayed data.
3. **Freeze the future evaluation.** Keep a participant in one partition and reserve later or separate-site cases for final testing. Fit imputation, scaling, resampling, hyperparameters, calibration and the cutoff on development data. Keep the future screen and anything derived from it outside predictors. Same-visit source items and totals would reveal the PERI_DEP label. A PHQ-9 or EPDS recorded before a prospective prediction can be eligible under that study’s date and version rules.
4. **Test the target in real follow-up data.** Estimate the sample size from the expected event rate and desired confidence interval widths. Compare sensitivity, specificity, balanced accuracy, AUROC, average precision, calibration, and performance across relevant language or site strata when there are enough cases. Report uncertainty at the participant level. [Clinical model sample size](https://doi.org/10.1136/bmj.m441) · [External validation sample size](https://doi.org/10.1136/bmj-2023-074821) · [TRIPOD+AI](https://doi.org/10.1136/bmj-2023-078378)

## Reproduce

Run from `hercare_ml` using a Python 3.12 environment.

```powershell
python -m pip install -r requirements-peri-dep-research.txt
python -m training.peri_dep_audit
python -m training.peri_dep_workplan --input data/raw/peri_dep_dataset.csv --output-dir artifacts/experiments/peri_dep_workplan --quick
python -m training.peri_dep_threshold_diagnostic --input data/raw/peri_dep_dataset.csv --output artifacts/experiments/peri_dep_threshold_diagnostic/report.json
python -m training.peri_dep_context --output artifacts/experiments/peri_dep_context/report.json
```

The bounded run uses three outer and two inner folds. To run the five-by-three grid, omit `--quick` and choose a new output directory. Use `--jobs` to process independent outer folds in parallel. The research app bundles an aggregate report, figures, and the six-feature logistic reference. See `validation.mode` in the bundled report to identify the run. The five-cohort transfer comparison requires independently sourced, licensed datasets with harmonized labels and feature definitions. A future-outcome model requires participant-linked dated follow-ups.

## Bachpan forecast comparison

Download [Bachpan V4.0 TSV](https://dataverse.harvard.edu/api/access/datafile/14364014) to `../.local-run/bachpan/Bachpan_for_sharing_v4.full.tab` and [PERI_DEP oversampled CSV](https://zenodo.org/records/11403247/files/oversampled_data.csv?download=1) to `../.local-run/peri-dep-source/oversampled_data.csv`, relative to `hercare_ml`. The scripts verify both publisher checksums and the checksum of the original PERI_DEP release in `data/raw/peri_dep_dataset.csv`. The [Bachpan data dictionary](https://dataverse.harvard.edu/file.xhtml?fileId=14364013) provides the item mapping. Visit 0 was prenatal, 1 was around three months, and 2 was around six months. The preparation script verified each complete nine-item sum against the corresponding study total and used the complete six-month screen as the label. [Bachpan cohort profile](https://doi.org/10.1136/bmjopen-2018-025644) · [Bachpan secondary use guidelines](https://dataverse.harvard.edu/file.xhtml?fileId=13674525)

The PERI_DEP export has 24,660 rows, of which 7,006 are distinct. All 7,006 match the original source after numeric and whitespace normalization and exclusion of the recoded basic-needs affordability field. Of these, 7,001 have all nine symptom items and were used to fit three PCA components. The source score and label were excluded. The comparison aligns symptom wording in a combined EPDS–PHQ questionnaire with Bachpan’s PHQ-9. The components account for 40.2% of source symptom variance and were applied unchanged to Bachpan month-three items.

All models used the same five held-out cluster folds. Within each outer training partition, separate clusters were used for calibration and threshold selection. Three-fold inner validation selected the feature group and logistic regularization. Candidate features came from prenatal enrollment and the three-month assessment. The six-month screen was the outcome. The comparison includes an arm with raw three-month items to measure what the direct responses contribute.

Run from `hercare_ml` with its Python dependencies installed.

```powershell
python -m training.bachpan_prepare --source ../.local-run/bachpan/Bachpan_for_sharing_v4.full.tab --output ../.local-run/bachpan/bachpan_pairs.csv --audit artifacts/experiments/bachpan_audit/audit.json
python -m training.bachpan_forecast --input ../.local-run/bachpan/bachpan_pairs.csv --audit artifacts/experiments/bachpan_audit/audit.json --output-dir artifacts/experiments/bachpan_forecast_new --peri-dep-oversampled ../.local-run/peri-dep-source/oversampled_data.csv --peri-dep-original data/raw/peri_dep_dataset.csv
Copy-Item artifacts/experiments/bachpan_forecast_new/report.json ../hercare_practice_preview/assets/m4/bachpan_forecast_report.json
Copy-Item artifacts/experiments/bachpan_forecast_new/model.json ../hercare_practice_preview/assets/m4/bachpan_forecast_model.json
```

The practice build contains aggregate metrics and coefficients for testing with fictional inputs. The reported operating points are internal research estimates for predicting a positive screen. The study's prenatal enrollment criteria, trial design, missing follow-up outcomes, and location affect generalizability. The dataset has no daily or fortnightly labels for validating a shorter forecast.

### Forecast for scores below 10 at three months

The subgroup benchmark uses the same five held-out village-cluster folds as the original comparison. It evaluates 665 mothers whose three-month PHQ-9 was below 10. The outcome is a measured six-month PHQ-9 of 10 or higher, observed in 78 of the 665. Four grouped inner folds select a regularized logistic or shallow gradient-boosting model using subgroup ROC AUC. They also select a cutoff that maximizes the lower of sensitivity and specificity on subgroup predictions. The two new arms fit either only the target subgroup or the entire development cohort. Both apply the selected cutoff to the held-out subgroup. Any median imputation and scaling are fitted within the corresponding training partition. The village-cluster bootstrap intervals describe fixed held-out predictions.

The one-month feasibility audit compares the recorded interview dates and days since baseline. Four mothers in the target subgroup had repeat PHQ-9 assessments 21–45 days apart. All four follow-up scores were below 10. The study did not schedule a one-month postpartum visit. The app displays the feasibility result without estimating one-month model performance. [Bachpan study design](https://www.bachpanstudy.com/study-design)

```powershell
python -m training.bachpan_subgroup --input ../.local-run/bachpan/bachpan_pairs.csv --audit artifacts/experiments/bachpan_audit/audit.json --raw-bachpan ../.local-run/bachpan/Bachpan_for_sharing_v4.full.tab --previous-report ../hercare_practice_preview/assets/m4/bachpan_forecast_report.json --peri-dep-oversampled ../.local-run/peri-dep-source/oversampled_data.csv --peri-dep-original data/raw/peri_dep_dataset.csv --output artifacts/experiments/bachpan_subgroup/report.json
Copy-Item artifacts/experiments/bachpan_subgroup/report.json ../hercare_practice_preview/assets/m4/bachpan_subgroup_report.json
```

The full comparison ran with fold checkpoints and sequential CTGAN preprocessing after an initial Windows worker-memory failure. The feature transformer's single attention layer queries the classification token and retains every input token as a key and value. This computes the same evaluation output within floating-point tolerance and can follow a different seeded dropout trajectory during training. The five outer and three inner folds, hyperparameter search, and epoch budgets apply to all completed arms.
