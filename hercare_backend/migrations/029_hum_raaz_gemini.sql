-- Hum-Raaz optional Google Gemini replies. Separate, revocable opt-in per mother (18+ only,
-- enforced in the service), independent of the aggregate-score personalization consent.
CREATE TABLE IF NOT EXISTS chatbot_ai_consents (
  mother_id UUID PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  enabled BOOLEAN NOT NULL DEFAULT FALSE,
  policy_version VARCHAR(50) NOT NULL,
  revision INTEGER NOT NULL DEFAULT 1,
  granted_at TIMESTAMPTZ,
  revoked_at TIMESTAMPTZ,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
-- Which engine produced a reply: 'gemini', the private 'local' engine, or fixed safety 'rules'.
ALTER TABLE chatbot_requests ADD COLUMN IF NOT EXISTS provider VARCHAR(12)
  CHECK (provider IS NULL OR provider IN ('gemini', 'local', 'rules'));
CREATE INDEX IF NOT EXISTS idx_chatbot_requests_gemini_time
  ON chatbot_requests(created_at) WHERE provider = 'gemini';
