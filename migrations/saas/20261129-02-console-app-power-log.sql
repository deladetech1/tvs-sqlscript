-- =====================================================================================
-- The console's log of switching apps off and on (Deladetech console → Apps), 2026-11-29.
--
-- One row per action: who, which app (and which apps went with it because they share a
-- container), the operator's message, what Azure did to each container / function app,
-- and what each database answered (the pool and every silo; see shared/20261129-01).
-- The console's own login reads and writes it; nobody else.
-- Idempotent; safe to re-run.
-- =====================================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS deladetech.dlt_app_power_actions (
    id           text        PRIMARY KEY,
    app_id       text        NOT NULL,
    action       text        NOT NULL,
    -- Apps that went with it (they share a container), app ids.
    also_apps    text[]      NOT NULL DEFAULT '{}',
    message      text,
    -- [{name, kind: containerapp|functionapp, ok, error}]
    resources    jsonb       NOT NULL DEFAULT '[]'::jsonb,
    -- [{database, ok, error, result}]
    databases    jsonb       NOT NULL DEFAULT '[]'::jsonb,
    outcome      text        NOT NULL DEFAULT 'DONE',
    operator_id  text        NOT NULL,
    operator     text,
    at           timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT ck_dlt_app_power_actions_action CHECK (action IN ('OFF', 'ON')),
    CONSTRAINT ck_dlt_app_power_actions_outcome CHECK (outcome IN ('DONE', 'PARTIAL', 'FAILED'))
);

CREATE INDEX IF NOT EXISTS ix_dlt_app_power_actions_app ON deladetech.dlt_app_power_actions (app_id, at DESC);

DO $$
DECLARE r text;
BEGIN
    FOR r IN SELECT control_plane.app_logins_here('deladetech') LOOP
        EXECUTE format('GRANT SELECT, INSERT ON deladetech.dlt_app_power_actions TO %I', r);
    END LOOP;
END $$;

COMMIT;
