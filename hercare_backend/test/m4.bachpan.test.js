require('dotenv').config();
const test = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { readFile } = require('node:fs/promises');
const path = require('node:path');
const { loadBachpanInputs, validateContext } = require('../src/modules/risk/m4.bachpan');

const blank = { baby_birth_date: null, prenatal_phq9_date: null, prenatal_phq9_score: null };

test('Bachpan context requires a dated prenatal PHQ-9 and birth date together', () => {
  const now = new Date('2026-12-08T08:00:00Z');
  const valid = { baby_birth_date: '2026-09-08', prenatal_phq9_date: '2026-07-30', prenatal_phq9_score: 12 };
  assert.deepEqual(validateContext(valid, now), valid);
  assert.deepEqual(validateContext(blank, now), blank);
  for (const invalid of [null, {}, { ...valid, prenatal_phq9_date: null },
    { ...valid, prenatal_phq9_score: '12' }, { ...valid, prenatal_phq9_score: 28 },
    { ...valid, baby_birth_date: '2026-12-09' }, { ...valid, prenatal_phq9_date: '2026-02-30' },
    { ...valid, prenatal_phq9_date: valid.baby_birth_date }, { ...valid, prenatal_phq9_date: '2025-01-01' }]) {
    assert.throws(() => validateContext(invalid, now), { statusCode: 422 });
  }
});

test('Bachpan loads real scoring data via the app routes and skips mismatched visits (rollback)', {
  skip: process.env.RUN_M4_DB_TEST !== '1',
}, async () => {
  process.env.FIREBASE_PUSH_ENABLED = 'false';
  process.env.JWT_ACCESS_SECRET ||= randomUUID();
  process.env.JWT_REFRESH_SECRET ||= randomUUID();
  const db = require('../src/config/database');
  const { rollbackConnection } = require('./helpers/rollback_connection');
  const { signAccessToken } = require('../src/utils/jwt');
  const { errorHandler } = require('../src/middleware/error_handler');
  const express = require('express');
  const client = await db.pool.connect();
  const originalConnect = db.pool.connect;
  const originalQuery = db.query;
  let server;
  try {
    await client.query('BEGIN');
    const installed = await client.query("SELECT to_regclass('m4_bachpan_context') IS NOT NULL AS present");
    if (!installed.rows[0].present) {
      await client.query(await readFile(path.join(__dirname, '../migrations/031_m4_bachpan_context.sql'), 'utf8'));
    }
    db.pool.connect = rollbackConnection(client);
    db.query = (...args) => client.query(...args);
    const mother = randomUUID();
    const other = randomUUID();
    for (const id of [mother, other]) {
      await client.query(`INSERT INTO users(id,phone,password_hash,role,onboarding_complete)
        VALUES($1,$2,'test-only','mother',TRUE)`, [id, `b${id.replaceAll('-', '').slice(0, 13)}`]);
      await client.query(`INSERT INTO onboarding_data(user_id,age,months_since_birth,consent_tier1)
        VALUES($1,29,3,TRUE)`, [id]);
    }
    const app = express();
    app.use(express.json());
    app.use('/risk', require('../src/modules/risk/risk.routes'));
    app.use('/screening', require('../src/modules/screening/screening.routes'));
    app.use(errorHandler);
    server = await new Promise((resolve, reject) => {
      const listener = app.listen(0, '127.0.0.1', () => resolve(listener));
      listener.once('error', reject);
    });
    const url = `http://127.0.0.1:${server.address().port}`;
    const headers = (id) => ({ Authorization: `Bearer ${signAccessToken({ userId: id, role: 'mother' })}`,
      'X-Risk-Account-Id': id, 'X-Screening-Account-Id': id, 'Content-Type': 'application/json' });
    async function call(endpoint, id, { method = 'GET', body, scope = id } = {}) {
      const response = await fetch(url + endpoint, { method, body: JSON.stringify(body),
        headers: { ...headers(id), 'X-Risk-Account-Id': scope } });
      return { status: response.status, body: await response.json(), cache: response.headers.get('cache-control') };
    }
    const format = new Intl.DateTimeFormat('en-CA', {
      timeZone: 'Asia/Karachi', year: 'numeric', month: '2-digit', day: '2-digit',
    });
    const daysAgo = (days) => format.format(Date.now() - days * 86400000);
    const contextPath = '/risk/m4/bachpan-context';
    const context = { baby_birth_date: daysAgo(92), prenatal_phq9_date: daysAgo(132), prenatal_phq9_score: 12 };
    const readInputs = (id = mother, now = new Date()) => loadBachpanInputs(client, {
      motherId: id, now, asOf: format.format(now),
    });
    assert.equal((await fetch(url + contextPath)).status, 401);
    assert.equal((await call(contextPath, mother, { scope: other })).status, 409);
    assert.deepEqual((await call(contextPath, mother)).body.data, blank);
    const saved = await call(contextPath, mother, { method: 'PUT', body: context });
    assert.deepEqual(saved, { status: 200, body: { success: true, data: context }, cache: 'private, no-store' });
    assert.deepEqual((await call(contextPath, other)).body.data, blank);
    assert.equal(await readInputs(), null);

    const draft = await call('/screening/assessments', mother, { method: 'POST', body: {
      instrument_type: 'phq9', language: 'en', client_request_id: randomUUID(),
    } });
    assert.equal(draft.status, 201);
    assert.equal(await readInputs(), null);
    const scores = [1, 2, 1, 1, 1, 0, 1, 0, 0];
    const assessmentId = draft.body.data.id;
    const completed = await call(`/screening/assessments/${assessmentId}/submit`, mother, {
      method: 'POST', body: { answers: scores.map((option_index, index) => ({ question_number: index + 1, option_index })) },
    });
    assert.equal(completed.status, 200);
    assert.equal(completed.body.data.total_score, 7);
    assert.deepEqual(await readInputs(), { prenatalPhq9: 12, monthThreePhq9: 7, monthThreePhq2: 3 });
    assert.equal(await readInputs(other), null);
    assert.equal(await readInputs(mother, new Date(Date.now() + 15 * 86400000)), null);

    const outsideWindow = { ...context, baby_birth_date: daysAgo(182), prenatal_phq9_date: daysAgo(230) };
    assert.equal((await call(contextPath, mother, { method: 'PUT', body: outsideWindow })).status, 200);
    assert.equal(await readInputs(), null);
    assert.equal((await call(contextPath, mother, { method: 'PUT', body: context })).status, 200);
    await client.query('DELETE FROM screening_responses WHERE assessment_id=$1 AND question_number=2', [assessmentId]);
    assert.equal(await readInputs(), null);
    assert.deepEqual((await call(contextPath, mother, { method: 'PUT', body: blank })).body.data, blank);
    assert.deepEqual((await call(contextPath, mother)).body.data, blank);
  } finally {
    if (server) {
      server.closeAllConnections();
      await new Promise((resolve) => server.close(resolve));
    }
    db.pool.connect = originalConnect;
    db.query = originalQuery;
    await client.query('ROLLBACK');
    client.release();
    await db.pool.end();
  }
});
