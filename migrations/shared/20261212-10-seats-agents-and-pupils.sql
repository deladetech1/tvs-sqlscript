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
-- fn_app_seat_users, fn_app_extra_seats, fn_helpdesk_billable_agents and
-- fn_business_has_paid_app live in shared/20261212-11 since the owner's
-- follow-up the same day (peak in the period, per-facility allowances,
-- money actually collected, shop-floor operators free). Only the pupil
-- count is here.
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
    IF core_platform.fn_sms_billable_pupils('-', '-', current_date, current_date) <> 0 THEN
        RAISE EXCEPTION 'fn_sms_billable_pupils counted pupils of a tenant that does not exist';
    END IF;
END $$;

COMMIT;
