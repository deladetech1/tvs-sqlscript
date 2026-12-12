-- =====================================================================
-- Seats and agents bill on the PEAK of the period; allowances scale with
-- what is paid for; free TroveChat only beside money actually collected;
-- shop-floor operators are not seats
-- ---------------------------------------------------------------------
-- The owner's follow-up to the 2026-12-12 price decision ("best practice"),
-- on top of shared/20261212-10 (which now leaves these functions to this
-- file):
--
-- 1. PEAK, NOT THE COUNT AT BILL TIME. core_platform.cp_app_seat_snapshots
--    keeps, per (tenant, business, app, day), the highest seats and agents
--    seen that day. They are recorded by the nightly bill run
--    (fn_snapshot_seats, before it bills), and at every seat-changing write
--    that is cheap to catch: a user placed at an app location
--    (cp_user_locations) and a role assigned (cp_assign_roles, for Help
--    Desk's agents). A period is billed on
--        max(the highest snapshot in it, the count now)
--    -- the count now covers a period with no snapshot yet. Removing users
--    before the bill run does not escape the month.
--
-- 2. ALLOWANCES SCALE WITH WHAT IS PAID FOR. On a SITE or PUPIL app the
--    included users (max_login_users) and the seat maximum (max_seats_total)
--    are per billable site: x CloudHams facilities, x MyEduGuard campuses
--    (fn_app_seat_factor, at least 1). The cap check uses fn_app_seat_limit,
--    the bill fn_app_extra_seats_in.
--
-- 3. TROVECHAT BASIC IS FREE ONLY BESIDE MONEY ACTUALLY COLLECTED. The other
--    app must be ACTIVE or PAST_DUE (in grace); PENDING_PAYMENT and a
--    converting trial do not count. Re-evaluated at every bill run: if the
--    paid app lapses, TroveChat Basic bills from its next period.
--
-- 4. SHOP-FLOOR OPERATORS ARE FREE. On Manufacturing a user whose only
--    Manufacturing role is role-mfg-operator (station sign-ins), directly or
--    through a group, is not a seat.
--
-- Help Desk's definition of an agent stays Help Desk's (20261212-42,
-- fn_helpdesk_agent_count); this file only takes its peak.
--
-- Idempotent; safe to re-run on every deploy.
-- =====================================================================
BEGIN;

-- ------------------------------------------------------- 1. snapshots
CREATE TABLE IF NOT EXISTS core_platform.cp_app_seat_snapshots (
    tenant_id   text NOT NULL,
    business_id text NOT NULL,
    app_id      text NOT NULL,
    snap_date   date NOT NULL,
    seats       integer NOT NULL DEFAULT 0,
    agents      integer NOT NULL DEFAULT 0,
    updated_at  timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, business_id, app_id, snap_date)
);
COMMENT ON TABLE core_platform.cp_app_seat_snapshots IS
    'The highest seats (fn_app_seat_users) and Help Desk agents seen per (tenant, business, app, day). A period bills on its peak (shared/20261212-11).';

DO $$
DECLARE r text;
BEGIN
    IF to_regprocedure('control_plane.app_logins_here(text)') IS NULL THEN
        RETURN;
    END IF;
    FOR r IN SELECT control_plane.app_logins_here('coreplatform') LOOP
        EXECUTE format('GRANT SELECT, INSERT, UPDATE ON core_platform.cp_app_seat_snapshots TO %I', r);
    END LOOP;
    FOR r IN SELECT control_plane.app_logins_here('deladetech') LOOP
        EXECUTE format('GRANT SELECT ON core_platform.cp_app_seat_snapshots TO %I', r);
    END LOOP;
END $$;

-- ------------------------------------------------------- 2. seats now
-- Users with login access to (tenant, business, app), directly or through a
-- group, less automation accounts, the named free accountant, and -- on
-- Manufacturing -- users whose only Manufacturing role is the operator's.
CREATE OR REPLACE FUNCTION core_platform.fn_app_seat_users(
    p_tenant_id text, p_bus_id text, p_app_id text)
RETURNS integer
LANGUAGE plpgsql STABLE AS $fn$
DECLARE
    n integer;
    accountant text;
BEGIN
    IF p_tenant_id IS NULL OR p_bus_id IS NULL OR p_app_id IS NULL THEN
        RETURN 0;
    END IF;
    SELECT s.accountant_user_id INTO accountant
      FROM core_platform.cp_app_subscriptions s
      JOIN core_platform.cp_apps a ON a.id = s.app_id AND a.free_accountant_seat
     WHERE s.tenant_id = p_tenant_id AND s.business_id = p_bus_id AND s.app_id = p_app_id
       AND s.delete_status = 'NOT_DELETED' AND s.accountant_user_id IS NOT NULL
     ORDER BY s.cdatetime DESC NULLS LAST
     LIMIT 1;
    WITH ba AS (
        SELECT id FROM core_platform.cp_business_apps
         WHERE tenant_id = p_tenant_id AND bus_id = p_bus_id AND app_id = p_app_id
           AND is_active = true AND delete_status = 'NOT_DELETED'
    ), users AS (
        SELECT ul.user_id
          FROM core_platform.cp_user_locations ul
          JOIN core_platform.cp_business_app_locations bal
            ON ul.bus_app_loc_id = bal.id AND ul.tenant_id = bal.tenant_id
         WHERE ul.tenant_id = p_tenant_id AND bal.business_app_id IN (SELECT id FROM ba)
           AND ul.is_active = true AND ul.delete_status = 'NOT_DELETED'
           AND bal.is_active = true AND bal.delete_status = 'NOT_DELETED'
        UNION
        SELECT ug.user_id
          FROM core_platform.cp_group_locations gl
          JOIN core_platform.cp_business_app_locations bal
            ON gl.bus_app_loc_id = bal.id AND gl.tenant_id = bal.tenant_id
          JOIN core_platform.cp_user_groups ug
            ON ug.group_id = gl.group_id AND ug.tenant_id = gl.tenant_id
         WHERE gl.tenant_id = p_tenant_id AND bal.business_app_id IN (SELECT id FROM ba)
           AND gl.is_active = true AND gl.delete_status = 'NOT_DELETED'
           AND bal.is_active = true AND bal.delete_status = 'NOT_DELETED'
           AND ug.is_active = true AND ug.delete_status = 'NOT_DELETED'
    ), mfg_roles AS (
        -- each user's Manufacturing roles, directly or through a group
        SELECT ar.user_id, ar.role_id FROM core_platform.cp_assign_roles ar
         WHERE p_app_id = 'app-mfg' AND ar.tenant_id = p_tenant_id
           AND ar.is_active AND ar.delete_status = 'NOT_DELETED' AND ar.user_id IS NOT NULL
           AND (ar.role_id LIKE 'role-mfg-%' OR ar.role_id = 'role-subscribed-app-mfg-admin')
        UNION
        SELECT ug.user_id, ar.role_id FROM core_platform.cp_assign_roles ar
          JOIN core_platform.cp_user_groups ug
            ON ug.group_id = ar.group_id AND ug.tenant_id = ar.tenant_id
           AND ug.is_active AND ug.delete_status = 'NOT_DELETED'
         WHERE p_app_id = 'app-mfg' AND ar.tenant_id = p_tenant_id
           AND ar.is_active AND ar.delete_status = 'NOT_DELETED'
           AND (ar.role_id LIKE 'role-mfg-%' OR ar.role_id = 'role-subscribed-app-mfg-admin')
    ), operators_only AS (
        SELECT user_id FROM mfg_roles GROUP BY user_id
        HAVING bool_and(role_id = 'role-mfg-operator')
    )
    SELECT count(*)::integer INTO n
      FROM users x
     WHERE x.user_id IS NOT NULL
       AND x.user_id IS DISTINCT FROM accountant
       AND x.user_id NOT IN (SELECT user_id FROM operators_only WHERE user_id IS NOT NULL)
       AND NOT EXISTS (SELECT 1 FROM core_platform.cp_users au
                        WHERE au.tenant_id = p_tenant_id AND au.id = x.user_id
                          AND coalesce((to_jsonb(au) ->> 'is_automation')::boolean, false));
    RETURN COALESCE(n, 0);
END
$fn$;
COMMENT ON FUNCTION core_platform.fn_app_seat_users(text, text, text) IS
    'Seats (tenant, business, app) holds now: users with login access, directly or through a group, less automation accounts, the free accountant seat and Manufacturing''s operator-only users (station sign-ins are free). Snapshotted daily for the peak (shared/20261212-11).';
GRANT EXECUTE ON FUNCTION core_platform.fn_app_seat_users(text, text, text) TO PUBLIC;

-- How many times a plan's user allowances apply: the billable sites of a
-- SITE or PUPIL app (CloudHams facilities, MyEduGuard campuses), at least 1;
-- 1 for every other app.
CREATE OR REPLACE FUNCTION core_platform.fn_app_seat_factor(
    p_tenant_id text, p_bus_id text, p_app_id text, p_from date, p_to date)
RETURNS integer
LANGUAGE plpgsql STABLE AS $fn$
DECLARE
    unit text;
    n integer := 1;
BEGIN
    SELECT billing_unit INTO unit FROM core_platform.cp_apps WHERE id = p_app_id;
    IF unit NOT IN ('SITE', 'PUPIL') THEN
        RETURN 1;
    END IF;
    IF p_app_id = 'app-hospital'
       AND to_regprocedure('core_platform.fn_hospital_billable_facilities(text,text,date,date)') IS NOT NULL THEN
        EXECUTE 'SELECT core_platform.fn_hospital_billable_facilities($1, $2, $3, $4)'
           INTO n USING p_tenant_id, p_bus_id, p_from, p_to;
    ELSIF p_app_id = 'app-sms'
       AND to_regprocedure('core_platform.fn_sms_billable_campuses(text,text,date,date)') IS NOT NULL THEN
        EXECUTE 'SELECT core_platform.fn_sms_billable_campuses($1, $2, $3, $4)'
           INTO n USING p_tenant_id, p_bus_id, p_from, p_to;
    END IF;
    RETURN GREATEST(COALESCE(n, 1), 1);
END
$fn$;
COMMENT ON FUNCTION core_platform.fn_app_seat_factor(text, text, text, date, date) IS
    'The multiplier of a plan''s included users and seat maximum for (tenant, business, app): billable facilities (CloudHams) or campuses (MyEduGuard), at least 1; 1 for other apps (shared/20261212-11).';
GRANT EXECUTE ON FUNCTION core_platform.fn_app_seat_factor(text, text, text, date, date) TO PUBLIC;

-- ------------------------------------------------------- 3. Help Desk agents now
-- The tenant's agents (Help Desk's own count, 20261212-42, looked up when
-- called) on its oldest live Help Desk subscription; 0 on any other.
CREATE OR REPLACE FUNCTION core_platform.fn_helpdesk_current_agents(p_tenant_id text, p_bus_id text)
RETURNS integer
LANGUAGE plpgsql STABLE AS $fn$
DECLARE
    carrier text;
    n integer;
BEGIN
    IF p_tenant_id IS NULL OR p_bus_id IS NULL THEN
        RETURN 0;
    END IF;
    SELECT s.business_id INTO carrier
      FROM core_platform.cp_app_subscriptions s
     WHERE s.tenant_id = p_tenant_id AND s.app_id = 'app-helpdesk'
       AND s.delete_status = 'NOT_DELETED'
       AND s.status IN ('ACTIVE', 'PAST_DUE', 'PENDING_PAYMENT', 'TRIALING')
     ORDER BY (s.status IN ('ACTIVE', 'PAST_DUE', 'PENDING_PAYMENT')) DESC,
              s.cdatetime ASC NULLS LAST, s.id ASC
     LIMIT 1;
    IF carrier IS NOT NULL AND carrier <> p_bus_id THEN
        RETURN 0;
    END IF;
    IF to_regprocedure('core_platform.fn_helpdesk_agent_count(text)') IS NULL THEN
        RETURN 0;
    END IF;
    EXECUTE 'SELECT core_platform.fn_helpdesk_agent_count($1)' INTO n USING p_tenant_id;
    RETURN COALESCE(n, 0);
END
$fn$;
GRANT EXECUTE ON FUNCTION core_platform.fn_helpdesk_current_agents(text, text) TO PUBLIC;

-- ------------------------------------------------------- 4. recording the peak
-- Today's snapshot for (tenant, business, app): the higher of what is stored
-- and the count now. SECURITY DEFINER so a trigger fired by any login can
-- write it.
CREATE OR REPLACE FUNCTION core_platform.fn_record_seat_snapshot(
    p_tenant_id text, p_bus_id text, p_app_id text)
RETURNS void
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE
    s integer;
    a integer := 0;
BEGIN
    IF p_tenant_id IS NULL OR p_bus_id IS NULL OR p_app_id IS NULL THEN
        RETURN;
    END IF;
    s := core_platform.fn_app_seat_users(p_tenant_id, p_bus_id, p_app_id);
    IF EXISTS (SELECT 1 FROM core_platform.cp_apps WHERE id = p_app_id AND billing_unit = 'AGENT') THEN
        a := core_platform.fn_helpdesk_current_agents(p_tenant_id, p_bus_id);
    END IF;
    INSERT INTO core_platform.cp_app_seat_snapshots AS x
        (tenant_id, business_id, app_id, snap_date, seats, agents, updated_at)
    VALUES (p_tenant_id, p_bus_id, p_app_id, current_date, s, a, now())
    ON CONFLICT (tenant_id, business_id, app_id, snap_date)
    DO UPDATE SET seats = GREATEST(x.seats, EXCLUDED.seats),
                  agents = GREATEST(x.agents, EXCLUDED.agents),
                  updated_at = now();
END
$fn$;
GRANT EXECUTE ON FUNCTION core_platform.fn_record_seat_snapshot(text, text, text) TO PUBLIC;

-- Today's seats set back to the count now -- for a change that lowers the
-- seats without anybody losing access (naming the free accountant). Earlier
-- days keep their peak.
CREATE OR REPLACE FUNCTION core_platform.fn_reset_seat_snapshot_today(
    p_tenant_id text, p_bus_id text, p_app_id text)
RETURNS void
LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
    UPDATE core_platform.cp_app_seat_snapshots
       SET seats = core_platform.fn_app_seat_users(p_tenant_id, p_bus_id, p_app_id), updated_at = now()
     WHERE tenant_id = p_tenant_id AND business_id = p_bus_id AND app_id = p_app_id
       AND snap_date = current_date
$fn$;
GRANT EXECUTE ON FUNCTION core_platform.fn_reset_seat_snapshot_today(text, text, text) TO PUBLIC;

-- Every live per-business subscription's snapshot for today. Run by the
-- nightly bill run before it bills. Returns how many were recorded.
CREATE OR REPLACE FUNCTION core_platform.fn_snapshot_seats()
RETURNS integer
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE
    r record;
    n integer := 0;
BEGIN
    FOR r IN
        SELECT DISTINCT s.tenant_id, s.business_id, s.app_id
          FROM core_platform.cp_app_subscriptions s
          JOIN core_platform.cp_apps a ON a.id = s.app_id
         WHERE s.delete_status = 'NOT_DELETED'
           AND s.status IN ('ACTIVE', 'PAST_DUE', 'PENDING_PAYMENT', 'TRIALING')
           AND a.billing_unit IN ('BUSINESS', 'EMPLOYEE', 'UNIT', 'SITE', 'AGENT', 'PUPIL')
    LOOP
        PERFORM core_platform.fn_record_seat_snapshot(r.tenant_id, r.business_id, r.app_id);
        n := n + 1;
    END LOOP;
    RETURN n;
END
$fn$;
COMMENT ON FUNCTION core_platform.fn_snapshot_seats() IS
    'Records today''s seats and agents for every live per-business subscription (the nightly bill run calls it first). Shared/20261212-11.';
GRANT EXECUTE ON FUNCTION core_platform.fn_snapshot_seats() TO PUBLIC;

-- At the writes: a user placed at an app location, a role assigned. Never
-- the reason a write fails.
CREATE OR REPLACE FUNCTION core_platform.fn_seat_snapshot_on_user_location()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $fn$
BEGIN
    BEGIN
        IF NEW.bus_id IS NOT NULL AND NEW.app_id IS NOT NULL THEN
            PERFORM core_platform.fn_record_seat_snapshot(NEW.tenant_id, NEW.bus_id, NEW.app_id);
        END IF;
    EXCEPTION WHEN OTHERS THEN
        NULL;
    END;
    RETURN NULL;
END
$fn$;

CREATE OR REPLACE FUNCTION core_platform.fn_seat_snapshot_on_role()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE
    r record;
BEGIN
    BEGIN
        IF NEW.role_id LIKE 'role-helpdesk-%' OR NEW.role_id = 'role-subscribed-app-helpdesk-admin' THEN
            FOR r IN SELECT DISTINCT s.business_id FROM core_platform.cp_app_subscriptions s
                      WHERE s.tenant_id = NEW.tenant_id AND s.app_id = 'app-helpdesk'
                        AND s.delete_status = 'NOT_DELETED'
            LOOP
                PERFORM core_platform.fn_record_seat_snapshot(NEW.tenant_id, r.business_id, 'app-helpdesk');
            END LOOP;
        END IF;
    EXCEPTION WHEN OTHERS THEN
        NULL;
    END;
    RETURN NULL;
END
$fn$;

DROP TRIGGER IF EXISTS trg_cp_user_locations_seat_snapshot ON core_platform.cp_user_locations;
CREATE TRIGGER trg_cp_user_locations_seat_snapshot
    AFTER INSERT OR UPDATE OF is_active, delete_status ON core_platform.cp_user_locations
    FOR EACH ROW EXECUTE FUNCTION core_platform.fn_seat_snapshot_on_user_location();
DROP TRIGGER IF EXISTS trg_cp_assign_roles_seat_snapshot ON core_platform.cp_assign_roles;
CREATE TRIGGER trg_cp_assign_roles_seat_snapshot
    AFTER INSERT ON core_platform.cp_assign_roles
    FOR EACH ROW EXECUTE FUNCTION core_platform.fn_seat_snapshot_on_role();

-- ------------------------------------------------------- 5. the peak, billed
-- Seats billed for [from, to]: the highest snapshot in it and the count now
-- (the count now alone when nothing was recorded).
CREATE OR REPLACE FUNCTION core_platform.fn_app_peak_seats(
    p_tenant_id text, p_bus_id text, p_app_id text, p_from date, p_to date)
RETURNS integer
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
    SELECT GREATEST(
        COALESCE((SELECT max(x.seats) FROM core_platform.cp_app_seat_snapshots x
                   WHERE x.tenant_id = p_tenant_id AND x.business_id = p_bus_id
                     AND x.app_id = p_app_id AND x.snap_date BETWEEN p_from AND p_to), 0),
        core_platform.fn_app_seat_users(p_tenant_id, p_bus_id, p_app_id))
$fn$;
GRANT EXECUTE ON FUNCTION core_platform.fn_app_peak_seats(text, text, text, date, date) TO PUBLIC;

-- Billed extra seats of (tenant, business, app) on plan p_plan_id for
-- [from, to]: the peak above the included users x the seat factor, when the
-- plan sells extra seats; 0 otherwise.
CREATE OR REPLACE FUNCTION core_platform.fn_app_extra_seats_in(
    p_tenant_id text, p_bus_id text, p_app_id text, p_plan_id text, p_from date, p_to date)
RETURNS integer
LANGUAGE sql STABLE AS $fn$
    SELECT COALESCE((
        SELECT GREATEST(core_platform.fn_app_peak_seats(p_tenant_id, p_bus_id, p_app_id, p_from, p_to)
                        - c.max_login_users
                          * core_platform.fn_app_seat_factor(p_tenant_id, p_bus_id, p_app_id, p_from, p_to), 0)
          FROM core_platform.cp_app_tier_configs c
         WHERE c.app_id = p_app_id AND c.subscription_id = p_plan_id
           AND c.is_active = true AND c.delete_status = 'NOT_DELETED'
           AND c.extra_seat_price IS NOT NULL AND c.max_login_users IS NOT NULL
         ORDER BY c.cdatetime DESC NULLS LAST
         LIMIT 1), 0)
$fn$;
GRANT EXECUTE ON FUNCTION core_platform.fn_app_extra_seats_in(text, text, text, text, date, date) TO PUBLIC;

-- The same for this calendar month (the shape 20261212-10 published; the
-- console and the bundle line call it).
CREATE OR REPLACE FUNCTION core_platform.fn_app_extra_seats(
    p_tenant_id text, p_bus_id text, p_app_id text, p_plan_id text)
RETURNS integer
LANGUAGE sql STABLE AS $fn$
    SELECT core_platform.fn_app_extra_seats_in(p_tenant_id, p_bus_id, p_app_id, p_plan_id,
               date_trunc('month', current_date)::date,
               (date_trunc('month', current_date) + interval '1 month - 1 day')::date)
$fn$;
COMMENT ON FUNCTION core_platform.fn_app_extra_seats(text, text, text, text) IS
    'Billed extra seats of (tenant, business, app) on plan p_plan_id this month: the peak (fn_app_peak_seats) above max_login_users x fn_app_seat_factor when the plan sells extra seats, else 0 (shared/20261212-11).';
GRANT EXECUTE ON FUNCTION core_platform.fn_app_extra_seats(text, text, text, text) TO PUBLIC;

-- The most seats (tenant, business, app) may hold on plan p_plan_id now,
-- NULL for no limit: the included users (no seats sold) or the seat maximum
-- (never below the included users), each x the seat factor.
CREATE OR REPLACE FUNCTION core_platform.fn_app_seat_limit(
    p_tenant_id text, p_bus_id text, p_app_id text, p_plan_id text)
RETURNS integer
LANGUAGE sql STABLE AS $fn$
    SELECT CASE
             WHEN c.max_login_users IS NULL THEN NULL
             WHEN c.extra_seat_price IS NULL THEN c.max_login_users * f.k
             WHEN c.max_seats_total IS NULL THEN NULL
             ELSE GREATEST(c.max_seats_total, c.max_login_users) * f.k END
      FROM core_platform.cp_app_tier_configs c
     CROSS JOIN LATERAL (SELECT core_platform.fn_app_seat_factor(p_tenant_id, p_bus_id, p_app_id,
                                 date_trunc('month', current_date)::date,
                                 (date_trunc('month', current_date) + interval '1 month - 1 day')::date) AS k) f
     WHERE c.app_id = p_app_id AND c.subscription_id = p_plan_id
       AND c.is_active = true AND c.delete_status = 'NOT_DELETED'
     ORDER BY c.cdatetime DESC NULLS LAST
     LIMIT 1
$fn$;
GRANT EXECUTE ON FUNCTION core_platform.fn_app_seat_limit(text, text, text, text) TO PUBLIC;

-- Help Desk agents billed for [from, to]: the peak of the daily agent count
-- and the count now, on the oldest live subscription (others 0).
CREATE OR REPLACE FUNCTION core_platform.fn_helpdesk_billable_agents(
    p_tenant_id text, p_bus_id text, p_from date, p_to date)
RETURNS integer
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE
    now_n integer;
    peak integer;
BEGIN
    now_n := core_platform.fn_helpdesk_current_agents(p_tenant_id, p_bus_id);
    SELECT max(x.agents) INTO peak FROM core_platform.cp_app_seat_snapshots x
     WHERE x.tenant_id = p_tenant_id AND x.business_id = p_bus_id
       AND x.app_id = 'app-helpdesk' AND x.snap_date BETWEEN p_from AND p_to;
    -- a business that does not carry the agents now bills none, whatever it
    -- recorded while it did
    IF now_n = 0 AND EXISTS (
        SELECT 1 FROM core_platform.cp_app_subscriptions s
         WHERE s.tenant_id = p_tenant_id AND s.app_id = 'app-helpdesk'
           AND s.business_id <> p_bus_id AND s.delete_status = 'NOT_DELETED'
           AND core_platform.fn_helpdesk_current_agents(p_tenant_id, s.business_id) > 0) THEN
        RETURN 0;
    END IF;
    RETURN GREATEST(COALESCE(peak, 0), COALESCE(now_n, 0));
END
$fn$;
COMMENT ON FUNCTION core_platform.fn_helpdesk_billable_agents(text, text, date, date) IS
    'Help Desk agents (tenant, business) is billed for over [from, to]: the peak of the daily agent count (cp_app_seat_snapshots) and the count now (fn_helpdesk_agent_count, 20261212-42), on the tenant''s oldest live Help Desk subscription (shared/20261212-11).';
GRANT EXECUTE ON FUNCTION core_platform.fn_helpdesk_billable_agents(text, text, date, date) TO PUBLIC;

-- ------------------------------------------------------- 6. free TroveChat
CREATE OR REPLACE FUNCTION core_platform.fn_business_has_paid_app(
    p_tenant_id text, p_bus_id text, p_except_app_id text)
RETURNS boolean
LANGUAGE sql STABLE AS $fn$
    SELECT EXISTS (
        SELECT 1
          FROM core_platform.cp_app_subscriptions s
          JOIN core_platform.cp_app_tier_configs c
            ON c.app_id = s.app_id AND c.subscription_id = s.shared_subscription_id
           AND c.is_active = true AND c.delete_status = 'NOT_DELETED'
         WHERE s.tenant_id = p_tenant_id AND s.business_id = p_bus_id
           AND s.app_id IS DISTINCT FROM p_except_app_id
           AND s.delete_status = 'NOT_DELETED'
           AND s.status IN ('ACTIVE', 'PAST_DUE')
           AND COALESCE(s.price_override, c.price, 0) > 0
           AND NOT c.free_with_paid_app)
$fn$;
COMMENT ON FUNCTION core_platform.fn_business_has_paid_app(text, text, text) IS
    'True when (tenant, business) holds another app it is actually paying for: ACTIVE or PAST_DUE (in grace), at a price above 0, not itself free on the free_with_paid_app rule. PENDING_PAYMENT and trials do not count (shared/20261212-11).';
GRANT EXECUTE ON FUNCTION core_platform.fn_business_has_paid_app(text, text, text) TO PUBLIC;

-- ----------------------------------------------------------- invariants
DO $$
BEGIN
    IF core_platform.fn_app_seat_users('-', '-', '-') <> 0
       OR core_platform.fn_app_peak_seats('-', '-', '-', current_date, current_date) <> 0
       OR core_platform.fn_app_extra_seats('-', '-', '-', '-') <> 0 THEN
        RAISE EXCEPTION 'the seat functions counted seats of a tenant that does not exist';
    END IF;
    IF core_platform.fn_helpdesk_billable_agents('-', '-', current_date, current_date) <> 0 THEN
        RAISE EXCEPTION 'fn_helpdesk_billable_agents counted agents of a tenant that does not exist';
    END IF;
    IF core_platform.fn_business_has_paid_app('-', '-', '-') THEN
        RAISE EXCEPTION 'fn_business_has_paid_app found a paid app for a tenant that does not exist';
    END IF;
    IF core_platform.fn_app_seat_factor('-', '-', 'app-crm', current_date, current_date) <> 1 THEN
        RAISE EXCEPTION 'fn_app_seat_factor is not 1 for a per-business app';
    END IF;
END $$;

COMMIT;
