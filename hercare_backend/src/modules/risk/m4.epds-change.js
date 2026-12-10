const fs = require('node:fs');
const path = require('node:path');

const DIRECTIONS = ['improving', 'stable', 'worsening'];
const PRE_INDEX_FEATURES = new Set([
  'epds_latest', 'epds_previous', 'epds_change', 'epds_previous_age_days',
  'phq9_latest', 'phq9_previous', 'phq9_change', 'phq9_latest_age_days',
  ...['mood', 'sleep_quality', 'sleep_minutes'].flatMap((feature) => [
    'current', 'prior', 'days_current', 'days_prior',
  ].map((window) => `${feature}_${window}`)),
  ...['energy', 'social_support', 'text_analyzed_days', 'text_distress_days']
    .flatMap((feature) => [`${feature}_current`, `${feature}_prior`]),
]);

const inRange = (value, min, max) => Number.isFinite(value) && value >= min && value <= max;
const integerInRange = (value, min, max) => Number.isInteger(value) && value >= min && value <= max;

function validTree(tree, featureCount) {
  if (!Array.isArray(tree) || tree.length === 0 || tree.length > 63) return false;
  const parents = Array(tree.length).fill(0);
  for (const [index, node] of tree.entries()) {
    if (!Array.isArray(node) || node.length !== 6) return false;
    const [feature, threshold, left, right, missingLeft, leaf] = node;
    if (leaf !== null) {
      if (!Number.isFinite(leaf)) return false;
      continue;
    }
    if (!integerInRange(feature, 0, featureCount - 1) || !Number.isFinite(threshold)
        || !integerInRange(left, index + 1, tree.length - 1)
        || !integerInRange(right, index + 1, tree.length - 1)
        || left === right || typeof missingLeft !== 'boolean') return false;
    parents[left] += 1;
    parents[right] += 1;
  }
  return parents.slice(1).every((count) => count === 1);
}

function validArtifact(model) {
  if (model?.schema_version !== 1 || model.data_kind !== 'synthetic_simulation_only'
      || model.clinical_validation !== false || model.deployment_eligible !== false
      || model.horizon_days !== 14 || model.minimum_change_points !== 4
      || model.model_kind !== 'multiclass_histogram_gradient_boosting') return false;
  const { classes, numeric_keys: keys, baseline, trees } = model;
  return Array.isArray(classes) && classes.length === DIRECTIONS.length
    && DIRECTIONS.every((direction, index) => classes[index] === direction)
    && Array.isArray(keys) && keys.length > 0
    && new Set(keys).size === keys.length && keys.every((key) => PRE_INDEX_FEATURES.has(key))
    && Array.isArray(baseline) && baseline.length === DIRECTIONS.length && baseline.every(Number.isFinite)
    && Array.isArray(trees) && trees.length > 0 && trees.length <= 512
    && trees.every((round) => Array.isArray(round) && round.length === DIRECTIONS.length
      && round.every((tree) => validTree(tree, keys.length)));
}

function treeValue(tree, values) {
  let node = tree[0];
  while (node[5] === null) {
    const [feature, threshold, left, right, missingLeft] = node;
    const value = values[feature];
    node = tree[(value == null ? missingLeft : value <= threshold) ? left : right];
  }
  return node[5];
}

function makeEpdsChangeSignal(model) {
  if (!validArtifact(model)) return () => null;
  const { numeric_keys: keys, baseline, trees } = model;
  return (features) => {
    if (!features || features.epds_fresh !== 1 || features.epds_comparable !== 1
        || features.epds_latest_age_days !== 0
        || !integerInRange(features.epds_latest, 0, 12)
        || !integerInRange(features.epds_previous, 0, 30)
        || !(inRange(features.mood_current, 1, 5)
          || inRange(features.sleep_quality_current, 1, 5)
          || inRange(features.sleep_minutes_current, 1, 1440))) return null;
    const values = keys.map((key) => Object.hasOwn(features, key) ? features[key] : null);
    if (values.some((value) => value != null && !Number.isFinite(value))) return null;

    const margins = [...baseline];
    for (const round of trees) {
      round.forEach((tree, index) => {
        margins[index] += treeValue(tree, values);
      });
    }
    if (!margins.every(Number.isFinite)) return null;
    const maximum = Math.max(...margins);
    const weights = margins.map((margin) => Math.exp(margin - maximum));
    const total = weights.reduce((sum, value) => sum + value, 0);
    return {
      direction: DIRECTIONS[margins.indexOf(maximum)],
      probabilities: Object.fromEntries(DIRECTIONS.map((direction, index) => [direction, weights[index] / total])),
    };
  };
}

function readArtifact() {
  try {
    const file = path.join(__dirname, '../../../catalogs/m4/epds-14-day-change.json');
    return JSON.parse(fs.readFileSync(file, 'utf8'));
  } catch {
    return null;
  }
}

const epdsChangeSignal = makeEpdsChangeSignal(readArtifact());

module.exports = { epdsChangeSignal, makeEpdsChangeSignal };
