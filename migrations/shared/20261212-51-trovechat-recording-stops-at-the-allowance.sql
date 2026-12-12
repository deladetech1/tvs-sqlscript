-- 20261212-51-trovechat-recording-stops-at-the-allowance.sql
--
-- Owner, 2026-12-12: a TroveChat recording stops when the business's monthly recording hours
-- (Premium 20) run out, not only refused at the start, and the call is warned about 5 minutes
-- before. tvs-shared-apps-bk sets recording_stop_at when a recording starts and the minute job
-- (trovechat-due) keeps it current (what is left, shared between the business's running
-- recordings), warns once (recording_warned_at) and stops the recording when it is reached.
--
-- Idempotent; re-runs every deploy.

BEGIN;

ALTER TABLE trovechat.trovechat_calls ADD COLUMN IF NOT EXISTS recording_stop_at   timestamptz;
ALTER TABLE trovechat.trovechat_calls ADD COLUMN IF NOT EXISTS recording_warned_at timestamptz;

COMMENT ON COLUMN trovechat.trovechat_calls.recording_stop_at IS
    'When the running recording stops: the business''s monthly recording allowance runs out then (NULL: not recording, or no limit).';
COMMENT ON COLUMN trovechat.trovechat_calls.recording_warned_at IS
    'When the call was told its recording stops in about 5 minutes (once per recording).';

COMMIT;
