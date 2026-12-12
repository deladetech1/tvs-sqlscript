-- =====================================================================
-- Extra seats, Help Desk per agent, MyEduGuard per pupil, TroveChat Basic
-- free beside a paid app, ZelosHR volume discount
-- ---------------------------------------------------------------------
-- The owner approved the 2026-12-12 price proposal ("apply this changes to
-- all this apps now"). This file is the SCHEMA half of it and the values of
-- the columns it adds; the list prices and seat caps themselves are
-- 20261212-20 (decision_key '2026-12-12-market-prices'), which sorts after
-- this one.
--
-- 1. Extra seats. A plan includes cp_app_tier_configs.max_login_users users.
--    When extra_seat_price is set, a business may go past that, one seat at
--    a time, up to max_seats_total (NULL = no maximum), and each seat past
--    the included ones costs extra_seat_price USD a month, billed on the
--    subscription's own line ("All locations + 2 extra seats"). When
--    extra_seat_price is NULL the included users are a hard cap, as before.
--    A seat is a user with login access to (business, app) -- directly or
--    through a group -- that is not an automation account:
--    core_platform.fn_app_seat_users is the ONE count, used by the bill and
--    by the cap check alike.
--
--    Accounting: one free seat for the client's accountant. cp_apps.
--    free_accountant_seat says the app has one; cp_app_subscriptions.
--    accountant_user_id names the user (one per business subscription), and
--    that user is not counted as a seat.
--
-- 2. Help Desk is billed per AGENT (cp_apps.billing_unit = 'AGENT', CHECK in
--    20261022-70): the tier price includes included_units agents, each agent
--    above that costs extra_unit_price, and a plan may hold at most max_units
--    agents (NULL = no maximum).
--
--    THE DEFINITION OF AN AGENT is Help Desk's own, owned by shared/20261212-42
--    (core_platform.fn_helpdesk_agent_roles / fn_helpdesk_agent_ids /
--    fn_helpdesk_agent_count), which Help Desk enforces max_units with and
--    this bill counts with -- one list, never restated here:
--
--        an ACTIVE user (cp_users not deleted, is_active, not an automation
--        account) holding a Help Desk role that works tickets (the admin,
--        service manager, agent and collaborator roles -- the app's own
--        GET /agents list), directly or through a group.
--
--    Requesters, viewers and portal customers are not agents: free and
--    unlimited. Roles are the TENANT's, not a business's, so a tenant's agents
--    are billed once: on its oldest live Help Desk subscription (ACTIVE,
--    PAST_DUE or PENDING_PAYMENT; else the oldest TRIALING), the same rule
--    as ZelosHR's employees. Role rows carry no history, so the count is the
--    agents at the time of the bill run.
--    core_platform.fn_helpdesk_billable_agents(tenant, business, from, to).
--
-- 3. MyEduGuard is billed per PUPIL (billing_unit 'PUPIL'): price x the
--    pupils on roll at any time in the month, never below site_minimum USD x
--    the campuses (fn_sms_billable_campuses, 20261210-03). Archiving or
--    withdrawing a pupil before the bill run does not take them out of that
--    month. core_platform.fn_sms_billable_pupils(tenant, business, from, to).
--
-- 4. TroveChat Basic is free when the business holds another live, paid app
--    subscription: cp_app_tier_configs.free_with_paid_app on the plan, and
--    core_platform.fn_business_has_paid_app(tenant, business, app) the ONE
--    test (another app, ACTIVE / PAST_DUE / PENDING_PAYMENT -- or TRIALING
--    whose tenant's trial has ended, i.e. being converted now -- at a price
--    above 0, and not itself free on that rule).
--
-- 5. ZelosHR: 25% off each employee above 250 (cp_apps.volume_threshold /
--    volume_discount, 20261026-11, now read for EMPLOYEE apps too).
--
-- 6. cp_price_list_changes.old_terms / new_terms (jsonb): the console's
--    history of the new columns.
--
-- 7. The values, applied ONCE per database (decision_key
--    '2026-12-12-seats-and-units', history rows, source MIGRATION). After
--    that the console owns them: a re-run never overwrites a later edit.
--
-- Idempotent; safe to re-run on every deploy.
-- =====================================================================
BEGIN;

-- ------------------------------------------------------------ 1. columns
ALTER TABLE core_platform.cp_app_tier_configs
    ADD COLUMN IF NOT EXISTS extra_seat_price   numeric(12,2) NULL,
    ADD COLUMN IF NOT EXISTS max_seats_total    integer       NULL,
    ADD COLUMN IF NOT EXISTS included_units     integer       NULL,
    ADD COLUMN IF NOT EXISTS extra_unit_price   numeric(12,2) NULL,
    ADD COLUMN IF NOT EXISTS max_units          integer       NULL,
    ADD COLUMN IF NOT EXISTS site_minimum       numeric(12,2) NULL,
    ADD COLUMN IF NOT EXISTS free_with_paid_app boolean       NOT NULL DEFAULT false;

ALTER TABLE core_platform.cp_app_tier_configs DROP CONSTRAINT IF EXISTS ck_cp_atc_seat_terms;
ALTER TABLE core_platform.cp_app_tier_configs
    ADD CONSTRAINT ck_cp_atc_seat_terms CHECK (
        (extra_seat_price IS NULL OR extra_seat_price >= 0)
        AND (max_seats_total IS NULL OR max_seats_total >= 0)
        AND (included_units IS NULL OR included_units >= 0)
        AND (extra_unit_price IS NULL OR extra_unit_price >= 0)
        AND (max_units IS NULL OR max_units >= 0)
        AND (site_minimum IS NULL OR site_minimum >= 0));

COMMENT ON COLUMN core_platform.cp_app_tier_configs.extra_seat_price IS
    'USD a month for each seat above max_login_users. NULL = no extra seats sold: max_login_users is a hard cap. Billed on the subscription line (shared/20261212-10).';
COMMENT ON COLUMN core_platform.cp_app_tier_configs.max_seats_total IS
    'The most seats (included + extra) a business may hold on this plan when extra_seat_price is set. NULL = no maximum.';
COMMENT ON COLUMN core_platform.cp_app_tier_configs.included_units IS
    'An AGENT app (Help Desk): agents included in the price.';
COMMENT ON COLUMN core_platform.cp_app_tier_configs.extra_unit_price IS
    'An AGENT app: USD a month for each agent above included_units.';
COMMENT ON COLUMN core_platform.cp_app_tier_configs.max_units IS
    'An AGENT app: the most agents the plan allows. NULL = no maximum. Enforced by Help Desk (shared/20261212-42).';
COMMENT ON COLUMN core_platform.cp_app_tier_configs.site_minimum IS
    'A PUPIL app (MyEduGuard): the monthly minimum in USD per campus. The bill is max(site_minimum x campuses, price x pupils).';
COMMENT ON COLUMN core_platform.cp_app_tier_configs.free_with_paid_app IS
    'This plan costs nothing while the business holds another live paid app (fn_business_has_paid_app). TroveChat Basic since 2026-12-12.';

ALTER TABLE core_platform.cp_apps
    ADD COLUMN IF NOT EXISTS free_accountant_seat boolean NOT NULL DEFAULT false;
COMMENT ON COLUMN core_platform.cp_apps.free_accountant_seat IS
    'The app gives each business one free seat for its accountant (cp_app_subscriptions.accountant_user_id), not counted toward the seat cap or billed. Accounting since 2026-12-12.';

ALTER TABLE core_platform.cp_app_subscriptions
    ADD COLUMN IF NOT EXISTS accountant_user_id text NULL;
COMMENT ON COLUMN core_platform.cp_app_subscriptions.accountant_user_id IS
    'The business''s accountant on an app with cp_apps.free_accountant_seat: this user''s seat is free and not counted (fn_app_seat_users). NULL = none named.';

ALTER TABLE core_platform.cp_price_list_changes
    ADD COLUMN IF NOT EXISTS old_terms jsonb NULL,
    ADD COLUMN IF NOT EXISTS new_terms jsonb NULL;
COMMENT ON COLUMN core_platform.cp_price_list_changes.old_terms IS
    'APP_TIER: extra_seat_price, max_seats_total, included_units, extra_unit_price, max_units, site_minimum, free_with_paid_app before the change (shared/20261212-10).';

COMMENT ON COLUMN core_platform.cp_apps.volume_threshold IS
    'Volume rule. UNIT apps (HMS): rooms beyond this many cost (1 - volume_discount) of the room price. EMPLOYEE apps (ZelosHR): employees beyond this many cost (1 - volume_discount) of the employee price. NULL = no volume rule. Owned by the Deladetech console after it is first set.';

-- --------------------------------------------------------- 2. functions
-- The seats of (tenant, business, app): users with login access, directly
-- (cp_user_locations) or through a group (cp_group_locations ->
-- cp_user_groups), less automation accounts and the named accountant of an
-- app with a free accountant seat. The same count as the backend's
-- subscription_limits._effective_user_ids_for_business_app.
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
    )
    SELECT count(*)::integer INTO n
      FROM users x
     WHERE x.user_id IS NOT NULL
       AND x.user_id IS DISTINCT FROM accountant
       AND NOT EXISTS (SELECT 1 FROM core_platform.cp_users au
                        WHERE au.tenant_id = p_tenant_id AND au.id = x.user_id
                          AND coalesce((to_jsonb(au) ->> 'is_automation')::boolean, false));
    RETURN COALESCE(n, 0);
END
$fn$;
COMMENT ON FUNCTION core_platform.fn_app_seat_users(text, text, text) IS
    'Seats (tenant, business, app) holds now: users with login access, directly or through a group, less automation accounts and the free accountant seat. The one count behind the seat cap and extra-seat billing (shared/20261212-10).';
GRANT EXECUTE ON FUNCTION core_platform.fn_app_seat_users(text, text, text) TO PUBLIC;

-- Seats above the plan's included users that are billed: 0 when the plan
-- sells no extra seats (extra_seat_price NULL) or has no cap.
CREATE OR REPLACE FUNCTION core_platform.fn_app_extra_seats(
    p_tenant_id text, p_bus_id text, p_app_id text, p_plan_id text)
RETURNS integer
LANGUAGE sql STABLE AS $fn$
    SELECT COALESCE((
        SELECT GREATEST(core_platform.fn_app_seat_users(p_tenant_id, p_bus_id, p_app_id)
                        - c.max_login_users, 0)
          FROM core_platform.cp_app_tier_configs c
         WHERE c.app_id = p_app_id AND c.subscription_id = p_plan_id
           AND c.is_active = true AND c.delete_status = 'NOT_DELETED'
           AND c.extra_seat_price IS NOT NULL AND c.max_login_users IS NOT NULL
         ORDER BY c.cdatetime DESC NULLS LAST
         LIMIT 1), 0)
$fn$;
COMMENT ON FUNCTION core_platform.fn_app_extra_seats(text, text, text, text) IS
    'Billed extra seats of (tenant, business, app) on plan p_plan_id: seats above max_login_users when the plan sells extra seats, else 0 (shared/20261212-10).';
GRANT EXECUTE ON FUNCTION core_platform.fn_app_extra_seats(text, text, text, text) TO PUBLIC;

-- Billed agents of (tenant, business) for [from, to]: the tenant's agents,
-- on its oldest live Help Desk subscription only (others count 0).
CREATE OR REPLACE FUNCTION core_platform.fn_helpdesk_billable_agents(
    p_tenant_id text, p_bus_id text, p_from date, p_to date)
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
    -- Help Desk's own count (shared/20261212-42, which sorts after this file:
    -- looked up when called, so a fresh database creates this one first).
    IF to_regprocedure('core_platform.fn_helpdesk_agent_count(text)') IS NULL THEN
        RETURN 0;
    END IF;
    EXECUTE 'SELECT core_platform.fn_helpdesk_agent_count($1)' INTO n USING p_tenant_id;
    RETURN COALESCE(n, 0);
END
$fn$;
COMMENT ON FUNCTION core_platform.fn_helpdesk_billable_agents(text, text, date, date) IS
    'Help Desk agents (tenant, business) is billed for: the tenant''s agents (fn_helpdesk_agent_count, shared/20261212-42) on its oldest live Help Desk subscription, 0 on any other. Counted at the bill run; from/to kept for the metered shape (shared/20261212-10).';
GRANT EXECUTE ON FUNCTION core_platform.fn_helpdesk_billable_agents(text, text, date, date) TO PUBLIC;

-- MyEduGuard pupils on roll at any time in [from, to]: admitted by "to",
-- and active or left on/after "from". A school (profile) deleted before the
-- period does not count.
CREATE OR REPLACE FUNCTION core_platform.fn_sms_billable_pupils(
    p_tenant_id text, p_bus_id text, p_from date, p_to date)
RETURNS integer
LANGUAGE plpgsql STABLE AS $fn$
DECLARE
    n integer;
BEGIN
    IF to_regclass('sms.sms_students') IS NULL OR to_regclass('sms.sms_profiles') IS NULL
       OR p_tenant_id IS NULL OR p_bus_id IS NULL OR p_from IS NULL OR p_to IS NULL THEN
        RETURN 0;
    END IF;
    EXECUTE $q$
        SELECT count(*)::integer
          FROM sms.sms_students x
          JOIN sms.sms_profiles p ON p.id = x.profile_id AND p.tenant_id = x.tenant_id
         WHERE x.tenant_id = $1 AND x.bus_id = $2
           AND COALESCE(x.admitted_on, x.cdatetime::date) <= $4
           AND (x.status = 'active'
                OR COALESCE((to_jsonb(x) ->> 'left_on')::date, x.updated_at::date, x.cdatetime::date) >= $3)
           AND (p.deleted_at IS NULL OR p.deleted_at::date >= $3)
    $q$ INTO n USING p_tenant_id, p_bus_id, p_from, p_to;
    RETURN COALESCE(n, 0);
END
$fn$;
COMMENT ON FUNCTION core_platform.fn_sms_billable_pupils(text, text, date, date) IS
    'MyEduGuard pupils (tenant, business) is billed for over [from, to]: each on roll at any time in the period (admitted by the end, still active or left on or after the start). Withdrawing or archiving before the bill run does not remove them from that month (shared/20261212-10).';
GRANT EXECUTE ON FUNCTION core_platform.fn_sms_billable_pupils(text, text, date, date) TO PUBLIC;

-- Whether (tenant, business) holds another live paid app subscription.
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
           AND (s.status IN ('ACTIVE', 'PAST_DUE', 'PENDING_PAYMENT')
                OR (s.status = 'TRIALING' AND EXISTS (
                        SELECT 1 FROM core_platform.cp_tenants t
                         WHERE t.id = s.tenant_id AND t.free_trial_ends_at IS NOT NULL
                           AND t.free_trial_ends_at <= now())))
           AND COALESCE(s.price_override, c.price, 0) > 0
           AND NOT c.free_with_paid_app)
$fn$;
COMMENT ON FUNCTION core_platform.fn_business_has_paid_app(text, text, text) IS
    'True when (tenant, business) holds a live subscription to another app at a price above 0 (ACTIVE, PAST_DUE, PENDING_PAYMENT, or TRIALING being converted now), not itself free on the free_with_paid_app rule. Makes a free_with_paid_app plan (TroveChat Basic) free (shared/20261212-10).';
GRANT EXECUTE ON FUNCTION core_platform.fn_business_has_paid_app(text, text, text) TO PUBLIC;

-- -------------------------------------------------------------- 3. units
-- Also set in 20261022-70 (which owns the CHECK); repeated here because on a
-- fresh database the two apps' rows are created after that file runs.
UPDATE core_platform.cp_apps SET billing_unit = 'AGENT'
 WHERE id = 'app-helpdesk' AND billing_unit IS DISTINCT FROM 'AGENT';
UPDATE core_platform.cp_apps SET billing_unit = 'PUPIL'
 WHERE id = 'app-sms' AND billing_unit IS DISTINCT FROM 'PUPIL';
UPDATE core_platform.cp_apps SET free_accountant_seat = true
 WHERE id = 'app-accounting' AND NOT free_accountant_seat;

-- --------------------------------------- 4. the 2026-12-12 values, once
DO $$
DECLARE
    applied int := 0;
BEGIN
    IF EXISTS (SELECT 1 FROM core_platform.cp_price_list_changes
                WHERE decision_key = '2026-12-12-seats-and-units') THEN
        RAISE NOTICE '20261212-10: the 2026-12-12 seat and unit terms were applied here already; the console owns them now';
        RETURN;
    END IF;

    -- (app, plan) -> the new terms. NULL leaves a column as it is, except
    -- where *_set says the NULL is the value.
    CREATE TEMP TABLE _st (
        app_id text, plan text,
        extra_seat_price numeric, max_seats_total integer,
        included_units integer, extra_unit_price numeric, max_units integer,
        site_minimum numeric, free_with_paid_app boolean,
        price numeric, set_min_units boolean, set_max_users boolean,
        reason text) ON COMMIT DROP;
    INSERT INTO _st VALUES
        -- extra seats (USD per seat per month), Basic maximums for CRM and Projects
        ('app-hospital',   'BASIC',    4.00, NULL, NULL, NULL, NULL, NULL, NULL, NULL, false, false, 'Owner decision 2026-12-12: CloudHams extra user $4'),
        ('app-hospital',   'ADVANCE',  4.00, NULL, NULL, NULL, NULL, NULL, NULL, NULL, false, false, 'Owner decision 2026-12-12: CloudHams extra user $4'),
        ('app-hospital',   'PREMIUM',  4.00, NULL, NULL, NULL, NULL, NULL, NULL, NULL, false, false, 'Owner decision 2026-12-12: CloudHams extra user $4'),
        ('app-crm',        'BASIC',   13.00,    6, NULL, NULL, NULL, NULL, NULL, NULL, false, false, 'Owner decision 2026-12-12: CRM extra seat $13, Basic up to 6'),
        ('app-crm',        'ADVANCE', 14.00, NULL, NULL, NULL, NULL, NULL, NULL, NULL, false, false, 'Owner decision 2026-12-12: CRM extra seat $14'),
        ('app-crm',        'PREMIUM', 13.00, NULL, NULL, NULL, NULL, NULL, NULL, NULL, false, false, 'Owner decision 2026-12-12: CRM extra seat $13'),
        ('app-projects',   'BASIC',    6.00,    8, NULL, NULL, NULL, NULL, NULL, NULL, false, false, 'Owner decision 2026-12-12: Projects extra seat $6, Basic up to 8'),
        ('app-projects',   'ADVANCE',  7.00, NULL, NULL, NULL, NULL, NULL, NULL, NULL, false, false, 'Owner decision 2026-12-12: Projects extra seat $7'),
        ('app-projects',   'PREMIUM',  6.00, NULL, NULL, NULL, NULL, NULL, NULL, NULL, false, false, 'Owner decision 2026-12-12: Projects extra seat $6'),
        ('app-accounting', 'BASIC',    8.00, NULL, NULL, NULL, NULL, NULL, NULL, NULL, false, false, 'Owner decision 2026-12-12: Accounting extra seat $8'),
        ('app-accounting', 'ADVANCE',  8.00, NULL, NULL, NULL, NULL, NULL, NULL, NULL, false, false, 'Owner decision 2026-12-12: Accounting extra seat $8'),
        ('app-accounting', 'PREMIUM',  8.00, NULL, NULL, NULL, NULL, NULL, NULL, NULL, false, false, 'Owner decision 2026-12-12: Accounting extra seat $8'),
        ('app-invoicing',  'BASIC',    3.00, NULL, NULL, NULL, NULL, NULL, NULL, NULL, false, false, 'Owner decision 2026-12-12: Invoicing extra seat $3'),
        ('app-invoicing',  'ADVANCE',  3.00, NULL, NULL, NULL, NULL, NULL, NULL, NULL, false, false, 'Owner decision 2026-12-12: Invoicing extra seat $3'),
        ('app-invoicing',  'PREMIUM',  3.00, NULL, NULL, NULL, NULL, NULL, NULL, NULL, false, false, 'Owner decision 2026-12-12: Invoicing extra seat $3'),
        ('app-expenses',   'BASIC',    1.50, NULL, NULL, NULL, NULL, NULL, NULL, NULL, false, false, 'Owner decision 2026-12-12: Expenses extra seat $1.50'),
        ('app-expenses',   'ADVANCE',  1.50, NULL, NULL, NULL, NULL, NULL, NULL, NULL, false, false, 'Owner decision 2026-12-12: Expenses extra seat $1.50'),
        ('app-expenses',   'PREMIUM',  1.50, NULL, NULL, NULL, NULL, NULL, NULL, NULL, false, false, 'Owner decision 2026-12-12: Expenses extra seat $1.50'),
        ('app-scm',        'BASIC',    6.00, NULL, NULL, NULL, NULL, NULL, NULL, NULL, false, false, 'Owner decision 2026-12-12: SCM extra seat $6'),
        ('app-scm',        'ADVANCE',  6.00, NULL, NULL, NULL, NULL, NULL, NULL, NULL, false, false, 'Owner decision 2026-12-12: SCM extra seat $6'),
        ('app-scm',        'PREMIUM',  6.00, NULL, NULL, NULL, NULL, NULL, NULL, NULL, false, false, 'Owner decision 2026-12-12: SCM extra seat $6'),
        ('app-mfg',        'BASIC',   10.00, NULL, NULL, NULL, NULL, NULL, NULL, NULL, false, false, 'Owner decision 2026-12-12: Manufacturing extra office user $10'),
        ('app-mfg',        'ADVANCE', 10.00, NULL, NULL, NULL, NULL, NULL, NULL, NULL, false, false, 'Owner decision 2026-12-12: Manufacturing extra office user $10'),
        ('app-mfg',        'PREMIUM', 10.00, NULL, NULL, NULL, NULL, NULL, NULL, NULL, false, false, 'Owner decision 2026-12-12: Manufacturing extra office user $10'),
        -- Help Desk per agent: included, extra, Basic maximum; requesters free and
        -- unlimited, so no login cap (max_login_users NULL).
        ('app-helpdesk',   'BASIC',    NULL, NULL,    3, 12.00,   10, NULL, NULL, NULL, false, true, 'Owner decision 2026-12-12: Help Desk per agent, 3 included, $12 each extra, up to 10'),
        ('app-helpdesk',   'ADVANCE',  NULL, NULL,    8, 16.00, NULL, NULL, NULL, NULL, false, true, 'Owner decision 2026-12-12: Help Desk per agent, 8 included, $16 each extra'),
        ('app-helpdesk',   'PREMIUM',  NULL, NULL,   10, 28.00, NULL, NULL, NULL, NULL, false, true, 'Owner decision 2026-12-12: Help Desk per agent, 10 included, $28 each extra'),
        ('app-helpdesk',   'ENTERPRISE', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, false, true, 'Owner decision 2026-12-12: Help Desk requesters free and unlimited'),
        -- MyEduGuard per pupil (the price IS per pupil now, so it moves with the
        -- unit), with a minimum per campus; the per-campus min_units goes.
        ('app-sms',        'BASIC',    NULL, NULL, NULL, NULL, NULL,  25.00, NULL, 0.12, true, false, 'Owner decision 2026-12-12: MyEduGuard $0.12 per pupil a month, at least $25 per campus'),
        ('app-sms',        'ADVANCE',  NULL, NULL, NULL, NULL, NULL,  50.00, NULL, 0.20, true, false, 'Owner decision 2026-12-12: MyEduGuard $0.20 per pupil a month, at least $50 per campus'),
        ('app-sms',        'PREMIUM',  NULL, NULL, NULL, NULL, NULL, 100.00, NULL, 0.35, true, false, 'Owner decision 2026-12-12: MyEduGuard $0.35 per pupil a month, at least $100 per campus'),
        -- TroveChat Basic free beside another paid app
        ('app-trovechat',  'BASIC',    NULL, NULL, NULL, NULL, NULL, NULL, true, NULL, false, false, 'Owner decision 2026-12-12: TroveChat Basic free with another paid app, $15 alone');

    CREATE TEMP TABLE _hit ON COMMIT DROP AS
    SELECT c.*, st.extra_seat_price AS n_esp, st.max_seats_total AS n_mst,
           st.included_units AS n_iu, st.extra_unit_price AS n_eup, st.max_units AS n_mu,
           st.site_minimum AS n_sm, st.free_with_paid_app AS n_free, st.price AS n_price,
           st.set_min_units, st.set_max_users, st.reason
      FROM core_platform.cp_app_tier_configs c
      JOIN core_platform.cp_subscriptions p ON p.id = c.subscription_id
      JOIN _st st ON st.app_id = c.app_id AND st.plan = upper(p.subscription_name)
     WHERE c.delete_status = 'NOT_DELETED';

    INSERT INTO core_platform.cp_price_list_changes
        (kind, config_id, app_id, subscription_id, old_price, new_price, old_rate, new_rate,
         old_max_login_users, new_max_login_users, old_min_units, new_min_units,
         old_terms, new_terms, reason, changed_by, source, decision_key)
    SELECT 'APP_TIER', h.id, h.app_id, h.subscription_id,
           h.price, COALESCE(h.n_price, h.price), h.rate, h.rate,
           h.max_login_users, CASE WHEN h.set_max_users THEN NULL ELSE h.max_login_users END,
           h.min_units, CASE WHEN h.set_min_units THEN NULL ELSE h.min_units END,
           jsonb_build_object('extra_seat_price', h.extra_seat_price, 'max_seats_total', h.max_seats_total,
                              'included_units', h.included_units, 'extra_unit_price', h.extra_unit_price,
                              'max_units', h.max_units, 'site_minimum', h.site_minimum,
                              'free_with_paid_app', h.free_with_paid_app),
           jsonb_build_object('extra_seat_price', COALESCE(h.n_esp, h.extra_seat_price),
                              'max_seats_total', COALESCE(h.n_mst, h.max_seats_total),
                              'included_units', COALESCE(h.n_iu, h.included_units),
                              'extra_unit_price', COALESCE(h.n_eup, h.extra_unit_price),
                              'max_units', COALESCE(h.n_mu, h.max_units),
                              'site_minimum', COALESCE(h.n_sm, h.site_minimum),
                              'free_with_paid_app', COALESCE(h.n_free, h.free_with_paid_app)),
           h.reason, 'migration:20261212-10', 'MIGRATION', '2026-12-12-seats-and-units'
      FROM _hit h;

    UPDATE core_platform.cp_app_tier_configs c
       SET extra_seat_price   = COALESCE(h.n_esp, c.extra_seat_price),
           max_seats_total    = COALESCE(h.n_mst, c.max_seats_total),
           included_units     = COALESCE(h.n_iu, c.included_units),
           extra_unit_price   = COALESCE(h.n_eup, c.extra_unit_price),
           max_units          = COALESCE(h.n_mu, c.max_units),
           site_minimum       = COALESCE(h.n_sm, c.site_minimum),
           free_with_paid_app = COALESCE(h.n_free, c.free_with_paid_app),
           price              = COALESCE(h.n_price, c.price),
           min_units          = CASE WHEN h.set_min_units THEN NULL ELSE c.min_units END,
           max_login_users    = CASE WHEN h.set_max_users THEN NULL ELSE c.max_login_users END
      FROM _hit h
     WHERE h.id = c.id;
    GET DIAGNOSTICS applied = ROW_COUNT;

    -- ZelosHR: employees above 250 cost 25% less.
    INSERT INTO core_platform.cp_price_list_changes
        (kind, config_id, app_id, subscription_id,
         old_volume_threshold, new_volume_threshold, old_volume_discount, new_volume_discount,
         reason, changed_by, source, decision_key)
    SELECT 'APP_VOLUME', a.id, a.id, '*',
           a.volume_threshold, 250, a.volume_discount, 0.25,
           'Owner decision 2026-12-12: ZelosHR employees above 250 cost 25% less',
           'migration:20261212-10', 'MIGRATION', '2026-12-12-seats-and-units'
      FROM core_platform.cp_apps a WHERE a.id = 'app-zeloshr';
    UPDATE core_platform.cp_apps
       SET volume_threshold = 250, volume_discount = 0.25
     WHERE id = 'app-zeloshr';

    -- Recorded even on a database with none of these apps yet, so a later
    -- deploy does not apply the decision over a console edit.
    IF NOT EXISTS (SELECT 1 FROM core_platform.cp_price_list_changes
                    WHERE decision_key = '2026-12-12-seats-and-units') THEN
        INSERT INTO core_platform.cp_price_list_changes
            (kind, config_id, app_id, subscription_id, reason, changed_by, source, decision_key)
        VALUES ('APP_VOLUME', 'app-zeloshr', 'app-zeloshr', '*',
                'Owner decision 2026-12-12 recorded on a database without these apps',
                'migration:20261212-10', 'MIGRATION', '2026-12-12-seats-and-units');
    END IF;

    RAISE NOTICE '20261212-10: recorded the 2026-12-12 seat and unit terms (% tier row(s) changed here)', applied;
END $$;

-- ----------------------------------------------------------- invariants
DO $$
BEGIN
    IF core_platform.fn_app_seat_users('-', '-', '-') <> 0 THEN
        RAISE EXCEPTION 'fn_app_seat_users counted seats of a tenant that does not exist';
    END IF;
    IF core_platform.fn_helpdesk_billable_agents('-', '-', current_date, current_date) <> 0 THEN
        RAISE EXCEPTION 'fn_helpdesk_billable_agents counted agents of a tenant that does not exist';
    END IF;
    IF core_platform.fn_sms_billable_pupils('-', '-', current_date, current_date) <> 0 THEN
        RAISE EXCEPTION 'fn_sms_billable_pupils counted pupils of a tenant that does not exist';
    END IF;
    IF core_platform.fn_business_has_paid_app('-', '-', '-') THEN
        RAISE EXCEPTION 'fn_business_has_paid_app found a paid app for a tenant that does not exist';
    END IF;
END $$;

COMMIT;
