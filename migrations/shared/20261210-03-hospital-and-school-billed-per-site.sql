-- =====================================================================
-- CloudHams is billed per facility and MyEduGuard per campus
-- ---------------------------------------------------------------------
-- Until now both were billed per deployed Core location. A location is a
-- name a client types, so one location could hide several hospitals or
-- schools: a MyEduGuard school can add any number of campuses under its one
-- location, and the bill did not see them. The owner decided (2026-12-10)
-- that both are charged for what they run, wherever it is:
--
--   CloudHams   the tier price x each facility of the business
--   MyEduGuard  the tier price x each campus of each school of the business
--               (a school with no campus set out counts as one)
--
-- at the same list prices as before (CloudHams 45 / 110 / 220, MyEduGuard
-- 30 / 60 / 120 USD a month; Enterprise a quote), and never below one site a
-- month. A site counts for a month when it existed at any time in it, so
-- removing one before the bill run does not escape that month.
--
-- cp_apps.billing_unit = 'SITE' for both is set in shared/20261022-70, which
-- owns that column and its CHECK. This file adds:
--
-- 1. core_platform.fn_hospital_billable_facilities(tenant, business, from, to)
-- 2. core_platform.fn_sms_billable_campuses(tenant, business, from, to)
--    the ONE counting rule for each. The backend bills
--        max(min_units, sites) x COALESCE(price_override, tier price)
--    per subscription and month (billing_unit.metered_units).
-- 3. The decision, applied ONCE per database (decision_key
--    '2026-12-10-hospital-school-per-site', history rows, source MIGRATION):
--    min_units = 1 on every CloudHams and MyEduGuard tier; prices unchanged.
--    After that the console owns them: a re-run never overwrites it.
--
-- Idempotent; safe to re-run on every deploy.
-- =====================================================================
BEGIN;

-- ---------------------------------------------- 1. CloudHams facilities
-- A facility (hospital, clinic, branch) of the business that existed in the
-- period: created by "to" and not deleted before "from". Drafts count: a
-- facility being set up is already in use.
CREATE OR REPLACE FUNCTION core_platform.fn_hospital_billable_facilities(
    p_tenant_id text, p_bus_id text, p_from date, p_to date)
RETURNS integer
LANGUAGE plpgsql STABLE AS $fn$
DECLARE
    n integer;
BEGIN
    IF to_regclass('hospital.hospital_facilities') IS NULL
       OR p_tenant_id IS NULL OR p_bus_id IS NULL OR p_from IS NULL OR p_to IS NULL THEN
        RETURN 0;
    END IF;
    EXECUTE $q$
        SELECT count(*)::integer FROM hospital.hospital_facilities f
         WHERE f.tenant_id = $1 AND f.bus_id = $2
           AND f.cdatetime::date <= $4
           AND (f.deleted_at IS NULL OR f.deleted_at::date >= $3)
    $q$ INTO n USING p_tenant_id, p_bus_id, p_from, p_to;
    RETURN COALESCE(n, 0);
END
$fn$;

COMMENT ON FUNCTION core_platform.fn_hospital_billable_facilities(text, text, date, date) IS
    'How many CloudHams facilities (tenant, business) is billed for over [from, to]: each that existed at any time in the period, wherever it is. The one counting rule behind per-facility billing (shared/20261210-03).';
GRANT EXECUTE ON FUNCTION core_platform.fn_hospital_billable_facilities(text, text, date, date) TO PUBLIC;

-- ---------------------------------------------- 2. MyEduGuard campuses
-- Each school of the business that existed in the period counts its campuses
-- that existed in it, and at least one: a school that has not set out its
-- campuses is still one site.
CREATE OR REPLACE FUNCTION core_platform.fn_sms_billable_campuses(
    p_tenant_id text, p_bus_id text, p_from date, p_to date)
RETURNS integer
LANGUAGE plpgsql STABLE AS $fn$
DECLARE
    n integer;
BEGIN
    IF to_regclass('sms.sms_profiles') IS NULL
       OR p_tenant_id IS NULL OR p_bus_id IS NULL OR p_from IS NULL OR p_to IS NULL THEN
        RETURN 0;
    END IF;
    IF to_regclass('sms.sms_campuses') IS NULL THEN
        EXECUTE $q$
            SELECT count(*)::integer FROM sms.sms_profiles p
             WHERE p.tenant_id = $1 AND p.bus_id = $2
               AND p.cdatetime::date <= $4
               AND (p.deleted_at IS NULL OR p.deleted_at::date >= $3)
        $q$ INTO n USING p_tenant_id, p_bus_id, p_from, p_to;
        RETURN COALESCE(n, 0);
    END IF;
    EXECUTE $q$
        SELECT COALESCE(sum(GREATEST(1, (
                   SELECT count(*) FROM sms.sms_campuses c
                    WHERE c.profile_id = p.id AND c.tenant_id = p.tenant_id
                      AND c.cdatetime::date <= $4
                      AND (c.archived_at IS NULL OR c.archived_at::date >= $3)))), 0)::integer
          FROM sms.sms_profiles p
         WHERE p.tenant_id = $1 AND p.bus_id = $2
           AND p.cdatetime::date <= $4
           AND (p.deleted_at IS NULL OR p.deleted_at::date >= $3)
    $q$ INTO n USING p_tenant_id, p_bus_id, p_from, p_to;
    RETURN COALESCE(n, 0);
END
$fn$;

COMMENT ON FUNCTION core_platform.fn_sms_billable_campuses(text, text, date, date) IS
    'How many MyEduGuard campuses (tenant, business) is billed for over [from, to]: the campuses of each school that existed at any time in the period, at least one per school, wherever they are. The one counting rule behind per-campus billing (shared/20261210-03).';
GRANT EXECUTE ON FUNCTION core_platform.fn_sms_billable_campuses(text, text, date, date) TO PUBLIC;

-- --------------------------------- 3. the 2026-12-10 decision, once
DO $$
DECLARE
    applied int := 0;
BEGIN
    IF EXISTS (SELECT 1 FROM core_platform.cp_price_list_changes
                WHERE decision_key = '2026-12-10-hospital-school-per-site') THEN
        RAISE NOTICE '20261210-03: the 2026-12-10 per-site decision was applied here already; the console owns it now';
        RETURN;
    END IF;

    INSERT INTO core_platform.cp_price_list_changes
        (kind, config_id, app_id, subscription_id, old_price, new_price, old_rate, new_rate,
         old_max_login_users, new_max_login_users, old_min_units, new_min_units,
         reason, changed_by, source, decision_key)
    SELECT 'APP_TIER', c.id, c.app_id, c.subscription_id,
           c.price, c.price, c.rate, c.rate,
           c.max_login_users, c.max_login_users, c.min_units, 1,
           CASE c.app_id WHEN 'app-hospital'
                THEN 'Owner decision 2026-12-10: CloudHams priced per facility wherever it is, at least one'
                ELSE 'Owner decision 2026-12-10: MyEduGuard priced per campus wherever it is, at least one' END,
           'migration:20261210-03', 'MIGRATION', '2026-12-10-hospital-school-per-site'
      FROM core_platform.cp_app_tier_configs c
     WHERE c.app_id IN ('app-hospital', 'app-sms') AND c.delete_status = 'NOT_DELETED';

    UPDATE core_platform.cp_app_tier_configs c
       SET min_units = 1
     WHERE c.app_id IN ('app-hospital', 'app-sms') AND c.delete_status = 'NOT_DELETED'
       AND c.min_units IS DISTINCT FROM 1;
    GET DIAGNOSTICS applied = ROW_COUNT;

    RAISE NOTICE '20261210-03: recorded the 2026-12-10 per-site decision (% tier row(s) changed here)', applied;
END $$;

-- ----------------------------------------------------------- invariants
DO $$
BEGIN
    IF core_platform.fn_hospital_billable_facilities('-', '-', current_date, current_date) <> 0 THEN
        RAISE EXCEPTION 'fn_hospital_billable_facilities counted facilities of a tenant that does not exist';
    END IF;
    IF core_platform.fn_sms_billable_campuses('-', '-', current_date, current_date) <> 0 THEN
        RAISE EXCEPTION 'fn_sms_billable_campuses counted campuses of a tenant that does not exist';
    END IF;
END $$;

COMMIT;
