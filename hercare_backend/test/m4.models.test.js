const assert = require('node:assert/strict');
const test = require('node:test');
const { practicalSupport, bachpanSignal, boostingSignal } = require('../src/modules/risk/m4.models');

test('PERI_DEP ranks reported difficulty using the fitted encoding and skips unsupported records', () => {
  const profile = { age: 29, education_level: 'bachelors', household_type: 'joint' };
  const context = { number_of_children: 2, basic_needs_affordable: true, mother_in_law_relationship: 'poor' };
  assert.equal(practicalSupport(profile, context), 'ask_for_support');
  assert.equal(practicalSupport(profile, { ...context, mother_in_law_relationship: 'good' }), null);
  assert.equal(practicalSupport(profile, {
    ...context, basic_needs_affordable: false, mother_in_law_relationship: 'good',
  }), null);
  assert.equal(practicalSupport({ ...profile, age: 17 }, context), null);
  assert.equal(practicalSupport(profile, { ...context, basic_needs_affordable: null }), null);
});

test('Bachpan reproduces the exported low and high decisions with complete visit data', () => {
  assert.equal(bachpanSignal({ prenatalPhq9: 5, monthThreePhq9: 3, monthThreePhq2: 1 }), false);
  assert.equal(bachpanSignal({ prenatalPhq9: 16, monthThreePhq9: 14, monthThreePhq2: 4 }), true);
  assert.equal(bachpanSignal({ prenatalPhq9: 12, monthThreePhq9: 7, monthThreePhq2: 2 }), true);
  assert.equal(bachpanSignal({ monthThreePhq9: 7, monthThreePhq2: 2 }), null);
  assert.equal(bachpanSignal({ prenatalPhq9: 12, monthThreePhq9: 3, monthThreePhq2: 6 }), null);
  assert.equal(bachpanSignal({ prenatalPhq9: 12, monthThreePhq9: 27, monthThreePhq2: 1 }), null);
});

test('EPDS booster matches the fitted preprocessing and cutoff for sparse observations', () => {
  // Python pipeline: 0.3190296450832677 with worsening observations and
  // 0.011778868140427815 with low EPDS and good mood/sleep. Cutoff: 0.2084448233418017.
  const observations = {
    epds_latest: 9, epds_previous: 8, epds_change: 1, epds_fresh: 1, epds_comparable: 1,
    mood_current: 2.2, sleep_minutes_current: 315, sleep_quality_current: 2,
  };
  assert.equal(boostingSignal(observations), true);
  assert.equal(boostingSignal({
    ...observations, epds_latest: 0, epds_previous: 0, epds_change: 0,
    mood_current: 5, sleep_minutes_current: 510, sleep_quality_current: 5,
  }), false);
  assert.equal(boostingSignal({ ...observations, epds_latest: 13 }), null);
  assert.equal(boostingSignal({ ...observations, epds_comparable: 0 }), null);
  assert.equal(boostingSignal({ ...observations, epds_fresh: 0 }), null);
  assert.equal(boostingSignal({ ...observations, mood_current: null, sleep_minutes_current: null, sleep_quality_current: null }), null);
  assert.equal(boostingSignal({ ...observations, mood_current: 'unknown' }), null);
});
