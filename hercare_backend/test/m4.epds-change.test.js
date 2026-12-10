const assert = require('node:assert/strict');
const test = require('node:test');
const { makeEpdsChangeSignal } = require('../src/modules/risk/m4.epds-change');

const leaf = (value) => [-1, 0, -1, -1, false, value];

function artifact() {
  return {
    schema_version: 1,
    model_kind: 'multiclass_histogram_gradient_boosting',
    data_kind: 'synthetic_simulation_only',
    clinical_validation: false,
    deployment_eligible: false,
    horizon_days: 14,
    minimum_change_points: 4,
    classes: ['improving', 'stable', 'worsening'],
    numeric_keys: ['epds_latest', 'sleep_quality_current'],
    baseline: [-1, 0, 1],
    trees: [
      [[leaf(2)], [leaf(0)], [[1, 3, 1, 2, false, null], leaf(2), leaf(0)]],
      [[leaf(-0.5)], [leaf(0.5)], [leaf(0)]],
    ],
  };
}

const observations = {
  epds_latest: 7, epds_previous: 8, epds_latest_age_days: 0,
  epds_fresh: 1, epds_comparable: 1, mood_current: 3, sleep_quality_current: 2,
};

test('EPDS change applies each class tree, missing direction and stable softmax', () => {
  const signal = makeEpdsChangeSignal(artifact());
  const result = signal(observations);
  assert.equal(result.direction, 'worsening');
  const expected = 1 / (1 + 2 * Math.exp(-2.5));
  assert.ok(Math.abs(result.probabilities.worsening - expected) < 1e-12);
  assert.ok(Math.abs(Object.values(result.probabilities).reduce((sum, value) => sum + value, 0) - 1) < 1e-12);
  const noSleepQuality = signal({ ...observations, sleep_quality_current: null });
  assert.ok(noSleepQuality.probabilities.worsening < result.probabilities.worsening);
  assert.deepEqual(signal({ ...observations, sleep_quality_current: 4 }), noSleepQuality);
});

test('EPDS change requires an index-day screen, a compatible prior and current supporting data', () => {
  const signal = makeEpdsChangeSignal(artifact());
  for (const features of [
    null, {},
    { ...observations, epds_latest_age_days: 1 },
    { ...observations, epds_latest: 13 },
    { ...observations, epds_previous: 31 },
    { ...observations, epds_previous: 7.5 },
    { ...observations, epds_fresh: 0 },
    { ...observations, epds_comparable: 0 },
    { ...observations, mood_current: null, sleep_quality_current: null },
    { ...observations, sleep_quality_current: '2' },
    { ...observations, sleep_quality_current: NaN },
  ]) {
    assert.equal(signal(features), null);
  }
  assert.ok(signal({ ...observations, mood_current: null, sleep_quality_current: null, sleep_minutes_current: 400 }));
});

test('EPDS change rejects invalid provenance, feature leakage and class metadata', () => {
  for (const differences of [
    { clinical_validation: true },
    { deployment_eligible: true },
    { minimum_change_points: 3 },
    { horizon_days: 7 },
    { classes: ['improving', 'worsening', 'stable'] },
    { numeric_keys: ['epds_latest', 'future_epds'] },
    { numeric_keys: ['epds_latest', 'epds_latest'] },
    { baseline: [0, Infinity, 1] },
  ]) {
    assert.equal(makeEpdsChangeSignal({ ...artifact(), ...differences })(observations), null);
  }
  assert.equal(makeEpdsChangeSignal(null)(observations), null);
});

test('EPDS change rejects cycles, shared children, orphan nodes and invalid split features', () => {
  for (const tree of [
    [[1, 3, 0, 2, true, null], leaf(2), leaf(0)],
    [[1, 3, 1, 1, true, null], leaf(2)],
    [[1, 3, 1, 2, true, null], leaf(2), leaf(0), leaf(5)],
    [[2, 3, 1, 2, true, null], leaf(2), leaf(0)],
  ]) {
    const model = artifact();
    model.trees[0][2] = tree;
    assert.equal(makeEpdsChangeSignal(model)(observations), null);
  }
});
