const { practicalSupport, bachpanSignal, boostingSignal } = require('./m4.models');
const { epdsChangeSignal } = require('./m4.epds-change');

const DAY_MS = 86400000;
const WINDOW_DAYS = 14;
const OBSERVATIONS = {
  mood_rating: 'mood',
  energy_level: 'energy',
  social_support: 'social_support',
  sleep_quality: 'sleep_quality',
  sleep_minutes: 'sleep_minutes',
  awakenings: 'sleep_awakenings',
  awake_minutes: 'sleep_awake_minutes',
};

function ageInDays(asOf, date) {
  if (!date) return null;
  const days = (Date.parse(`${asOf}T00:00:00Z`) - Date.parse(`${date}T00:00:00Z`)) / DAY_MS;
  return Number.isInteger(days) && days >= 0 ? days : null;
}

function low(value, limit) {
  return Number.isFinite(value) && value > 0 && value <= limit;
}

function exerciseNeed(asOf, recentReport, moods, sleeps, texts) {
  const mood = moods.find((row) => row.date === asOf);
  const sleep = sleeps.find((row) => row.date === asOf);
  const findings = new Set(recentReport.findings);
  const quality = sleep?.quality ?? mood?.sleep_quality;
  const minutes = sleep?.sleep_minutes;
  const rest = quality == null && minutes == null
    ? findings.has('sleep_worsening') : low(quality, 2) || low(minutes, 359);
  if (rest) return 'body_scan';
  const distress = texts.some((row) => row.date === asOf && row.distress)
    || findings.has('recurring_text_distress');
  const lowMood = mood?.mood_rating == null ? findings.has('mood_worsening') : low(mood.mood_rating, 2);
  return lowMood || distress ? 'mindful_pause' : null;
}

function textFeatures(asOf, texts) {
  const windows = { current: [], prior: [] };
  for (const row of texts) {
    const age = ageInDays(asOf, row.date);
    if (age !== null && age < 2 * WINDOW_DAYS) windows[age < WINDOW_DAYS ? 'current' : 'prior'].push(row);
  }
  const fields = {};
  for (const [name, rows] of Object.entries(windows)) {
    const countDays = (predicate) => new Set(rows.filter(predicate).map((row) => row.date)).size;
    fields[`journal_signal_days_${name}`] = countDays((row) => row.source === 'journal');
    fields[`humraaz_signal_days_${name}`] = countDays((row) => row.source === 'hum_raaz');
    fields[`text_analyzed_days_${name}`] = countDays(() => true);
    fields[`text_distress_days_${name}`] = countDays((row) => row.distress === true);
  }
  return fields;
}

function epdsChangeFeatures(asOf, report, profile, modelContext, textEnabled, texts) {
  const { basic_needs_affordable: affordable, updated_date: updatedDate,
    number_of_children, mother_in_law_relationship } = modelContext;
  const features = {
    ...profile, number_of_children, mother_in_law_relationship,
    basic_needs_affordable: typeof affordable === 'boolean' ? Number(affordable) : null,
    risk_context_age_days: ageInDays(asOf, updatedDate),
    ...(textEnabled ? textFeatures(asOf, texts) : {}),
  };
  for (const key of ['has_preeclampsia', 'has_postpartum_hemorrhage', 'has_preterm_birth', 'has_gestational_diabetes']) {
    if (typeof features[key] === 'boolean') features[key] = Number(features[key]);
  }
  for (const [instrument, screening] of Object.entries(report.screenings)) {
    for (const visit of ['latest', 'previous']) {
      features[`${instrument}_${visit}`] = screening[`${visit}_score`];
      features[`${instrument}_${visit}_age_days`] = ageInDays(asOf, screening[`${visit}_date`]);
    }
    features[`${instrument}_change`] = screening.change;
    for (const flag of ['fresh', 'comparable', 'persistent_rise']) {
      if (typeof screening[flag] === 'boolean') features[`${instrument}_${flag}`] = Number(screening[flag]);
    }
  }
  for (const { metrics } of report.groups) {
    for (const metric of metrics) {
      const field = OBSERVATIONS[metric.key];
      if (!field || (field === 'social_support' && metric.source !== 'daily_checkins')) continue;
      features[`${field}_current`] = metric.current;
      features[`${field}_prior`] = metric.previous;
      features[`${field}_days_current`] = metric.current_days;
      features[`${field}_days_prior`] = metric.previous_days;
    }
  }
  return features;
}

/** Supplement existing rules with low-pressure actions backed by recorded needs. */
async function todaySuggestions({ result, profile, modelContext, moods, sleeps, texts, textEnabled, readBachpan }) {
  const today = result.reports.find((report) => report.period === 'daily');
  if (!today || result.safety_priority || today.level === 'safety_priority'
      || ['immediate_help', 'professional_support'].includes(today.next_step)) return [];

  const asOf = result.as_of;
  const recent = result.reports.find((report) => report.period === 'fortnightly');
  const actions = [];
  if (recent) {
    const exercise = exerciseNeed(asOf, recent, moods, sleeps, texts);
    if (exercise) {
      const features = epdsChangeFeatures(asOf, recent, profile, modelContext, textEnabled, texts);
      // The directional model is available for local evaluation. Even there,
      // it can only add an activity that independently matches today's evidence.
      const preview = process.env.M4_EPDS_CHANGE_PREVIEW_ENABLED === 'true'
        && ['development', 'test'].includes(process.env.NODE_ENV);
      const suggest = preview ? epdsChangeSignal(features)?.direction === 'worsening' : boostingSignal(features);
      if (suggest) actions.push(exercise);
    }
  }
  const contextAge = ageInDays(asOf, modelContext.updated_date);
  const support = contextAge !== null && contextAge < WINDOW_DAYS ? practicalSupport(profile, modelContext) : null;
  if (support) actions.push(support);
  if (today.screenings.phq9.fresh) {
    const inputs = await readBachpan();
    if (inputs && bachpanSignal(inputs) === true) actions.push('screening_schedule');
  }
  return actions;
}

module.exports = { todaySuggestions };
