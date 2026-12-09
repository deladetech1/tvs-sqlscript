-- =====================================================================================
-- An app can be switched off for everybody (Deladetech console → Apps), 2026-11-29.
--
-- Switching an app off stops its containers (the console does that in Azure) and, in
-- EVERY database (the pool and each silo: a silo request reads its own copy, never the
-- pool's), records it here. Core then refuses to subscribe to it, change its plan, add
-- locations or pay ahead for it, hides it from the launcher as unavailable, and its
-- billing timers skip it. Switching it back on gives every subscriber the time back
-- (the owner's choice: "pause and extend").
--
--   cp_app_availability   one row per app that has ever been switched; no row = on.
--   cp_app_downtime       the ledger: each off spell and what switching on extended.
--   cp_app_power_off()    record it off (idempotent: a second call keeps the first time).
--   cp_app_power_on()     record it on and extend, in one transaction, once per spell.
--
-- The console calls the two functions in each database; the billing rule lives here so
-- it is the same everywhere. Never seeded: re-running this file changes no state.
-- Idempotent; safe to re-run.
-- =====================================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS core_platform.cp_app_availability (
    app_id        text        PRIMARY KEY,
    is_on         boolean     NOT NULL DEFAULT true,
    -- What clients are told while it is off ("Back at 14:00 after maintenance").
    message       text,
    off_since     timestamptz,
    -- Set when the app went off because another app sharing its container was
    -- switched off; switching that one on brings this one back too.
    cause_app_id  text,
    changed_at    timestamptz NOT NULL DEFAULT now(),
    changed_by    text,
    CONSTRAINT ck_cp_app_availability_off CHECK (is_on OR off_since IS NOT NULL),
    CONSTRAINT ck_cp_app_availability_message CHECK (message IS NULL OR char_length(message) <= 500)
);

COMMENT ON TABLE core_platform.cp_app_availability IS
    'Apps switched off for everybody from the Deladetech console. No row means on. Written only through cp_app_power_off/on.';

CREATE TABLE IF NOT EXISTS core_platform.cp_app_downtime (
    id                     bigserial   PRIMARY KEY,
    app_id                 text        NOT NULL,
    off_at                 timestamptz NOT NULL,
    on_at                  timestamptz NOT NULL,
    subscriptions_extended integer     NOT NULL DEFAULT 0,
    bundles_extended       integer     NOT NULL DEFAULT 0,
    by_operator            text,
    CONSTRAINT ux_cp_app_downtime_spell UNIQUE (app_id, off_at)
);

COMMENT ON TABLE core_platform.cp_app_downtime IS
    'Each spell an app was switched off, and how many subscriptions and bundles had the time given back.';

-- ----------------------------------------------------------------------- off
CREATE OR REPLACE FUNCTION core_platform.cp_app_power_off(
    p_app_id text, p_message text, p_cause_app_id text, p_by text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, core_platform
AS $$
DECLARE
    v_since timestamptz;
BEGIN
    IF p_app_id IS NULL OR p_app_id !~ '^app-[a-z0-9-]{1,60}$' THEN
        RAISE EXCEPTION 'not an app id: %', p_app_id USING ERRCODE = '22023';
    END IF;
    IF p_app_id = 'app-coreplatform' THEN
        RAISE EXCEPTION 'Core Platform cannot be switched off' USING ERRCODE = '22023';
    END IF;
    INSERT INTO core_platform.cp_app_availability AS a
           (app_id, is_on, message, off_since, cause_app_id, changed_at, changed_by)
    VALUES (p_app_id, false, NULLIF(btrim(p_message), ''), now(), p_cause_app_id, now(), p_by)
    ON CONFLICT (app_id) DO UPDATE
       SET is_on        = false,
           message      = EXCLUDED.message,
           -- Already off: the spell started when it first went off.
           off_since    = CASE WHEN a.is_on THEN now() ELSE a.off_since END,
           cause_app_id = CASE WHEN a.is_on THEN EXCLUDED.cause_app_id ELSE a.cause_app_id END,
           changed_at   = now(),
           changed_by   = EXCLUDED.changed_by
    RETURNING off_since INTO v_since;
    RETURN jsonb_build_object('app_id', p_app_id, 'is_on', false, 'off_since', v_since);
END $$;

-- ------------------------------------------------------------------------ on
CREATE OR REPLACE FUNCTION core_platform.cp_app_power_on(p_app_id text, p_by text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, core_platform
AS $$
DECLARE
    v_row    core_platform.cp_app_availability%ROWTYPE;
    v_now    timestamptz := now();
    v_gap    interval;
    v_subs   integer := 0;
    v_bundles integer := 0;
BEGIN
    SELECT * INTO v_row FROM core_platform.cp_app_availability WHERE app_id = p_app_id FOR UPDATE;
    IF NOT FOUND OR v_row.is_on THEN
        RETURN jsonb_build_object('app_id', p_app_id, 'is_on', true, 'already_on', true,
                                  'subscriptions_extended', 0, 'bundles_extended', 0);
    END IF;
    v_gap := v_now - v_row.off_since;

    -- The audit trigger on cp_app_subscriptions records each change; say why.
    PERFORM set_config('application_name', 'app-power-on:' || p_app_id, true);

    -- Give back the time it was off to every subscription that still had paid time
    -- when it went off (its period had not ended). One that had already lapsed is not
    -- given time it had not paid for. Trials are the tenant's, not the app's: untouched.
    -- updated_by is a cp_users key: an operator id cannot go there, so it is left alone.
    UPDATE core_platform.cp_app_subscriptions
       SET current_period_end = current_period_end + v_gap,
           next_charge_date   = next_charge_date + v_gap
     WHERE app_id = p_app_id
       AND status IN ('ACTIVE', 'PAST_DUE')
       AND COALESCE(delete_status, 'NOT_DELETED') <> 'DELETED'
       AND current_period_end IS NOT NULL
       AND current_period_end > v_row.off_since;
    GET DIAGNOSTICS v_subs = ROW_COUNT;

    -- A bundle the app is in is paid as one: it gets the time back too.
    UPDATE core_platform.cp_bundle_subscriptions b
       SET current_period_end = b.current_period_end + v_gap,
           next_charge_date   = b.next_charge_date + v_gap,
           updated_at         = v_now
     WHERE b.id IN (SELECT s.bundle_subscription_id FROM core_platform.cp_app_subscriptions s
                     WHERE s.app_id = p_app_id AND s.bundle_subscription_id IS NOT NULL)
       AND b.status IN ('ACTIVE', 'PAST_DUE')
       AND b.dissolved_at IS NULL
       AND b.current_period_end IS NOT NULL
       AND b.current_period_end > v_row.off_since;
    GET DIAGNOSTICS v_bundles = ROW_COUNT;

    INSERT INTO core_platform.cp_app_downtime (app_id, off_at, on_at, subscriptions_extended, bundles_extended, by_operator)
    VALUES (p_app_id, v_row.off_since, v_now, v_subs, v_bundles, p_by)
    ON CONFLICT (app_id, off_at) DO NOTHING;

    UPDATE core_platform.cp_app_availability
       SET is_on = true, message = NULL, off_since = NULL, cause_app_id = NULL,
           changed_at = v_now, changed_by = p_by
     WHERE app_id = p_app_id;

    RETURN jsonb_build_object('app_id', p_app_id, 'is_on', true, 'off_for_seconds', extract(epoch FROM v_gap)::bigint,
                              'subscriptions_extended', v_subs, 'bundles_extended', v_bundles);
END $$;

REVOKE ALL ON FUNCTION core_platform.cp_app_power_off(text, text, text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION core_platform.cp_app_power_on(text, text) FROM PUBLIC;

-- Who may switch: the console's own login in this database (the pool), and Core's
-- login (the console reaches a silo's database with Core's per-silo login). Every app
-- may READ whether an app is on; nobody but the functions writes it.
DO $$
DECLARE r text;
BEGIN
    FOR r IN SELECT control_plane.app_logins_here('deladetech')
             UNION SELECT control_plane.app_logins_here('coreplatform') LOOP
        EXECUTE format('GRANT EXECUTE ON FUNCTION core_platform.cp_app_power_off(text, text, text, text) TO %I', r);
        EXECUTE format('GRANT EXECUTE ON FUNCTION core_platform.cp_app_power_on(text, text) TO %I', r);
        EXECUTE format('GRANT SELECT ON core_platform.cp_app_availability, core_platform.cp_app_downtime TO %I', r);
    END LOOP;
    FOR r IN SELECT rolname FROM pg_roles WHERE rolname LIKE 'tvs\_app\_%' LOOP
        EXECUTE format('GRANT SELECT ON core_platform.cp_app_availability TO %I', r);
    END LOOP;
END $$;

-- Invariants.
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM core_platform.cp_app_availability WHERE app_id = 'app-coreplatform' AND NOT is_on) THEN
        RAISE EXCEPTION 'Core Platform is recorded as switched off';
    END IF;
    IF EXISTS (SELECT 1 FROM core_platform.cp_app_availability WHERE NOT is_on AND off_since IS NULL) THEN
        RAISE EXCEPTION 'an app is off with no off_since';
    END IF;
END $$;

COMMIT;
