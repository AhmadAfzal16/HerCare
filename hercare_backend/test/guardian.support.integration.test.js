const test = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');

test('linked accounts can request and accept support and independently read and follow up on alerts', {
  skip: process.env.RUN_GUARDIAN_SUPPORT_DB_TEST !== '1',
}, async () => {
  process.env.JWT_ACCESS_SECRET ||= randomUUID();
  const { pool } = require('../src/config/database');
  const { signAccessToken } = require('../src/utils/jwt');
  const { errorHandler } = require('../src/middleware/error_handler');
  const express = require('express');
  const app = express();
  app.use(express.json());
  app.use('/guardian', require('../src/modules/guardian/guardian.routes'));
  app.use(errorHandler);

  const mother = { userId: randomUUID(), role: 'mother' };
  const guardian = { userId: randomUUID(), role: 'guardian' };
  const outsider = { userId: randomUUID(), role: 'guardian' };
  const accounts = [mother, guardian, outsider];
  const linkId = randomUUID();
  const firstAlert = randomUUID();
  const secondAlert = randomUUID();
  let server;
  try {
    for (const { userId, role } of accounts) {
      await pool.query(`INSERT INTO users (id,phone,password_hash,role,onboarding_complete)
        VALUES ($1,$2,'fixture-only',$3,TRUE)`, [userId, `t${userId.slice(0, 13)}`, role]);
    }
    await pool.query(`INSERT INTO onboarding_data (user_id,consent_tier1,consent_tier2)
      VALUES ($1,TRUE,TRUE)`, [mother.userId]);
    await pool.query(`INSERT INTO guardian_links (id,mother_id,guardian_id,status,accepted_at)
      VALUES ($1,$2,$3,'active',NOW())`, [linkId, mother.userId, guardian.userId]);
    await pool.query(`INSERT INTO guardian_alerts (id,mother_id,guardian_id,alert_type,message)
      VALUES ($1,$3,$4,'risk_high','Synthetic update'),($2,$3,$4,'mood_drop','Synthetic mood update')`,
    [firstAlert, secondAlert, mother.userId, guardian.userId]);
    server = await new Promise((resolve, reject) => {
      const listener = app.listen(0, '127.0.0.1', () => resolve(listener));
      listener.once('error', reject);
    });

    const base = `http://127.0.0.1:${server.address().port}/guardian`;
    const call = async (account, path, status, { method = 'GET', body, accountId = account.userId } = {}) => {
      const response = await fetch(base + path, { method,
        headers: { Authorization: `Bearer ${signAccessToken(account)}`, 'Content-Type': 'application/json',
          'X-Guardian-Account-Id': accountId },
        body: body == null ? undefined : JSON.stringify(body) });
      const payload = await response.json();
      assert.equal(response.status, status, JSON.stringify(payload));
      assert.equal(response.headers.get('cache-control'), 'private, no-store');
      return payload.data;
    };
    const request = { topic: 'meal', link_id: linkId, client_request_id: randomUUID() };
    const post = { method: 'POST', body: request };
    await call(guardian, '/support-requests', 403, post);
    await call(mother, '/support-requests', 409, { ...post, body: { ...request, link_id: randomUUID() } });
    await call(mother, '/support-requests', 409, { ...post, accountId: guardian.userId });
    const [sent, replay] = await Promise.all([
      call(mother, '/support-requests', 200, post),
      call(mother, '/support-requests', 200, post),
    ]);
    assert.equal(sent.id, replay.id);
    assert.equal(sent.accepted_at, null);
    assert.deepEqual(await call(guardian, '/support-requests', 200), [sent]);
    await call(outsider, '/support-requests', 403);

    const acceptPath = `/support-requests/${sent.id}/accept`;
    await call(mother, acceptPath, 403, { method: 'PATCH' });
    const accepted = await call(guardian, acceptPath, 200, { method: 'PATCH' });
    assert.ok(accepted.accepted_at);
    assert.deepEqual(await call(mother, '/support-requests', 200), [accepted]);
    assert.deepEqual(await call(mother, '/support-requests', 200, post), accepted);

    await call(guardian, '/alerts/read', 200, { method: 'PATCH', body: { alert_ids: [firstAlert] } });
    await call(outsider, `/alerts/${secondAlert}/check-in`, 404, { method: 'PATCH' });
    const followUp = await call(guardian, `/alerts/${secondAlert}/check-in`, 200, { method: 'PATCH' });
    const inbox = await call(guardian, '/alerts', 200);
    assert.equal(inbox.find(({ id }) => id === firstAlert).is_read, true);
    assert.equal(inbox.find(({ id }) => id === firstAlert).checked_in_at, null);
    const unread = inbox.find(({ id }) => id === secondAlert);
    assert.equal(unread.is_read, false);
    assert.equal(unread.checked_in_at, followUp.checked_in_at);
    assert.ok(unread.triggered_at);
    assert.deepEqual(await call(guardian, `/alerts/${secondAlert}/check-in`, 200, { method: 'PATCH' }), followUp);

    await pool.query('UPDATE onboarding_data SET consent_tier2=FALSE WHERE user_id=$1', [mother.userId]);
    await call(guardian, '/support-requests', 403);
    await call(guardian, `/alerts/${secondAlert}/check-in`, 404, { method: 'PATCH' });
    assert.deepEqual(await call(guardian, '/alerts', 200), []);
  } finally {
    if (server) {
      server.closeAllConnections();
      await new Promise((resolve) => server.close(resolve));
    }
    await pool.query('DELETE FROM users WHERE id=ANY($1::uuid[])', [accounts.map(({ userId }) => userId)]);
    await pool.end();
  }
});
