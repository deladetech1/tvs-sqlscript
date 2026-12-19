-- =====================================================================================
-- Self-hosted installs reporting in (Deladetech console → Licences), 2026-12-15.
--
-- When a licence switches `checkin` on, the install's Core posts its usage summary
-- (counts and app ids, never business data) together with its licence file to the
-- console's POST /api/v1/licence-checkins. The console verifies the licence signature
-- before storing anything, so a row always belongs to a licence Deladetech issued.
-- One row per report; the console shows the latest per licence and how old it is.
-- The console's own login reads and writes it; nobody else.
-- Idempotent; safe to re-run.
-- =====================================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS deladetech.dlt_licence_checkins (
    id           text        PRIMARY KEY,
    licence_id   text        NOT NULL,
    client_name  text,
    expires_at   timestamptz,
    licensed_apps text[]     NOT NULL DEFAULT '{}',
    apps_in_use  text[]      NOT NULL DEFAULT '{}',
    -- Apps with live subscriptions the licence does not name (should be empty).
    apps_not_licensed text[] NOT NULL DEFAULT '{}',
    version      text,
    -- The whole summary as sent, for detail and later fields.
    usage        jsonb       NOT NULL,
    remote_addr  text,
    received_at  timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS ix_dlt_licence_checkins_licence
    ON deladetech.dlt_licence_checkins (licence_id, received_at DESC);

DO $$
DECLARE r text;
BEGIN
    FOR r IN SELECT control_plane.app_logins_here('deladetech') LOOP
        EXECUTE format('GRANT SELECT, INSERT ON deladetech.dlt_licence_checkins TO %I', r);
    END LOOP;
END $$;

COMMIT;
