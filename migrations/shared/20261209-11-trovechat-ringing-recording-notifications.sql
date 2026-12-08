-- TroveChat: calls that ring, end as missed or declined, record, and let guests in; and each
-- person's notification settings. 2026-12-09.
--
--   * trovechat_calls: who is being rung and until when (ring_ids, ring_until), who said no
--     (declined_ids), why it ended (end_reason), and the recording going on now
--     (recording_id, recording_by, recording_started_at).
--   * trovechat_rtc_events: the video service's webhook ids already handled (deliveries are
--     retried up to five times), so a repeat changes nothing.
--   * trovechat_recordings: a finished recording waiting to be copied from the video service
--     into TroveChat's own files (trovechat-due does it) and posted in the conversation.
--   * trovechat_user_settings: notify_level (all, mentions, nothing), sounds, desktop
--     notifications, email digest (stored now, sent later) and minutes idle before Away.
--   * the trovechat.recording feature (Premium).
--
-- A recording is posted as an ordinary 'file' message and a missed call updates the call's own
-- message, so no new message kind (the kind check is re-made by 20261208-01 on every run).
-- Idempotent; safe to re-run.

BEGIN;

-- ============================================================================ calls
ALTER TABLE trovechat.trovechat_calls ADD COLUMN IF NOT EXISTS ring_ids             text[] NOT NULL DEFAULT '{}';
ALTER TABLE trovechat.trovechat_calls ADD COLUMN IF NOT EXISTS ring_until           timestamptz;
ALTER TABLE trovechat.trovechat_calls ADD COLUMN IF NOT EXISTS declined_ids         text[] NOT NULL DEFAULT '{}';
ALTER TABLE trovechat.trovechat_calls ADD COLUMN IF NOT EXISTS end_reason           text;
ALTER TABLE trovechat.trovechat_calls ADD COLUMN IF NOT EXISTS recording_id         text;
ALTER TABLE trovechat.trovechat_calls ADD COLUMN IF NOT EXISTS recording_by         text;
ALTER TABLE trovechat.trovechat_calls ADD COLUMN IF NOT EXISTS recording_started_at timestamptz;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'trovechat_calls_end_reason_check') THEN
        ALTER TABLE trovechat.trovechat_calls ADD CONSTRAINT trovechat_calls_end_reason_check
            CHECK (end_reason IS NULL OR end_reason IN ('ended', 'no_answer', 'declined', 'cancelled'));
    END IF;
END $$;

-- Rings still going: the minute job ends the ones nobody answered.
CREATE INDEX IF NOT EXISTS trovechat_calls_ringing_idx
    ON trovechat.trovechat_calls (ring_until) WHERE ended_at IS NULL AND ring_until IS NOT NULL;
CREATE INDEX IF NOT EXISTS trovechat_calls_room_idx ON trovechat.trovechat_calls (room);

-- ================================================================== webhook ids handled
CREATE TABLE IF NOT EXISTS trovechat.trovechat_rtc_events (
    event_id     text PRIMARY KEY,
    tenant_id    text NOT NULL,
    bus_id       text NOT NULL,
    kind         text NOT NULL,
    received_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS trovechat_rtc_events_received_idx ON trovechat.trovechat_rtc_events (received_at);

-- ======================================================================= recordings
CREATE TABLE IF NOT EXISTS trovechat.trovechat_recordings (
    id                text PRIMARY KEY DEFAULT gen_random_uuid()::text,
    tenant_id         text NOT NULL,
    bus_id            text NOT NULL,
    call_id           text NOT NULL REFERENCES trovechat.trovechat_calls (id) ON DELETE CASCADE,
    conversation_id   text NOT NULL REFERENCES trovechat.trovechat_conversations (id) ON DELETE CASCADE,
    recording_id      text NOT NULL,
    recorded_by       text NOT NULL,
    status            text NOT NULL DEFAULT 'pending',
    media_url         text,
    expires_at        timestamptz,
    duration_seconds  integer,
    size_bytes        bigint,
    file_id           text,
    message_id        text,
    attempts          integer NOT NULL DEFAULT 0,
    last_error        text,
    cdatetime         timestamptz NOT NULL DEFAULT now(),
    done_at           timestamptz,
    CONSTRAINT trovechat_recordings_status_check CHECK (status IN ('pending', 'done', 'failed')),
    CONSTRAINT trovechat_recordings_uq UNIQUE (recording_id)
);
-- When the copy is tried again after a failure.
ALTER TABLE trovechat.trovechat_recordings ADD COLUMN IF NOT EXISTS next_try_at timestamptz;
CREATE INDEX IF NOT EXISTS trovechat_recordings_pending_idx
    ON trovechat.trovechat_recordings (cdatetime) WHERE status = 'pending';

-- ================================================================ notification settings
ALTER TABLE trovechat.trovechat_user_settings ADD COLUMN IF NOT EXISTS notify_level      text    NOT NULL DEFAULT 'all';
ALTER TABLE trovechat.trovechat_user_settings ADD COLUMN IF NOT EXISTS notify_sounds     boolean NOT NULL DEFAULT true;
ALTER TABLE trovechat.trovechat_user_settings ADD COLUMN IF NOT EXISTS notify_desktop    boolean NOT NULL DEFAULT true;
ALTER TABLE trovechat.trovechat_user_settings ADD COLUMN IF NOT EXISTS email_digest      text    NOT NULL DEFAULT 'off';
ALTER TABLE trovechat.trovechat_user_settings ADD COLUMN IF NOT EXISTS auto_away_minutes integer NOT NULL DEFAULT 10;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'trovechat_settings_notify_check') THEN
        ALTER TABLE trovechat.trovechat_user_settings ADD CONSTRAINT trovechat_settings_notify_check
            CHECK (notify_level IN ('all', 'mentions', 'nothing')
               AND email_digest IN ('off', 'hourly', 'daily')
               AND auto_away_minutes BETWEEN 0 AND 240);
    END IF;
END $$;

-- ============================================================ features per tier
INSERT INTO core_platform.cp_app_feature_catalog (feature_key, app_id, title, min_tier_rank, description) VALUES
('trovechat.recording', 'app-trovechat', 'Call Recording', 3, 'Record huddles and meetings and keep the recording in the conversation')
ON CONFLICT (feature_key) DO UPDATE SET
    app_id        = EXCLUDED.app_id,
    title         = EXCLUDED.title,
    min_tier_rank = EXCLUDED.min_tier_rank,
    description   = EXCLUDED.description,
    is_active     = true;

-- ======================================================================= invariants
DO $$
DECLARE n int;
BEGIN
    SELECT count(*) INTO n FROM pg_class c JOIN pg_namespace s ON s.oid = c.relnamespace
     WHERE s.nspname = 'trovechat' AND c.relkind = 'r'
       AND (NOT EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = c.oid AND a.attname = 'tenant_id' AND NOT a.attisdropped)
         OR NOT EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = c.oid AND a.attname = 'bus_id' AND NOT a.attisdropped));
    IF n > 0 THEN
        RAISE EXCEPTION '% TroveChat table(s) lack tenant_id or bus_id; unsubscribing could not purge them', n;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM core_platform.cp_app_feature_catalog WHERE feature_key = 'trovechat.recording' AND app_id = 'app-trovechat' AND is_active) THEN
        RAISE EXCEPTION 'trovechat.recording is not in the feature catalog';
    END IF;
    IF EXISTS (SELECT 1 FROM trovechat.trovechat_calls WHERE ended_at IS NOT NULL AND cardinality(ring_ids) > 0) THEN
        RAISE EXCEPTION 'an ended call is still ringing someone';
    END IF;
END $$;

COMMIT;
