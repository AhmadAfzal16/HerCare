const test = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');

// Real PostgreSQL, everything rolled back. Gemini is a fake fetch: no network calls are made.
test('Hum-Raaz Gemini: opt-in, 18+, test accounts, safety first, fallback, daily limit (PostgreSQL rollback only)', {
  skip: process.env.RUN_CHATBOT_DB_TEST !== '1',
}, async () => {
  require('dotenv').config();
  const saved = { ...process.env };
  Object.assign(process.env, { NODE_ENV: 'test', GEMINI_API_KEY: 'AIzaTestKeyOnly_abcdefghijklmnopqrstu', GEMINI_DATA_TIER: 'free',
    GEMINI_TEST_PHONES: '03001112233,03005556677', GEMINI_DAILY_LIMIT_PER_USER: '40', CHATBOT_GEMINI: 'on' });
  const db = require('../src/config/database');
  const client = await db.pool.connect();
  const original = { query: db.query, tx: db.withTransaction, fetch: globalThis.fetch };
  const model = require('../src/modules/chatbot/chatbot.client');
  const originalModel = model.reply;
  const push = require('../src/modules/notifications/notification.service');
  const originalPush = push.processPendingSafely;
  const gemini = require('../src/modules/chatbot/chatbot.gemini');
  const localCalls = [];
  const geminiCalls = [];
  let geminiResponse = null;
  try {
    await client.query('BEGIN');
    db.query = (...args) => client.query(...args);
    db.withTransaction = (fn) => fn(client);
    push.processPendingSafely = async () => {};
    model.reply = async (input) => { localCalls.push(input); return { reply: 'Local engine reply.', language: input.language,
      mode: 'retrieval_only', sources: [], actions: [], safety: { requires_help: false, guardian_alert_allowed: false, reason: null },
      state: {}, model_version: 'local-test', clinical_validation: false }; };
    globalThis.fetch = async (url, init) => {
      if (!String(url).startsWith('https://generativelanguage.googleapis.com/')) throw new Error(`unexpected network call ${url}`);
      geminiCalls.push({ url, init, body: init.body });
      const { status = 200, inner } = geminiResponse;
      const raw = JSON.stringify({ candidates: [{ finishReason: 'STOP', content: { parts: [{ text: JSON.stringify(inner) }] } }] });
      return { ok: status === 200, status, bodyUsed: false, body: null, text: async () => raw };
    };
    const service = require('../src/modules/chatbot/chatbot.service');
    const make = async (phone, age) => {
      const id = randomUUID();
      await client.query("INSERT INTO users(id,phone,password_hash,role,onboarding_complete) VALUES($1,$2,'synthetic','mother',TRUE)", [id, phone]);
      await client.query(`INSERT INTO onboarding_data(user_id,full_name,age,months_since_birth,consent_tier1,consent_tier2)
        VALUES($1,'Private Test Name',$2,3,TRUE,FALSE)`, [id, age]);
      return id;
    };
    // Unique phones inside this rolled-back transaction (users.phone is unique).
    await client.query("DELETE FROM users WHERE phone IN ('03001112233','03005556677','03009990000')");
    const tester = await make('03001112233', 28);
    const minor = await make('03005556677', 17);
    const stranger = await make('03009990000', 30);
    const policyVersion = gemini.AI_POLICY_VERSION;

    // Who is offered Gemini.
    assert.deepEqual(await service.status(tester).then((s) => [s.ai.available, s.ai.enabled, s.ai.tier]), [true, false, 'free']);
    assert.equal((await service.status(minor)).ai.reason, 'age_under_18');
    assert.equal((await service.status(stranger)).ai.reason, 'test_accounts_only');
    await assert.rejects(service.setAiConsent(minor, { enabled: true, policy_version: policyVersion }), { statusCode: 422 });
    await assert.rejects(service.setAiConsent(stranger, { enabled: true, policy_version: policyVersion }), { statusCode: 422 });
    await assert.rejects(service.setAiConsent(tester, { enabled: true, policy_version: 'old' }), { statusCode: 422 });

    const session = await service.createSession(tester, { language: 'en' });
    const send = (message) => service.sendMessage(tester, session.id, { message, language: 'en', client_request_id: randomUUID() });

    // Before opting in: private local engine only.
    geminiResponse = { inner: { reply: 'Gemini text', safety_concern: false, action: 'none' } };
    await send('I feel tired and alone');
    assert.deepEqual([geminiCalls.length, localCalls.length], [0, 1]);

    // Opted in: Gemini answers, with only this conversation and no identifiers.
    assert.equal((await service.setAiConsent(tester, { enabled: true, policy_version: policyVersion })).enabled, true);
    geminiResponse = { inner: { reply: 'That sounds very hard. Would a slow breath help right now?', safety_concern: false, action: 'breathing' } };
    const ai = await send('My husband is at work, call me on 0300-1112233 or mail private.name@example.com');
    assert.equal(ai.reply.mode, 'gemini');
    assert.equal(ai.reply.ai_generated, true);
    assert.deepEqual(ai.reply.actions, ['breathing']);
    assert.equal(ai.messages.at(-1).reply_metadata.mode, 'gemini');
    const sent = geminiCalls.at(-1).body;
    for (const secret of [tester, '0300-1112233', 'private.name@example.com', 'Private Test Name']) {
      assert.equal(sent.includes(secret), false, `${secret} must not be sent to Google`);
    }
    assert.ok(sent.includes('I feel tired and alone'), 'earlier turns of this conversation give context');
    assert.ok(!geminiCalls.at(-1).url.includes('AIza'));
    // (Timestamps are identical inside one transaction, so look the request up by its ID.)
    const provider = async (result) => (await client.query(`SELECT provider FROM chatbot_requests
      WHERE session_id=$1 AND client_request_id=$2`, [session.id, result.request_id])).rows[0].provider;
    assert.equal(await provider(ai), 'gemini');

    // Crisis language never goes to Gemini; the fixed rules answer and a crisis event is recorded.
    const callsBefore = geminiCalls.length;
    const crisis = await send('I want to end my life');
    assert.equal(geminiCalls.length, callsBefore);
    assert.equal(crisis.reply.safety.requires_help, true);
    assert.equal((await client.query("SELECT COUNT(*)::int AS n FROM crisis_events WHERE mother_id=$1 AND source_type='chatbot'", [tester])).rows[0].n, 1);

    // After a safety concern the conversation stays with the private engine's check-in flow.
    await client.query('UPDATE chatbot_sessions SET state_encrypted=NULL WHERE id=$1', [session.id]);

    // Gemini flags a concern the rules missed: fixed guidance, crisis event, no Gemini text.
    geminiResponse = { inner: { reply: 'Gemini text about danger', safety_concern: true, action: 'crisis' } };
    const flagged = await send('Everything feels pointless lately');
    assert.equal(flagged.reply.mode, 'safety');
    assert.equal(flagged.reply.reply.includes('Gemini text'), false);
    assert.equal((await client.query("SELECT COUNT(*)::int AS n FROM crisis_events WHERE mother_id=$1 AND source_type='chatbot'", [tester])).rows[0].n, 2);
    await client.query('UPDATE chatbot_sessions SET state_encrypted=NULL WHERE id=$1', [session.id]);

    // Unsafe or failed Gemini output falls back to the private engine.
    geminiResponse = { inner: { reply: 'You should take sertraline 50 mg.', safety_concern: false, action: 'none' } };
    const localBefore = localCalls.length;
    assert.equal((await send('Can anything help me sleep?')).reply.mode, 'retrieval_only');
    geminiResponse = { status: 500, inner: {} };
    assert.equal((await send('Are you there?')).reply.mode, 'retrieval_only');
    assert.equal(localCalls.length, localBefore + 2);
    gemini._resetPause();

    // Daily limit protects the free quota.
    process.env.GEMINI_DAILY_LIMIT_PER_USER = '2';
    geminiResponse = { inner: { reply: 'Hello again.', safety_concern: false, action: 'none' } };
    assert.equal((await service.status(tester)).ai.reason, 'daily_limit');
    const capped = geminiCalls.length;
    assert.equal((await send('Hello')).reply.mode, 'retrieval_only');
    assert.equal(geminiCalls.length, capped);
    process.env.GEMINI_DAILY_LIMIT_PER_USER = '40';

    // Switching it off returns to the private engine immediately.
    await service.setAiConsent(tester, { enabled: false, policy_version: policyVersion });
    const offBefore = geminiCalls.length;
    assert.equal((await send('Thank you')).reply.mode, 'retrieval_only');
    assert.equal(geminiCalls.length, offBefore);
    assert.equal((await service.status(tester)).ai.enabled, false);
  } finally {
    await client.query('ROLLBACK').catch(() => {});
    client.release();
    db.query = original.query; db.withTransaction = original.tx; globalThis.fetch = original.fetch;
    model.reply = originalModel; push.processPendingSafely = originalPush;
    for (const key of Object.keys(process.env)) if (!(key in saved)) delete process.env[key];
    Object.assign(process.env, saved);
    await db.pool.end().catch(() => {});
  }
});
