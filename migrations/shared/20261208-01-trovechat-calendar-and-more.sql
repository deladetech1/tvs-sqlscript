-- TroveChat, second round: a calendar, and the things a team does around its messages.
--
--   * Calendar: meetings and events with attendees and their answers (accept, maybe, decline),
--     repeats (daily, weekdays, weekly on chosen days, every two weeks, monthly, yearly; until a
--     date or a number of times; single dates skipped), reminders, a linked conversation (the
--     invitation is posted there as a card), and an online meeting held on the video service in
--     that conversation. Working hours and a time zone per person, so "find a time" only offers
--     hours people work. Free/busy is computed by the API from the same rows.
--   * Later: messages saved for later, with an optional reminder.
--   * Scheduled messages: written now, sent by the API at the time chosen.
--   * Polls: a message with options people vote on (one or several, named or anonymous).
--
-- Needs 20261207-01. Every table carries tenant_id and bus_id, like the rest of the schema, so
-- unsubscribing still purges a business. Idempotent; safe to re-run.

BEGIN;

-- ======================================================================== calendar
-- repeat_rule: none | daily | weekdays | weekly | biweekly | monthly | yearly.
-- repeat_days (weekly, biweekly): ISO weekdays 1 (Monday) .. 7 (Sunday); empty: start's day.
-- A repeat ends at repeat_until (a date, inclusive, in the event's time zone), after
-- repeat_count occurrences, or never. skipped_starts: occurrences cancelled one at a time
-- (their start instants). Times are instants; time_zone is where the repeat is stepped, so a
-- 09:00 meeting stays at 09:00 across daylight saving.
CREATE TABLE IF NOT EXISTS trovechat.trovechat_calendar_events (
    id                text PRIMARY KEY DEFAULT gen_random_uuid()::text,
    tenant_id         text NOT NULL,
    bus_id            text NOT NULL,
    title             text NOT NULL,
    description       text NOT NULL DEFAULT '',
    location          text NOT NULL DEFAULT '',
    start_at          timestamptz NOT NULL,
    end_at            timestamptz NOT NULL,
    all_day           boolean NOT NULL DEFAULT false,
    time_zone         text NOT NULL DEFAULT 'UTC',
    repeat_rule       text NOT NULL DEFAULT 'none',
    repeat_days       integer[] NOT NULL DEFAULT '{}',
    repeat_until      date,
    repeat_count      integer,
    skipped_starts    timestamptz[] NOT NULL DEFAULT '{}',
    organizer_id      text NOT NULL,
    conversation_id   text REFERENCES trovechat.trovechat_conversations (id) ON DELETE SET NULL,
    online            boolean NOT NULL DEFAULT false,
    color             text NOT NULL DEFAULT 'indigo',
    reminders         integer[] NOT NULL DEFAULT '{10}',
    -- private: others see only "busy" in free/busy, never the title.
    is_private        boolean NOT NULL DEFAULT false,
    message_id        text,
    cdatetime         timestamptz NOT NULL DEFAULT now(),
    updated_at        timestamptz NOT NULL DEFAULT now(),
    cancelled_at      timestamptz,
    cancelled_by      text,
    CONSTRAINT trovechat_cal_title_check CHECK (btrim(title) <> ''),
    CONSTRAINT trovechat_cal_span_check CHECK (end_at > start_at),
    CONSTRAINT trovechat_cal_repeat_check CHECK (repeat_rule IN ('none', 'daily', 'weekdays', 'weekly', 'biweekly', 'monthly', 'yearly')),
    CONSTRAINT trovechat_cal_count_check CHECK (repeat_count IS NULL OR repeat_count BETWEEN 1 AND 1000),
    CONSTRAINT trovechat_cal_days_check CHECK (repeat_days <@ ARRAY[1, 2, 3, 4, 5, 6, 7]),
    CONSTRAINT trovechat_cal_color_check CHECK (color IN ('indigo', 'sky', 'emerald', 'amber', 'rose', 'violet', 'slate'))
);
CREATE INDEX IF NOT EXISTS trovechat_cal_business_idx
    ON trovechat.trovechat_calendar_events (tenant_id, bus_id, start_at);
CREATE INDEX IF NOT EXISTS trovechat_cal_conversation_idx
    ON trovechat.trovechat_calendar_events (conversation_id) WHERE conversation_id IS NOT NULL;

-- Who is invited, and what they answered. The organizer is an attendee too (accepted).
CREATE TABLE IF NOT EXISTS trovechat.trovechat_calendar_attendees (
    event_id      text NOT NULL REFERENCES trovechat.trovechat_calendar_events (id) ON DELETE CASCADE,
    user_id       text NOT NULL,
    tenant_id     text NOT NULL,
    bus_id        text NOT NULL,
    response      text NOT NULL DEFAULT 'needs_action',
    optional      boolean NOT NULL DEFAULT false,
    note          text NOT NULL DEFAULT '',
    responded_at  timestamptz,
    cdatetime     timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (event_id, user_id),
    CONSTRAINT trovechat_cal_att_response_check CHECK (response IN ('needs_action', 'accepted', 'tentative', 'declined'))
);
CREATE INDEX IF NOT EXISTS trovechat_cal_att_user_idx
    ON trovechat.trovechat_calendar_attendees (tenant_id, bus_id, user_id);

-- Reminders already sent: one per person, occurrence and lead time.
CREATE TABLE IF NOT EXISTS trovechat.trovechat_calendar_reminders (
    event_id          text NOT NULL REFERENCES trovechat.trovechat_calendar_events (id) ON DELETE CASCADE,
    user_id           text NOT NULL,
    occurrence_start  timestamptz NOT NULL,
    minutes           integer NOT NULL,
    tenant_id         text NOT NULL,
    bus_id            text NOT NULL,
    sent_at           timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (event_id, user_id, occurrence_start, minutes)
);

-- A person's calendar settings: their time zone, working days and hours.
CREATE TABLE IF NOT EXISTS trovechat.trovechat_user_settings (
    tenant_id     text NOT NULL,
    bus_id        text NOT NULL,
    user_id       text NOT NULL,
    time_zone     text NOT NULL DEFAULT 'UTC',
    work_days     integer[] NOT NULL DEFAULT '{1,2,3,4,5}',
    work_start    text NOT NULL DEFAULT '09:00',
    work_end      text NOT NULL DEFAULT '17:00',
    default_reminder integer NOT NULL DEFAULT 10,
    week_starts   integer NOT NULL DEFAULT 1,
    updated_at    timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, bus_id, user_id),
    CONSTRAINT trovechat_settings_hours_check CHECK (work_start ~ '^[0-2][0-9]:[0-5][0-9]$' AND work_end ~ '^[0-2][0-9]:[0-5][0-9]$' AND work_start < work_end),
    CONSTRAINT trovechat_settings_days_check CHECK (work_days <@ ARRAY[1, 2, 3, 4, 5, 6, 7]),
    CONSTRAINT trovechat_settings_week_check CHECK (week_starts IN (0, 1, 6))
);

-- A meeting's call: which event it was held for.
ALTER TABLE trovechat.trovechat_calls ADD COLUMN IF NOT EXISTS event_id text;

-- ==================================================================== later and scheduled
CREATE TABLE IF NOT EXISTS trovechat.trovechat_saved (
    tenant_id    text NOT NULL,
    bus_id       text NOT NULL,
    user_id      text NOT NULL,
    message_id   text NOT NULL REFERENCES trovechat.trovechat_messages (id) ON DELETE CASCADE,
    remind_at    timestamptz,
    reminded_at  timestamptz,
    done_at      timestamptz,
    cdatetime    timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, message_id)
);
CREATE INDEX IF NOT EXISTS trovechat_saved_user_idx ON trovechat.trovechat_saved (tenant_id, bus_id, user_id, cdatetime DESC);
CREATE INDEX IF NOT EXISTS trovechat_saved_due_idx ON trovechat.trovechat_saved (remind_at) WHERE reminded_at IS NULL AND done_at IS NULL;

CREATE TABLE IF NOT EXISTS trovechat.trovechat_scheduled (
    id               text PRIMARY KEY DEFAULT gen_random_uuid()::text,
    tenant_id        text NOT NULL,
    bus_id           text NOT NULL,
    user_id          text NOT NULL,
    conversation_id  text NOT NULL REFERENCES trovechat.trovechat_conversations (id) ON DELETE CASCADE,
    parent_id        text REFERENCES trovechat.trovechat_messages (id) ON DELETE CASCADE,
    body             text NOT NULL,
    mentions         text[] NOT NULL DEFAULT '{}',
    also_in_channel  boolean NOT NULL DEFAULT false,
    send_at          timestamptz NOT NULL,
    sent_at          timestamptz,
    message_id       text,
    failure          text,
    cdatetime        timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT trovechat_scheduled_body_check CHECK (btrim(body) <> '')
);
CREATE INDEX IF NOT EXISTS trovechat_scheduled_user_idx ON trovechat.trovechat_scheduled (tenant_id, bus_id, user_id, send_at);
CREATE INDEX IF NOT EXISTS trovechat_scheduled_due_idx ON trovechat.trovechat_scheduled (send_at) WHERE sent_at IS NULL AND failure IS NULL;

-- ============================================================================ polls
ALTER TABLE trovechat.trovechat_messages DROP CONSTRAINT IF EXISTS trovechat_messages_kind_check;
ALTER TABLE trovechat.trovechat_messages ADD CONSTRAINT trovechat_messages_kind_check
    CHECK (kind IN ('text', 'voice', 'file', 'call', 'system', 'poll', 'event'));
-- An 'event' message is a calendar invitation's card.
ALTER TABLE trovechat.trovechat_messages ADD COLUMN IF NOT EXISTS event_id text;

-- options: [{"id": "a", "text": "Tuesday"}, ...]
CREATE TABLE IF NOT EXISTS trovechat.trovechat_polls (
    message_id   text PRIMARY KEY REFERENCES trovechat.trovechat_messages (id) ON DELETE CASCADE,
    tenant_id    text NOT NULL,
    bus_id       text NOT NULL,
    options      jsonb NOT NULL,
    multiple     boolean NOT NULL DEFAULT false,
    anonymous    boolean NOT NULL DEFAULT false,
    closes_at    timestamptz,
    closed_at    timestamptz,
    CONSTRAINT trovechat_polls_options_check CHECK (jsonb_typeof(options) = 'array' AND jsonb_array_length(options) BETWEEN 2 AND 10)
);

CREATE TABLE IF NOT EXISTS trovechat.trovechat_poll_votes (
    message_id  text NOT NULL REFERENCES trovechat.trovechat_polls (message_id) ON DELETE CASCADE,
    user_id     text NOT NULL,
    option_id   text NOT NULL,
    tenant_id   text NOT NULL,
    bus_id      text NOT NULL,
    cdatetime   timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (message_id, user_id, option_id)
);

-- ============================================================ features per tier
INSERT INTO core_platform.cp_app_feature_catalog (feature_key, app_id, title, min_tier_rank, description) VALUES
('trovechat.calendar',           'app-trovechat', 'Calendar & Meetings',   1, 'Schedule meetings and events, invite people, answer invitations, repeats and reminders'),
('trovechat.polls',              'app-trovechat', 'Polls',                 1, 'Ask a question in any conversation and let people vote'),
('trovechat.later',              'app-trovechat', 'Save for Later',        1, 'Save messages and be reminded about them'),
('trovechat.scheduling',         'app-trovechat', 'Scheduling Assistant',  2, 'See when people are free and find a time that suits everyone, within their working hours'),
('trovechat.scheduled-messages', 'app-trovechat', 'Scheduled Messages',    2, 'Write a message now and send it later')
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
END $$;

COMMIT;
