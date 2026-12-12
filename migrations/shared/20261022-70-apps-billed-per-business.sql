-- =====================================================================
-- Some apps are billed once per business, not once per location
-- ---------------------------------------------------------------------
-- Until now every price in core_platform.cp_app_tier_configs was "USD per
-- location per month": the bill generator, the subscribe path, pay-ahead and
-- the hub all wrote one bill line per (subscription, deployed location).
--
-- That is right for MyStoreGuard and LoanDrift -- a shop or a branch
-- each costs us and earns the client something. It is
-- wrong for the business apps: the CRM, Projects, Invoicing, Expenses and
-- Accounting work for the whole business, so the owner decided (2026-10-22)
-- they are charged ONCE per business per month however many locations the
-- business has.
--
-- core_platform.cp_apps.billing_unit says which:
--   LOCATION  one bill line per deployed location per month (the default:
--             every app that existed before this file keeps its behaviour)
--   BUSINESS  one bill line per (business, app) per month. The line carries
--             no location (location_id NULL, location_name 'All locations')
--             because it is not the price of any one of them.
--   EMPLOYEE  one bill line per (business, app) per month like BUSINESS, but
--             the price is per employee: price x max(min_units, billable
--             employees). ZelosHR since 2026-10-26 (owner's decision);
--             core_platform.fn_zeloshr_billable_employees counts them and
--             cp_app_tier_configs.min_units is the monthly minimum
--             (shared/20261026-10).
--   UNIT      one bill line per (business, app) per month like EMPLOYEE, but
--             metered per room, bed, rental unit and restaurant/bar outlet,
--             each with its own price (cp_app_tier_meter_prices), rooms past a
--             volume threshold cheaper, and a minimum of min_units rooms'
--             worth. HMS since 2026-10-26 (owner's decision);
--             core_platform.fn_hms_billable_meters counts them for ONE
--             business (shared/20261026-11).
--   SITE      one bill line per (business, app) per month like EMPLOYEE:
--             price x max(min_units, sites), where a site is what the app
--             runs -- a CloudHams facility, a MyEduGuard school campus --
--             wherever it is, so one Core location cannot hide several
--             hospitals or campuses. Owner's decision 2026-12-10;
--             core_platform.fn_hospital_billable_facilities and
--             fn_sms_billable_campuses count them (shared/20261210-03).
--             CloudHams only since 2026-12-12: MyEduGuard moved to PUPIL.
--   AGENT     one bill line per (business, app) per month: the tier price
--             includes cp_app_tier_configs.included_units agents, and each
--             agent above that costs extra_unit_price, up to max_units.
--             Help Desk since 2026-12-12 (owner's decision);
--             core_platform.fn_helpdesk_billable_agents counts them
--             (shared/20261212-10).
--   PUPIL     one bill line per (business, app) per month: price x active
--             pupils, never below site_minimum x campuses. MyEduGuard since
--             2026-12-12 (owner's decision); core_platform.fn_sms_billable_pupils
--             and fn_sms_billable_campuses count them (shared/20261212-10).
--
-- The backend reads the column and treats a database without it as all
-- LOCATION, so a backend released ahead of this file bills as before.
--
-- The CHECK list lives here and nowhere else (sqlscript-migrations-rerun-
-- every-deploy): a later file that widens it replaces this one's.
--
-- Idempotent; safe to re-run on every deploy.
-- =====================================================================
BEGIN;

ALTER TABLE core_platform.cp_apps
    ADD COLUMN IF NOT EXISTS billing_unit text NOT NULL DEFAULT 'LOCATION';

ALTER TABLE core_platform.cp_apps DROP CONSTRAINT IF EXISTS ck_cp_apps_billing_unit;
ALTER TABLE core_platform.cp_apps
    ADD CONSTRAINT ck_cp_apps_billing_unit CHECK (billing_unit IN ('LOCATION', 'BUSINESS', 'EMPLOYEE', 'UNIT', 'SITE', 'AGENT', 'PUPIL'));

COMMENT ON COLUMN core_platform.cp_apps.billing_unit IS
    'LOCATION: billed per deployed location per month. BUSINESS: billed once per (business, app) per month whatever the number of locations. EMPLOYEE: one line per (business, app) per month like BUSINESS, priced per billable employee with a minimum (cp_app_tier_configs.min_units). UNIT: the same, metered per room, bed, rental unit and outlet of the business (HMS). SITE: like EMPLOYEE, priced per site the app runs (a CloudHams facility) wherever it is. AGENT: the price includes N agents, each extra agent priced on top (Help Desk). PUPIL: price per active pupil, never below a per-campus minimum (MyEduGuard). Read by the bill generator, subscribe, pay-ahead and the hub.';

-- The five business apps and SCM since 20261026-01 (it runs purchasing, stock and
-- fulfilment for the whole business, however many warehouses it has). Only rows that
-- exist are touched, so a database that has not been seeded with one of them is not an error.
UPDATE core_platform.cp_apps
   SET billing_unit = 'BUSINESS'
 WHERE id IN ('app-crm', 'app-projects', 'app-invoicing', 'app-expenses', 'app-accounting', 'app-scm')
   AND billing_unit IS DISTINCT FROM 'BUSINESS';

-- ZelosHR is billed per employee (owner's decision, 2026-10-26): one line per business
-- per month, whatever the number of locations its staff work at, priced per billable
-- employee with a monthly minimum (shared/20261026-10).
UPDATE core_platform.cp_apps
   SET billing_unit = 'EMPLOYEE'
 WHERE id IN ('app-zeloshr')
   AND billing_unit IS DISTINCT FROM 'EMPLOYEE';

-- HMS is billed per unit (owner's decision, 2026-10-26, "fix this once and for all"):
-- one line per business per month, metered per room, bed, rental unit and restaurant or
-- bar outlet, with a monthly minimum (shared/20261026-11). Nobody was on HMS in
-- production, so no client's bill changes shape mid-contract.
UPDATE core_platform.cp_apps
   SET billing_unit = 'UNIT'
 WHERE id IN ('app-hms')
   AND billing_unit IS DISTINCT FROM 'UNIT';

-- The per-location apps stay per location. Stated, not assumed: if somebody
-- flipped one by hand, every one of its clients would quietly start paying
-- for one location instead of all of them.
UPDATE core_platform.cp_apps
   SET billing_unit = 'LOCATION'
 WHERE id IN ('app-mystoreguard', 'app-loandrift')
   AND billing_unit IS DISTINCT FROM 'LOCATION';

-- cp_app_subscriptions.price_override was documented as "per location". For a
-- BUSINESS app the agreed price is per business, the same unit as the list
-- price it replaces.
COMMENT ON COLUMN core_platform.cp_app_subscriptions.price_override IS
    'What this client agreed to pay per month for this app, in the app''s billing unit (cp_apps.billing_unit: per location, per business, per employee, or per room or unit). NULL = charge the tier price from cp_app_tier_configs.';

-- CloudHams since 2026-12-10 (owner's decision): per facility.
UPDATE core_platform.cp_apps
   SET billing_unit = 'SITE'
 WHERE id IN ('app-hospital')
   AND billing_unit IS DISTINCT FROM 'SITE';

-- Help Desk per agent and MyEduGuard per pupil since 2026-12-12 (owner's decision;
-- shared/20261212-10 adds the counting functions and the tier columns, and sets these
-- two again for a fresh database whose app rows are created after this file runs).
UPDATE core_platform.cp_apps
   SET billing_unit = 'AGENT'
 WHERE id IN ('app-helpdesk')
   AND billing_unit IS DISTINCT FROM 'AGENT';
UPDATE core_platform.cp_apps
   SET billing_unit = 'PUPIL'
 WHERE id IN ('app-sms')
   AND billing_unit IS DISTINCT FROM 'PUPIL';

-- Invariant over this file's own work (holds at any row count).

DO $$
DECLARE
    wrong text;
BEGIN
    SELECT string_agg(id || '=' || billing_unit, ', ') INTO wrong
      FROM core_platform.cp_apps
     WHERE (id IN ('app-crm', 'app-projects', 'app-invoicing', 'app-expenses', 'app-accounting', 'app-scm')
            AND billing_unit <> 'BUSINESS')
        OR (id IN ('app-zeloshr')
            AND billing_unit <> 'EMPLOYEE')
        OR (id IN ('app-hms')
            AND billing_unit <> 'UNIT')
        OR (id IN ('app-hospital')
            AND billing_unit <> 'SITE')
        OR (id IN ('app-helpdesk')
            AND billing_unit <> 'AGENT')
        OR (id IN ('app-sms')
            AND billing_unit <> 'PUPIL')
        OR (id IN ('app-mystoreguard', 'app-loandrift')
            AND billing_unit <> 'LOCATION');
    IF wrong IS NOT NULL THEN
        RAISE EXCEPTION 'billing_unit is wrong for: %', wrong;
    END IF;
    RAISE NOTICE 'apps billed per business: %; per employee: %; per unit: %; per site: %; per agent: %; per pupil: %',
        (SELECT coalesce(string_agg(id, ', ' ORDER BY id), 'none')
           FROM core_platform.cp_apps WHERE billing_unit = 'BUSINESS'),
        (SELECT coalesce(string_agg(id, ', ' ORDER BY id), 'none')
           FROM core_platform.cp_apps WHERE billing_unit = 'EMPLOYEE'),
        (SELECT coalesce(string_agg(id, ', ' ORDER BY id), 'none')
           FROM core_platform.cp_apps WHERE billing_unit = 'UNIT'),
        (SELECT coalesce(string_agg(id, ', ' ORDER BY id), 'none')
           FROM core_platform.cp_apps WHERE billing_unit = 'SITE'),
        (SELECT coalesce(string_agg(id, ', ' ORDER BY id), 'none')
           FROM core_platform.cp_apps WHERE billing_unit = 'AGENT'),
        (SELECT coalesce(string_agg(id, ', ' ORDER BY id), 'none')
           FROM core_platform.cp_apps WHERE billing_unit = 'PUPIL');
END $$;

COMMIT;
