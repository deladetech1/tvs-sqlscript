-- MyEduGuard: the school decides, per student, who may sign in.
--
-- A young pupil cannot use the student portal, and some parents will not use the parent portal.
-- When a student is added (or edited) the school ticks whether the student may sign in, and
-- whether their parents or guardians may.
--
--   student_login  the student may sign in to the school portal with their student number
--   parent_login   the family's guardians may sign in to the parent portal for this child
--
-- A guardian may sign in while at least one of their active children allows it. Both default to
-- true, so every student already on record keeps the access they have today.
--
-- Idempotent; safe to re-run.

BEGIN;

ALTER TABLE sms.sms_students ADD COLUMN IF NOT EXISTS student_login boolean NOT NULL DEFAULT true;
ALTER TABLE sms.sms_students ADD COLUMN IF NOT EXISTS parent_login boolean NOT NULL DEFAULT true;

COMMENT ON COLUMN sms.sms_students.student_login IS 'The student may sign in to the school portal.';
COMMENT ON COLUMN sms.sms_students.parent_login IS 'The family''s guardians may sign in to the parent portal for this child.';

COMMIT;
