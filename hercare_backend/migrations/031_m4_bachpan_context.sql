-- Optional, mother-owned measurements for matching a prenatal PHQ-9 to a
-- completed postpartum PHQ-9. This table is outside the research capture.
CREATE TABLE m4_bachpan_context (
  mother_id UUID PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  baby_birth_date DATE NOT NULL,
  prenatal_phq9_date DATE NOT NULL,
  prenatal_phq9_score SMALLINT NOT NULL CHECK (prenatal_phq9_score BETWEEN 0 AND 27),
  CHECK (baby_birth_date - prenatal_phq9_date BETWEEN 1 AND 294)
);
