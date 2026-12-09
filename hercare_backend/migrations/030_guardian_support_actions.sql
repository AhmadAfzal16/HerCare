ALTER TABLE guardian_alerts
  ADD COLUMN IF NOT EXISTS checked_in_at TIMESTAMPTZ;

CREATE TABLE IF NOT EXISTS guardian_support_requests (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  guardian_link_id UUID NOT NULL REFERENCES guardian_links(id) ON DELETE CASCADE,
  client_request_id UUID NOT NULL,
  topic TEXT NOT NULL CHECK (topic IN ('meal', 'rest', 'check_in')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  accepted_at TIMESTAMPTZ,
  UNIQUE (guardian_link_id, client_request_id)
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_guardian_support_pending
  ON guardian_support_requests (guardian_link_id, topic) WHERE accepted_at IS NULL;

CREATE INDEX IF NOT EXISTS idx_guardian_support_recent
  ON guardian_support_requests (guardian_link_id, created_at DESC, id DESC);
