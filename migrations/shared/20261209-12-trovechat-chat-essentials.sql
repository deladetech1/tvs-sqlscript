-- TroveChat: what a team chat needs that it did not have yet (2026-12-09).
--
--   * forwarding: a message copied into another conversation keeps where it came from
--     (trovechat_messages.forwarded_from). The API shows the source only to someone who may
--     read it; a forwarded file shares the stored blob, which is deleted only when no live
--     message uses it any more.
--   * link previews: the title, description and picture of the first links in a message
--     (trovechat_messages.link_previews), fetched by the API after sending and cached per
--     business (trovechat_link_cache). previews_removed: the author took them off.
--   * message retention: a business may delete messages older than N days
--     (trovechat_workspace_settings.retention_days; a job does it). Premium, with export.
--   * reports: anyone may report a message to the moderators (trovechat_reports).
--   * email digests: unread mentions and direct messages by email, as each person chooses
--     (trovechat_user_settings.email_digest, from 20261209-11), never the same message twice
--     (trovechat_members.emailed_seq).
--
-- Every new table carries tenant_id and bus_id, so unsubscribing still purges a business's
-- chat (cp_app_data_owners: PURGE, 20261207-01). Idempotent; safe to re-run.

BEGIN;

-- ============================================================================ messages
ALTER TABLE trovechat.trovechat_messages ADD COLUMN IF NOT EXISTS forwarded_from   jsonb;
ALTER TABLE trovechat.trovechat_messages ADD COLUMN IF NOT EXISTS link_previews    jsonb   NOT NULL DEFAULT '[]';
ALTER TABLE trovechat.trovechat_messages ADD COLUMN IF NOT EXISTS previews_removed boolean NOT NULL DEFAULT false;

-- Retention walks each business's messages oldest first.
CREATE INDEX IF NOT EXISTS trovechat_messages_age_idx
    ON trovechat.trovechat_messages (tenant_id, bus_id, cdatetime);

-- A forwarded file points at the same blob: deleting asks whether anything else still uses it.
CREATE INDEX IF NOT EXISTS trovechat_files_path_idx
    ON trovechat.trovechat_files (storage_path) WHERE deleted_at IS NULL;

-- ===================================================================== link previews
CREATE TABLE IF NOT EXISTS trovechat.trovechat_link_cache (
    tenant_id    text NOT NULL,
    bus_id       text NOT NULL,
    url          text NOT NULL,
    -- false: the page could not be read (or had nothing to show); not tried again for a day.
    ok           boolean NOT NULL,
    title        text NOT NULL DEFAULT '',
    description  text NOT NULL DEFAULT '',
    image_url    text NOT NULL DEFAULT '',
    site_name    text NOT NULL DEFAULT '',
    fetched_at   timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, bus_id, url),
    CONSTRAINT trovechat_link_cache_url_check CHECK (url ~ '^https://' AND char_length(url) <= 2048)
);

-- ================================================================= workspace settings
CREATE TABLE IF NOT EXISTS trovechat.trovechat_workspace_settings (
    tenant_id       text NOT NULL,
    bus_id          text NOT NULL,
    -- NULL: keep everything. Otherwise messages older than this many days are deleted.
    retention_days  integer,
    updated_by      text,
    updated_at      timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, bus_id),
    CONSTRAINT trovechat_workspace_retention_check CHECK (retention_days IS NULL OR retention_days BETWEEN 1 AND 3650)
);

-- ============================================================================ reports
CREATE TABLE IF NOT EXISTS trovechat.trovechat_reports (
    id               text PRIMARY KEY DEFAULT gen_random_uuid()::text,
    tenant_id        text NOT NULL,
    bus_id           text NOT NULL,
    -- NULL once the message itself is gone (deleted by retention); the excerpt stays.
    message_id       text REFERENCES trovechat.trovechat_messages (id) ON DELETE SET NULL,
    conversation_id  text NOT NULL,
    author_id        text NOT NULL,
    reporter_id      text NOT NULL,
    reason           text NOT NULL,
    note             text NOT NULL DEFAULT '',
    -- What the message said when it was reported (up to 1,000 characters).
    excerpt          text NOT NULL DEFAULT '',
    status           text NOT NULL DEFAULT 'open',
    resolved_by      text,
    resolved_at      timestamptz,
    resolution_note  text NOT NULL DEFAULT '',
    cdatetime        timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT trovechat_reports_reason_check CHECK (reason IN ('spam', 'harassment', 'inappropriate', 'other')),
    CONSTRAINT trovechat_reports_status_check CHECK (status IN ('open', 'resolved', 'dismissed')),
    CONSTRAINT trovechat_reports_note_check CHECK (char_length(note) <= 1000 AND char_length(resolution_note) <= 1000)
);
CREATE INDEX IF NOT EXISTS trovechat_reports_business_idx
    ON trovechat.trovechat_reports (tenant_id, bus_id, status, cdatetime DESC);
-- One open report per person per message.
CREATE UNIQUE INDEX IF NOT EXISTS trovechat_reports_once_idx
    ON trovechat.trovechat_reports (message_id, reporter_id) WHERE status = 'open';

-- ====================================================================== email digests
-- The choice itself (email_digest: off, hourly, daily; off by default) is 20261209-11's
-- (notification settings); declared here the same way too, as this file may run first on a new
-- database. digest_sent_at: when the last digest went.
ALTER TABLE trovechat.trovechat_user_settings ADD COLUMN IF NOT EXISTS email_digest   text NOT NULL DEFAULT 'off';
ALTER TABLE trovechat.trovechat_user_settings ADD COLUMN IF NOT EXISTS digest_sent_at timestamptz;
-- An earlier draft of this file had its own check; 20261209-11's is the one.
ALTER TABLE trovechat.trovechat_user_settings DROP CONSTRAINT IF EXISTS trovechat_settings_digest_check;
-- The newest message already emailed to this member here: never sent twice.
ALTER TABLE trovechat.trovechat_members ADD COLUMN IF NOT EXISTS emailed_seq bigint NOT NULL DEFAULT 0;

-- ================================================================ features per tier
INSERT INTO core_platform.cp_app_feature_catalog (feature_key, app_id, title, min_tier_rank, description) VALUES
('trovechat.retention', 'app-trovechat', 'Message Retention', 3, 'Delete messages automatically after the number of days you choose'),
('trovechat.export',    'app-trovechat', 'Export',            3, 'Download a conversation''s messages as JSON or CSV')
ON CONFLICT (feature_key) DO UPDATE SET
    app_id        = EXCLUDED.app_id,
    title         = EXCLUDED.title,
    min_tier_rank = EXCLUDED.min_tier_rank,
    description   = EXCLUDED.description,
    is_active     = true;

-- ======================================================================= invariants
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM trovechat.trovechat_messages WHERE jsonb_typeof(link_previews) <> 'array') THEN
        RAISE EXCEPTION 'a TroveChat message has link previews that are not a list';
    END IF;
    IF EXISTS (SELECT 1 FROM core_platform.cp_app_feature_catalog
                WHERE feature_key IN ('trovechat.retention', 'trovechat.export')
                  AND (app_id <> 'app-trovechat' OR min_tier_rank <> 3 OR NOT is_active)) THEN
        RAISE EXCEPTION 'TroveChat retention and export must be Premium features of app-trovechat';
    END IF;
    -- Every TroveChat table keeps the business it belongs to: unsubscribing purges by it.
    IF EXISTS (SELECT 1 FROM information_schema.tables t
                WHERE t.table_schema = 'trovechat' AND t.table_type = 'BASE TABLE'
                  AND t.table_name IN ('trovechat_link_cache', 'trovechat_workspace_settings', 'trovechat_reports')
                  AND NOT EXISTS (SELECT 1 FROM information_schema.columns c
                                   WHERE c.table_schema = 'trovechat' AND c.table_name = t.table_name AND c.column_name = 'bus_id')) THEN
        RAISE EXCEPTION 'a TroveChat table has no bus_id';
    END IF;
END $$;

COMMIT;
