const test = require('node:test');
const assert = require('node:assert/strict');
const gemini = require('../src/modules/chatbot/chatbot.gemini');

const KEY = 'AIzaTestKeyOnly_abcdefghijklmnopqrstu';
const env = (extra = {}) => ({ GEMINI_API_KEY: KEY, GEMINI_TEST_PHONES: '+92 300 1112233, 03004445566', ...extra });
const consent = { enabled: true, policy_version: gemini.AI_POLICY_VERSION };

function fakeGemini(payload, { status = 200 } = {}) {
  const calls = [];
  const fetchImpl = async (url, init) => {
    calls.push({ url, init, body: JSON.parse(init.body) });
    const raw = typeof payload === 'string' ? payload : JSON.stringify(payload);
    return { ok: status >= 200 && status < 300, status, bodyUsed: false, body: null, text: async () => raw };
  };
  return { fetchImpl, calls };
}
const answer = (inner, extra = {}) => ({ candidates: [{ finishReason: 'STOP', content: { parts: [{ text: JSON.stringify(inner) }] } }], ...extra });

test.beforeEach(() => gemini._resetPause());

test('config: free tier and default model unless set; phones normalised', () => {
  const settings = gemini.config(env());
  assert.equal(settings.configured, true);
  assert.equal(settings.tier, 'free');
  assert.equal(settings.model, gemini.DEFAULT_MODEL);
  assert.deepEqual(settings.testPhones, ['03001112233', '03004445566']);
  assert.equal(gemini.config({}).configured, false);
  // Newer AI Studio key format contains a dot (synthetic value, not a real key).
  assert.equal(gemini.config(env({ GEMINI_API_KEY: 'AQ.Ab8TestOnly_synthetic-key-value-1234567890' })).configured, true);
  for (const bad of ['short', 'has space in it 1234567890abc', 'bad/chars/1234567890abcdefg', '.startswithdot1234567890']) {
    assert.equal(gemini.config(env({ GEMINI_API_KEY: bad })).configured, false, bad);
  }
  assert.equal(gemini.config(env({ CHATBOT_GEMINI: 'off' })).configured, false);
  assert.equal(gemini.config(env({ GEMINI_MODEL: 'evil/../model' })).model, gemini.DEFAULT_MODEL);
});

test('eligibility: 18+, test accounts only on the free tier, opt-in, daily limit', () => {
  const e = (input, extra) => gemini.eligibility({ consent, ...input }, env(extra));
  assert.equal(gemini.eligibility({ age: 30, phone: '03001112233', consent }, {}).reason, 'not_configured');
  assert.equal(e({ age: 17, phone: '03001112233' }).reason, 'age_under_18');
  assert.equal(e({ age: null, phone: '03001112233' }).available, false);
  const stranger = e({ age: 30, phone: '03009999999' });
  assert.deepEqual([stranger.available, stranger.reason], [false, 'test_accounts_only']);
  const notOpted = gemini.eligibility({ age: 30, phone: '923001112233', consent: null }, env());
  assert.deepEqual([notOpted.available, notOpted.eligible, notOpted.reason], [true, false, 'not_opted_in']);
  assert.equal(e({ age: 30, phone: '03001112233' }).eligible, true);
  assert.equal(e({ age: 30, phone: '03001112233', usedToday: 40 }).reason, 'daily_limit');
  assert.equal(e({ age: 30, phone: '03001112233', consent: { ...consent, policy_version: 'old' } }).eligible, false);
  const paid = e({ age: 30, phone: '03009999999' }, { GEMINI_DATA_TIER: 'paid' });
  assert.deepEqual([paid.available, paid.eligible], [true, true], 'paid tier opens it to every adult who opts in');
});

test('privacy: identifiers are removed and only alternating conversation turns are sent', () => {
  assert.equal(gemini.redact('mail me at ayesha.k@gmail.com or call 0300-1234567, CNIC 35202-1234567-1, see https://x.y/z'),
    'mail me at [email removed] or call [number removed], CNIC [ID removed], see [link removed]');
  const contents = gemini.buildContents([
    { role: 'assistant', content: 'Earlier greeting' },
    { role: 'user', content: 'I feel tired' },
    { role: 'user', content: 'and alone' },
    { role: 'assistant', content: 'That sounds hard.' },
  ], 'My number is 03001234567');
  assert.deepEqual(contents.map((turn) => turn.role), ['user', 'model', 'user']);
  assert.equal(contents[0].parts[0].text, 'I feel tired\n\nand alone');
  assert.equal(contents[2].parts[0].text, 'My number is [number removed]');
  assert.equal(gemini.redact('My name is Example Person', ['Example Person']),
    'My name is [name removed]');
});

test('request: key in header (never URL), system rules, JSON schema, nothing about the account', async () => {
  const yt = fakeGemini(answer({ reply: 'That sounds really tiring. Would a short rest help?', safety_concern: false, action: 'breathing' }));
  const result = await gemini.reply({ message: 'I am so tired today', language: 'en', history: [] }, { fetchImpl: yt.fetchImpl, env: env() });
  const [call] = yt.calls;
  assert.equal(call.url, `https://generativelanguage.googleapis.com/v1beta/models/${gemini.DEFAULT_MODEL}:generateContent`);
  assert.ok(!call.url.includes(KEY));
  assert.equal(call.init.headers['x-goog-api-key'], KEY);
  assert.equal(call.init.redirect, 'error');
  assert.match(call.body.systemInstruction.parts[0].text, /not a doctor/);
  assert.match(call.body.systemInstruction.parts[0].text, /Never: diagnose/);
  assert.equal(call.body.generationConfig.responseMimeType, 'application/json');
  assert.deepEqual(Object.keys(call.body).sort(), ['contents', 'generationConfig', 'safetySettings', 'systemInstruction']);
  assert.deepEqual(result.actions, ['breathing']);
  assert.equal(result.mode, 'gemini');
  assert.equal(result.ai_generated, true);
  assert.equal(result.safety.requires_help, false);
  assert.equal(result.model_version, `gemini:${gemini.DEFAULT_MODEL}`);
});

test('a Gemini safety flag shows the fixed emergency guidance, never Gemini text', async () => {
  const yt = fakeGemini(answer({ reply: 'model text', safety_concern: true, action: 'crisis' }));
  const result = await gemini.reply({ message: 'everything feels dark', language: 'roman_ur' }, { fetchImpl: yt.fetchImpl, env: env() });
  assert.equal(result.mode, 'safety');
  assert.equal(result.safety.requires_help, true);
  assert.equal(result.safety.reason, 'model_flagged_concern');
  assert.equal(result.reply.includes('model text'), false);
});

test('output checks: medicines, doses, diagnoses and wrong language are rejected; links removed', async () => {
  const run = async (reply, language = 'en') => gemini.reply({ message: 'help', language },
    { fetchImpl: fakeGemini(answer({ reply, safety_concern: false, action: 'none' })).fetchImpl, env: env() });
  for (const bad of ['You could ask about sertraline.', 'Take 50 mg before bed.', 'You have postpartum depression.',
    'I am a therapist and can help.', 'Ashwagandha may calm you.']) {
    assert.equal(await run(bad), null, bad);
  }
  assert.equal(await run('Aap ko depression hai.', 'roman_ur'), null);
  assert.equal(await run('آپ کو ڈپریشن ہے۔', 'ur'), null);
  assert.equal(await run('Breathe and you will feel 90% better.'), null);
  assert.equal(await run('This is English text in the wrong script', 'ur'), null);
  assert.equal(await run('یہ اردو جواب ہے', 'en'), null);
  assert.equal(await run('Bachay ki پیدائش ke baad ka safar', 'roman_ur'), null, 'mixed scripts in Roman Urdu');
  assert.equal((await run('Ap kesi mehsoos kar rahi hain?', 'roman_ur')).reply, 'Ap kesi mehsoos kar rahi hain?');
  assert.ok(await run('ہرکیئر (HerCare) میں خوش آمدید۔ آپ کیسی ہیں؟', 'ur'), 'a brand name in Latin letters is fine in Urdu');
  assert.equal((await run('آپ اکیلی نہیں ہیں۔ تھوڑا آرام کریں۔', 'ur')).reply, 'آپ اکیلی نہیں ہیں۔ تھوڑا آرام کریں۔');
  assert.equal((await run('Try a short walk. See https://example.org for more.')).reply, 'Try a short walk. See  for more.');
  assert.deepEqual((await run('Breathe slowly with me.')).actions, []);
});

test('failures fall back (null): blocked, cut off, malformed, errors; quota pauses further calls', async () => {
  const call = (payload, options) => gemini.reply({ message: 'hi', language: 'en' }, { fetchImpl: fakeGemini(payload, options).fetchImpl, env: env() });
  assert.equal(await call({ promptFeedback: { blockReason: 'SAFETY' } }), null);
  assert.equal(await call({ candidates: [{ finishReason: 'MAX_TOKENS', content: { parts: [{ text: '{"reply":"cut' }] } }] }), null);
  assert.equal(await call({ candidates: [{ finishReason: 'STOP', content: { parts: [{ text: 'not json' }] } }] }), null);
  assert.equal(await call(answer({ reply: 'ok', safety_concern: 'no', action: 'none' })), null);
  assert.equal(await call(answer({ reply: 'ok', safety_concern: false, action: 'delete_account' })), null);
  const quota = fakeGemini({}, { status: 429 });
  assert.equal(await gemini.reply({ message: 'hi', language: 'en' }, { fetchImpl: quota.fetchImpl, env: env() }), null);
  const after = fakeGemini(answer({ reply: 'Hello there.', safety_concern: false, action: 'none' }));
  assert.equal(await gemini.reply({ message: 'hi', language: 'en' }, { fetchImpl: after.fetchImpl, env: env() }), null);
  assert.equal(after.calls.length, 0, 'paused after a quota error');
  assert.equal(gemini.eligibility({ age: 30, phone: '03001112233', consent }, env()).reason, 'temporarily_unavailable');
  const thrown = async () => { throw new Error('network'); };
  gemini._resetPause();
  assert.equal(await gemini.reply({ message: 'hi', language: 'en' }, { fetchImpl: thrown, env: env() }), null);
});
