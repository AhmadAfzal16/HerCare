const fs = require('node:fs');
const path = require('node:path');

const catalog = path.join(__dirname, '../../../catalogs/m4');
const education = new Map([
  ['uneducated', 'Uneducated'], ['primary', 'Primary'], ['middle', 'Middle'],
  ['matric', 'Matric'], ['intermediate', 'Intermediate'],
  ['graduation', 'Graduation'], ['bachelors', 'Graduation'],
]);
const relationships = new Map([['poor', 0], ['moderate', 0.5], ['good', 1]]);

function loadModel(file, valid) {
  try {
    const model = JSON.parse(fs.readFileSync(path.join(catalog, file), 'utf8'));
    return model?.schema_version === 1 && valid(model) ? model : null;
  } catch {
    return null;
  }
}

const finite = (value) => Number.isFinite(value);
const inRange = (value, minimum, maximum) => finite(value) && value >= minimum && value <= maximum;
const integerInRange = (value, minimum, maximum) => Number.isInteger(value) && value >= minimum && value <= maximum;
const validCutoff = (value) => finite(value) && value > 0 && value < 1;
const numbers = (items) => Array.isArray(items) && items.every(finite);
const labels = (items) => Array.isArray(items) && items.length > 0
  && items.every((item) => typeof item === 'string' && item.length > 0)
  && new Set(items).size === items.length;

function featureKeys(features, expected) {
  return Array.isArray(features) && features.length === expected.length
    && expected.every((key) => features.some((item) => item?.key === key));
}

const periDep = loadModel('peri-dep.json', (model) => {
  if (model.kind !== 'logistic' || !finite(model.intercept) || !numbers(model.coefficients)
      || !featureKeys(model.features, ['age', 'number_of_children', 'education_level',
        'household_type', 'basic_needs_financial_strain', 'mother_in_law_relationship_quality'])) {
    return false;
  }
  let width = 0;
  for (const feature of model.features) {
    if (feature.kind === 'numeric' && finite(feature.median) && finite(feature.scale) && feature.scale > 0) {
      width += feature.missing_indicator === true ? 2 : 1;
    } else if (feature.kind === 'categorical' && Array.isArray(feature.levels)
        && feature.levels.includes('__missing__') && new Set(feature.levels).size === feature.levels.length) {
      width += feature.levels.length;
    } else {
      return false;
    }
  }
  return model.coefficients.length === width;
});

const bachpan = loadModel('bachpan.json', (model) => model.research_only === true
  && /^[a-f0-9]{64}$/.test(model.dataset_sha256)
  && model.endpoint?.predictor_visit_months === 3 && model.endpoint?.outcome_visit_months === 6
  && model.endpoint?.outcome_phq9_at_least === 10 && validCutoff(model.threshold) && finite(model.intercept)
  && featureKeys(model.features, ['phq9_baseline', 'phq9_3m', 'phq2_3m'])
  && model.features.every(({ coefficient, mean, scale }) => finite(coefficient) && finite(mean) && finite(scale) && scale > 0));

function validPreprocessing(preprocessing, featureCount) {
  if (!preprocessing || !preprocessing.categories || Array.isArray(preprocessing.categories)) return false;
  const { numeric_keys: keys, medians, indicator_indexes: indexes, means, scales, categories } = preprocessing;
  if (!labels(keys) || !numbers(medians) || !numbers(means) || !numbers(scales) || !Array.isArray(indexes)
      || indexes.some((index) => !integerInRange(index, 0, keys.length - 1)) || new Set(indexes).size !== indexes.length
      || medians.length !== keys.length || means.length !== keys.length + indexes.length || scales.length !== means.length
      || scales.some((scale) => scale <= 0)) {
    return false;
  }
  const entries = Object.entries(categories);
  return entries.every(([key, values]) => !keys.includes(key) && labels(values))
    && means.length + entries.reduce((count, [, values]) => count + values.length, 0) === featureCount;
}

const boosting = loadModel('epds-14-day.json', (model) => model.model_kind === 'histogram_gradient_boosting'
  && model.data_kind === 'synthetic_simulation_only' && model.presentation_only === true
  && model.deployment_eligible === false && model.clinical_validation === false
  && model.horizon_days === 14 && model.epds_cutoff === 13 && validCutoff(model.threshold)
  && finite(model.baseline) && finite(model.raw_calibration_coefficient) && finite(model.raw_calibration_intercept)
  && Number.isInteger(model.feature_count) && model.feature_count > 0
  && validPreprocessing(model.practice_preprocessing, model.feature_count)
  && Array.isArray(model.trees) && model.trees.length > 0
  && model.trees.every((tree) => Array.isArray(tree) && tree.length > 0 && tree.every((row, index) => {
    if (!Array.isArray(row) || row.length !== 6) return false;
    const [feature, split, left, right, missingLeft, leaf] = row;
    if (leaf !== null) return finite(leaf);
    return integerInRange(feature, 0, model.feature_count - 1) && finite(split)
      && integerInRange(left, index + 1, tree.length - 1) && integerInRange(right, index + 1, tree.length - 1)
      && typeof missingLeft === 'boolean';
  })));

function sigmoid(margin) {
  if (margin >= 0) return 1 / (1 + Math.exp(-margin));
  const exponent = Math.exp(margin);
  return exponent / (1 + exponent);
}

function periDepProbability(inputs) {
  const encoded = [];
  for (const feature of periDep.features) {
    const value = inputs[feature.key];
    if (feature.kind === 'numeric') {
      const observed = finite(value);
      encoded.push(((observed ? value : feature.median) - feature.median) / feature.scale);
      if (feature.missing_indicator === true) encoded.push(observed ? 0 : 1);
    } else {
      const level = feature.levels.includes(value) ? value : '__missing__';
      for (const category of feature.levels) encoded.push(Number(category === level));
    }
  }
  return sigmoid(encoded.reduce((margin, value, index) => margin + value * periDep.coefficients[index], periDep.intercept));
}

function practicalSupport(profile = {}, modelContext = {}) {
  const age = profile.age;
  const children = modelContext.number_of_children;
  const credential = education.get(typeof profile.education_level === 'string' ? profile.education_level.trim().toLowerCase() : null);
  const household = profile.household_type;
  const affordable = modelContext.basic_needs_affordable;
  const relationship = relationships.get(modelContext.mother_in_law_relationship);
  if (!periDep || !integerInRange(age, 18, 46) || !integerInRange(children, 0, 7) || !credential
      || !['joint', 'nuclear'].includes(household) || typeof affordable !== 'boolean' || relationship === undefined
      || (affordable && relationship !== 0)) {
    return null;
  }
  const inputs = {
    age, number_of_children: children, education_level: credential, household_type: household,
    basic_needs_financial_strain: Number(!affordable), mother_in_law_relationship_quality: relationship,
  };
  const score = periDepProbability(inputs);
  // Compare each reported difficulty independently in the fitted model.
  const finances = affordable ? 0 : Math.max(0, score - periDepProbability({ ...inputs, basic_needs_financial_strain: 0 }));
  const family = relationship !== 0 ? 0 : Math.max(0, score - periDepProbability({ ...inputs, mother_in_law_relationship_quality: 1 }));
  if (finances === 0 && family === 0) return null;
  return finances > family ? 'practical_resources' : 'ask_for_support';
}

// The caller matches the dated prenatal and 3-month visits before inference.
function bachpanSignal({ prenatalPhq9, monthThreePhq9, monthThreePhq2 } = {}) {
  if (!bachpan || !integerInRange(prenatalPhq9, 0, 27) || !integerInRange(monthThreePhq9, 0, 27)
      || !integerInRange(monthThreePhq2, 0, 6) || !integerInRange(monthThreePhq9 - monthThreePhq2, 0, 21)) {
    return null;
  }
  const inputs = { phq9_baseline: prenatalPhq9, phq9_3m: monthThreePhq9, phq2_3m: monthThreePhq2 };
  const margin = bachpan.features.reduce((sum, { key, coefficient, mean, scale }) =>
    sum + coefficient * (inputs[key] - mean) / scale, bachpan.intercept);
  return sigmoid(margin) >= bachpan.threshold;
}

function encodeBoosting(features) {
  const { numeric_keys: keys, medians, indicator_indexes: indexes, means, scales, categories } = boosting.practice_preprocessing;
  if (keys.some((key) => features[key] != null && !finite(features[key]))) return null;
  const numeric = keys.map((key, index) => features[key] ?? medians[index]);
  numeric.push(...indexes.map((index) => Number(features[keys[index]] == null)));
  const encoded = numeric.map((value, index) => (value - means[index]) / scales[index]);
  for (const [key, values] of Object.entries(categories)) {
    for (const category of values) encoded.push(Number((features[key] ?? '__missing__') === category));
  }
  return encoded;
}

function boostingSignal(features = {}) {
  if (!boosting || features.epds_fresh !== 1 || features.epds_comparable !== 1
      || !integerInRange(features.epds_latest, 0, 12) || !integerInRange(features.epds_previous, 0, 30)
      || !(inRange(features.mood_current, 1, 5) || inRange(features.sleep_quality_current, 1, 5)
        || inRange(features.sleep_minutes_current, 1, 1440))) {
    return null;
  }
  const encoded = encodeBoosting(features);
  if (!encoded) return null;
  let margin = boosting.baseline;
  for (const tree of boosting.trees) {
    let node = tree[0];
    while (node[5] === null) {
      const [feature, split, left, right, missingLeft] = node;
      const value = encoded[feature];
      node = tree[(value == null ? missingLeft : value <= split) ? left : right];
    }
    margin += node[5];
  }
  const calibrated = boosting.raw_calibration_coefficient * margin + boosting.raw_calibration_intercept;
  return sigmoid(calibrated) >= boosting.threshold;
}

module.exports = { practicalSupport, bachpanSignal, boostingSignal };
