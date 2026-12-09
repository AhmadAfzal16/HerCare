const { withTransaction } = require('../../config/database');
const { AppError } = require('../../middleware/error_handler');

const fields = 'id, topic, created_at, accepted_at';
const topics = ['meal', 'rest', 'check_in'];

async function withLink(userId, role, operation, write = false) {
  if (!['mother', 'guardian'].includes(role)) {
    throw new AppError('This account cannot use support requests.', 403);
  }
  return withTransaction(async (db) => {
    // Serialize changes on the specific link while keeping both accounts and
    // the mother's consent valid for the transaction.
    const lock = write ? 'FOR NO KEY UPDATE OF gl FOR SHARE OF mother, guardian, consent'
      : 'FOR SHARE OF gl, mother, guardian, consent';
    const { rows: [link] } = await db.query(
      `SELECT gl.id FROM guardian_links gl
       JOIN users mother ON mother.id=gl.mother_id AND mother.role='mother'
         AND mother.is_active AND mother.onboarding_complete
       JOIN users guardian ON guardian.id=gl.guardian_id AND guardian.role='guardian'
         AND guardian.is_active AND guardian.onboarding_complete
       JOIN onboarding_data consent ON consent.user_id=gl.mother_id
         AND consent.consent_tier1 AND consent.consent_tier2
       WHERE gl.status='active' AND
         CASE WHEN $2='mother' THEN gl.mother_id=$1 ELSE gl.guardian_id=$1 END
       ORDER BY gl.accepted_at DESC, gl.id DESC LIMIT 1 ${lock}`, [userId, role]);
    if (!link) throw new AppError('An active guardian link and sharing consent are required.', 403);
    return operation(db, link.id);
  });
}

function list(userId, role) {
  return withLink(userId, role, async (db, linkId) => {
    const { rows } = await db.query(
      `SELECT ${fields} FROM guardian_support_requests WHERE guardian_link_id=$1
       ORDER BY (accepted_at IS NOT NULL), created_at DESC, id DESC LIMIT 50`, [linkId]);
    return rows;
  });
}

function create(userId, role, { topic, link_id, client_request_id }) {
  if (role !== 'mother') throw new AppError('Only mothers can ask for support.', 403);
  return withLink(userId, role, async (db, linkId) => {
    if (link_id !== linkId) throw new AppError('Your guardian link changed. Reopen support requests.', 409);
    const { rows: [previous] } = await db.query(
      `SELECT ${fields} FROM guardian_support_requests
       WHERE guardian_link_id=$1 AND (client_request_id=$2 OR (topic=$3 AND accepted_at IS NULL))
       ORDER BY (client_request_id=$2) DESC LIMIT 1`, [linkId, client_request_id, topic]);
    if (previous) {
      if (previous.topic !== topic) throw new AppError('This request identifier was already used.', 409);
      return previous;
    }
    const { rows: [request] } = await db.query(
      `INSERT INTO guardian_support_requests (guardian_link_id, client_request_id, topic)
       VALUES ($1,$2,$3) RETURNING ${fields}`, [linkId, client_request_id, topic]);
    return request;
  }, true);
}

function accept(userId, role, id) {
  if (role !== 'guardian') throw new AppError('Only guardians can accept support requests.', 403);
  return withLink(userId, role, async (db, linkId) => {
    const { rows: [request] } = await db.query(
      `UPDATE guardian_support_requests SET accepted_at=COALESCE(accepted_at,NOW())
       WHERE guardian_link_id=$1 AND id=$2 RETURNING ${fields}`, [linkId, id]);
    if (!request) throw new AppError('Support request unavailable.', 404);
    return request;
  }, true);
}

module.exports = { topics, list, create, accept };
