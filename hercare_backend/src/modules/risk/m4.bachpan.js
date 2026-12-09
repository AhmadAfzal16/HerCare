const db = require('../../config/database');
const { AppError } = require('../../middleware/error_handler');

const CONTEXT_FIELDS = ['baby_birth_date', 'prenatal_phq9_date', 'prenatal_phq9_score'];
const NO_CONTEXT = Object.freeze(Object.fromEntries(CONTEXT_FIELDS.map((key) => [key, null])));
const LOCAL_DAY = new Intl.DateTimeFormat('en-CA', {
  timeZone: 'Asia/Karachi', year: 'numeric', month: '2-digit', day: '2-digit',
});
const DAY_MS = 86400000;

function day(value) {
  if (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(value)) return null;
  const date = new Date(`${value}T00:00:00Z`);
  if (!Number.isFinite(date.getTime()) || date.toISOString().slice(0, 10) !== value) return null;
  return date.getTime() / DAY_MS;
}

function validateContext(body, now = new Date()) {
  if (!body || typeof body !== 'object' || Array.isArray(body)
      || Object.keys(body).length !== CONTEXT_FIELDS.length
      || CONTEXT_FIELDS.some((key) => !Object.hasOwn(body, key))) {
    throw new AppError('Enter all three PHQ-9 details or clear them together.', 422);
  }
  if (CONTEXT_FIELDS.every((key) => body[key] === null)) return NO_CONTEXT;
  const birth = day(body.baby_birth_date);
  const prenatal = day(body.prenatal_phq9_date);
  const today = day(LOCAL_DAY.format(now));
  if (birth === null || birth > today || today - birth > 365) {
    throw new AppError('Enter a birth date within the past year.', 422);
  }
  if (prenatal === null || birth - prenatal < 1 || birth - prenatal > 294) {
    throw new AppError('Enter the date of a PHQ-9 completed during this pregnancy before birth.', 422);
  }
  if (!Number.isInteger(body.prenatal_phq9_score) || body.prenatal_phq9_score < 0 || body.prenatal_phq9_score > 27) {
    throw new AppError('Enter a PHQ-9 total from 0 to 27.', 422);
  }
  return body;
}

async function requireMonitoring(client, motherId) {
  const { rowCount } = await client.query(`SELECT 1 FROM users u JOIN onboarding_data o ON o.user_id=u.id
    WHERE u.id=$1 AND u.is_active AND u.role='mother' AND u.onboarding_complete AND o.consent_tier1
    FOR SHARE OF u,o`, [motherId]);
  if (!rowCount) throw new AppError('Active mother account and basic consent required.', 403);
}

const COLUMNS = 'baby_birth_date::text AS baby_birth_date, prenatal_phq9_date::text AS prenatal_phq9_date, prenatal_phq9_score';

async function getContext(motherId) {
  return db.withTransaction(async (client) => {
    await requireMonitoring(client, motherId);
    const { rows } = await client.query(`SELECT ${COLUMNS} FROM m4_bachpan_context WHERE mother_id=$1`, [motherId]);
    return rows[0] || NO_CONTEXT;
  });
}

async function saveContext(motherId, body, now = new Date()) {
  const context = validateContext(body, now);
  return db.withTransaction(async (client) => {
    await requireMonitoring(client, motherId);
    if (context.baby_birth_date === null) {
      await client.query('DELETE FROM m4_bachpan_context WHERE mother_id=$1', [motherId]);
      return NO_CONTEXT;
    }
    const { rows } = await client.query(`INSERT INTO m4_bachpan_context
      (mother_id,baby_birth_date,prenatal_phq9_date,prenatal_phq9_score)
      VALUES($1,$2,$3,$4) ON CONFLICT(mother_id) DO UPDATE SET
      baby_birth_date=EXCLUDED.baby_birth_date,prenatal_phq9_date=EXCLUDED.prenatal_phq9_date,
      prenatal_phq9_score=EXCLUDED.prenatal_phq9_score RETURNING ${COLUMNS}`,
    [motherId, context.baby_birth_date, context.prenatal_phq9_date, context.prenatal_phq9_score]);
    return rows[0];
  });
}

async function loadBachpanInputs(client, { motherId, asOf, now }) {
  const { rows } = await client.query(`WITH latest AS (
    SELECT id, total_score, instrument_version, scoring_version, self_harm_positive,
      (completed_at AT TIME ZONE 'Asia/Karachi')::date AS assessment_date
    FROM screening_assessments
    WHERE mother_id=$1 AND instrument_type='phq9' AND status='completed'
      AND completed_at BETWEEN (($2::date-14)::timestamp AT TIME ZONE 'Asia/Karachi') AND $3
    ORDER BY completed_at DESC,id DESC LIMIT 1
  )
  SELECT c.prenatal_phq9_score, s.total_score,
    SUM(a.score) FILTER (WHERE a.question_number IN (1,2))::int AS phq2_score
  FROM m4_bachpan_context c CROSS JOIN latest s
  JOIN screening_responses a ON a.assessment_id=s.id
  WHERE c.mother_id=$1 AND s.instrument_version='phq9-v1' AND s.scoring_version='hercare-4band-v1'
    AND NOT s.self_harm_positive
    AND s.assessment_date BETWEEN (c.baby_birth_date+INTERVAL '3 months')::date-14
      AND (c.baby_birth_date+INTERVAL '3 months')::date+14
  GROUP BY c.prenatal_phq9_score,s.total_score
  HAVING COUNT(*)=9 AND MIN(a.question_number)=1 AND MAX(a.question_number)=9
    AND SUM(a.score)=s.total_score`, [motherId, asOf, now]);
  const record = rows[0];
  return record ? {
    prenatalPhq9: record.prenatal_phq9_score,
    monthThreePhq9: record.total_score,
    monthThreePhq2: record.phq2_score,
  } : null;
}

module.exports = { getContext, saveContext, loadBachpanInputs, validateContext };
