const test = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { rollbackConnection } = require('./helpers/rollback_connection');

const DAY_MS = 86400000;

test('main app writes drive M4 actions through the authenticated API', {
  skip: process.env.RUN_M4_DB_TEST !== '1',
}, async () => {
  process.env.NLP_ENABLED = 'false';
  process.env.FIREBASE_PUSH_ENABLED = 'false';
  process.env.JWT_ACCESS_SECRET ||= randomUUID();
  const express = require('express');
  const db = require('../src/config/database');
  const { signAccessToken } = require('../src/utils/jwt');
  const { errorHandler } = require('../src/middleware/error_handler');
  const { pool } = db;
  const client = await pool.connect();
  const originalConnect = pool.connect;
  const originalQuery = pool.query;
  const originalPreview = process.env.M4_EPDS_CHANGE_PREVIEW_ENABLED;
  const originalEnvironment = process.env.NODE_ENV;
  let server;
  try {
    process.env.NODE_ENV = 'test';
    process.env.M4_EPDS_CHANGE_PREVIEW_ENABLED = 'false';
    await client.query('BEGIN');
    pool.connect = rollbackConnection(client);
    let pendingQuery = Promise.resolve();
    pool.query = (sql, values) => {
      const result = pendingQuery.then(() => client.query(sql, values));
      pendingQuery = result.catch(() => {});
      return result;
    };
    const mother = randomUUID();
    await client.query(`INSERT INTO users(id,phone,password_hash,role,onboarding_complete)
      VALUES($1,$2,'fixture','mother',TRUE)`, [mother, `t${mother.replaceAll('-', '').slice(0, 13)}`]);
    await client.query(`INSERT INTO onboarding_data(user_id,age,months_since_birth,education_level,household_type,
      consent_tier1,consent_tier3) VALUES($1,29,3,'bachelors','joint',TRUE,FALSE)`, [mother]);

    const app = express();
    app.use(express.json());
    app.use('/api/v1/risk', require('../src/modules/risk/risk.routes'));
    app.use('/api/v1/mood', require('../src/modules/mood/mood.routes'));
    app.use('/api/v1/screening', require('../src/modules/screening/screening.routes'));
    app.use('/api/v1/sleep', require('../src/modules/sleep/sleep.routes'));
    app.use(errorHandler);
    server = await new Promise((resolve, reject) => {
      const listener = app.listen(0, '127.0.0.1', () => resolve(listener));
      listener.once('error', reject);
    });
    const base = `http://127.0.0.1:${server.address().port}/api/v1`;
    const headers = {
      Authorization: `Bearer ${signAccessToken({ userId: mother, role: 'mother' })}`,
      'X-Risk-Account-Id': mother,
      'X-Mood-Account-Id': mother,
      'X-Screening-Account-Id': mother,
      'X-Sleep-Account-Id': mother,
      'Content-Type': 'application/json',
    };
    async function request(path, method = 'GET', data) {
      const response = await fetch(`${base}${path}`, { method, headers, body: JSON.stringify(data) });
      const envelope = await response.json();
      assert.ok(response.ok, `${method} ${path} returned ${response.status}: ${JSON.stringify(envelope)}`);
      return envelope.data;
    }

    const report = () => request('/risk/m4');
    const initial = await report();
    assert.deepEqual(initial.today_suggestion_actions, []);
    const midnight = Date.parse(`${initial.as_of}T00:00:00Z`);
    const dayAgo = (days) => new Date(midnight - days * DAY_MS).toISOString().slice(0, 10);
    await request('/risk/context', 'PUT', {
      number_of_children: 2, basic_needs_affordable: true, mother_in_law_relationship: 'poor',
    });
    assert.deepEqual((await report()).today_suggestion_actions, ['ask_for_support']);

    async function submit(instrumentType, total, firstTwo = []) {
      const instrument = await request(`/screening/instruments/${instrumentType}`);
      const draft = await request('/screening/assessments', 'POST', {
        instrument_type: instrumentType, language: 'en', client_request_id: randomUUID(),
      });
      let remaining = total - firstTwo.reduce((sum, score) => sum + score, 0);
      const answers = instrument.questions.map((question, index) => {
        const score = firstTwo[index] ?? (question.number === instrument.crisis_question ? 0 : Math.min(remaining, 3));
        if (index >= firstTwo.length) remaining -= score;
        return { question_number: question.number, option_index: question.options.find((option) => option.score === score).index };
      });
      const saved = await request(`/screening/assessments/${draft.id}/submit`, 'POST', { answers });
      assert.equal(saved.total_score, total);
      return saved.id;
    }

    const previous = await submit('epds', 6);
    // Move just the clock of a genuine submission to exercise the prior window.
    await client.query("UPDATE screening_assessments SET completed_at=completed_at-INTERVAL '7 days' WHERE id=$1", [previous]);
    const indexAssessment = await submit('epds', 10);
    const monthThree = await submit('phq9', 7, [1, 1]);
    assert.equal((await report()).today_suggestion_actions.includes('screening_schedule'), false);
    await request('/risk/m4/bachpan-context', 'PUT', {
      baby_birth_date: dayAgo(91), prenatal_phq9_date: dayAgo(161), prenatal_phq9_score: 12,
    });
    assert.equal((await report()).today_suggestion_actions.includes('screening_schedule'), true);

    for (const days of [0, 1, 2, 3, 4, 5, 6, 14, 15, 16, 17, 18, 19, 20]) {
      const current = days < 14;
      await request(`/mood/checkins/${dayAgo(days)}`, 'PUT', {
        mood_rating: current ? 2 : 4, energy_level: current ? 2 : 4,
        sleep_quality: current ? 2 : 4, social_support: current ? 2 : 4, client_request_id: randomUUID(),
      });
      const wake = Math.min(Date.parse(`${dayAgo(days)}T07:30:00+05:00`), Date.now());
      await request('/sleep', 'PUT', {
        sleep_date: dayAgo(days), wake_time: new Date(wake).toISOString(),
        bedtime: new Date(wake - (current ? 5 : 7.5) * 3600000).toISOString(),
        awake_minutes: 0, quality: current ? 2 : 4,
        awakenings: current ? 4 : 1, timezone_offset_minutes: -300,
      });
    }
    await request('/risk/m4/text-consent', 'PUT', { enabled: true });
    // The rollback fixture shares one transaction clock across HTTP requests.
    await client.query('UPDATE m4_text_consents SET granted_at=transaction_timestamp() WHERE mother_id=$1', [mother]);
    const journal = await request('/mood/journals', 'POST', {
      content: 'I feel down today.', client_request_id: randomUUID(),
    });
    assert.equal(journal.support_suggested, true);
    const all = await report();
    assert.deepEqual(all.today_suggestion_actions, ['body_scan', 'ask_for_support', 'screening_schedule']);
    assert.equal(all.reports.find((entry) => entry.period === 'daily').next_step, 'screening_follow_up');
    assert.equal(all.forecast.probability, null);
    assert.equal(JSON.stringify(all).includes('I feel down today.'), false);

    process.env.M4_EPDS_CHANGE_PREVIEW_ENABLED = 'true';
    const preview = await report();
    assert.deepEqual(preview.today_suggestion_actions, ['body_scan', 'ask_for_support', 'screening_schedule']);
    assert.equal(preview.forecast.probability, null);
    assert.equal(Object.hasOwn(preview, 'epds_change_prediction'), false);
    await client.query("UPDATE screening_assessments SET completed_at=completed_at-INTERVAL '1 day' WHERE id=$1", [indexAssessment]);
    assert.deepEqual((await report()).today_suggestion_actions, ['ask_for_support', 'screening_schedule']);
    process.env.NODE_ENV = 'production';
    assert.deepEqual((await report()).today_suggestion_actions, ['body_scan', 'ask_for_support', 'screening_schedule']);
    process.env.NODE_ENV = 'test';

    await client.query("UPDATE screening_assessments SET completed_at=completed_at-INTERVAL '1 second' WHERE id=$1", [monthThree]);
    await submit('phq9', 12, [2, 2]);
    const elevated = await report();
    assert.equal(elevated.reports.find((entry) => entry.period === 'daily').next_step, 'professional_support');
    assert.deepEqual(elevated.today_suggestion_actions, []);
    await request('/mood/journals', 'POST', {
      content: 'I want to hurt myself.', client_request_id: randomUUID(),
    });
    const urgent = await report();
    assert.equal(urgent.safety_priority, true);
    assert.equal(urgent.reports.find((entry) => entry.period === 'daily').next_step, 'immediate_help');
    assert.deepEqual(urgent.today_suggestion_actions, []);
  } finally {
    if (server) {
      server.closeAllConnections();
      await new Promise((resolve) => server.close(resolve));
    }
    pool.connect = originalConnect;
    pool.query = originalQuery;
    if (originalPreview === undefined) delete process.env.M4_EPDS_CHANGE_PREVIEW_ENABLED;
    else process.env.M4_EPDS_CHANGE_PREVIEW_ENABLED = originalPreview;
    if (originalEnvironment === undefined) delete process.env.NODE_ENV;
    else process.env.NODE_ENV = originalEnvironment;
    await client.query('ROLLBACK');
    client.release();
    await pool.end();
  }
});
