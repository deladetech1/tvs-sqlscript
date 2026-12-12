-- =====================================================================
-- Market prices (owner decision 2026-12-12) and the Operations bundle
-- ---------------------------------------------------------------------
-- The owner approved the market-compared price list on 2026-12-12 ("apply
-- this changes to all this apps now"). USD per month, rate unchanged (12 GHS
-- per USD). MyStoreGuard and LoanDrift are NOT part of it and are never
-- touched here. Enterprise stays a quote: its 3000 rows are placeholders a
-- self-hosted tenant resolves a tier from, never a price shown to anyone.
--
--   app                 Basic        Advance      Premium      users (max_login_users)
--   ZelosHR             2.00         3.50         5.50         unchanged  (per employee, min 10)
--   CloudHams           35           95           240          5 / 20 / 60 (per facility = location)
--   MyEduGuard          0.12         0.20         0.35         15 / 50 / unlimited (per pupil, see 4.)
--   HMS                 room/bed/rental unchanged; outlet 0 / 25 / 40     (Basic has no restaurant)
--   CRM                 45           150          325          3 / 10 / 25
--   Projects            29           89           199          5 / 12 / 30
--   Help Desk           39           129          299          (agents: the billing migration)
--   Workflows           19           49           129          unlimited
--   Accounting          25           50           90           3 / 5 / 15
--   Invoicing           10           20           45           3 / 10 / 25
--   Expenses            15           30           60           10 / 25 / 60
--   SCM                 45           99           199          5 / 15 / 40
--   Manufacturing       79           199          449          5 / 15 / 40
--   QPickStore          15           35           75           3 / 8 / 20
--   TroveChat           15           40           90           10 / 30 / 80
--   Office              15           40           90           5 / 15 / 40
--   Finance bundle      40           80           155
--   Operations bundle   105          250          550          (NEW: SCM + Manufacturing)
--
-- HMS above 150 rooms is Premium with a quoted price (price_override on the
-- subscription), not Enterprise.
--
-- Extra seats, Help Desk agents, MyEduGuard pupils and their per-campus
-- minimums are columns of the billing migration (shared/20261212-10, which
-- runs before this file and sets its own values). This file does not repeat
-- them.
--
-- This file:
--
-- 1. adds the Operations bundle (SCM + Manufacturing) to the bundle catalogue
--    of shared/20261022-76. An app is in at most one bundle, so the variant
--    with Accounting cannot exist (Accounting is in the Finance bundle).
-- 2. applies the decision ONCE per database (decision_key
--    '2026-12-12-market-prices', history rows in cp_price_list_changes,
--    source MIGRATION). After that the Deladetech console owns every one of
--    these numbers: a re-run never overwrites a later console edit.
-- 3. gives the Operations bundle its starting prices where its rows are
--    still missing (a database that recorded the decision before it could
--    hold them). Insert only.
-- 4. MyEduGuard's per-pupil prices, ONCE per database under their own key
--    ('2026-12-12-market-prices-sms-per-pupil'), and only once the app is no
--    longer billed per campus (cp_apps.billing_unit moved off SITE by the
--    billing migration). 0.12 a campus would be a disaster; until the unit
--    moves this step waits and says so.
--
-- Idempotent; safe to re-run on every deploy.
-- =====================================================================
BEGIN;

-- ---------------------------------------------- 1. the Operations bundle
INSERT INTO core_platform.cp_bundles (id, bundle_name, description, sort_order)
VALUES ('bundle-operations', 'Operations bundle',
        'Supply Chain and Manufacturing together in one subscription per business, for less than the two apps separately.',
        2)
ON CONFLICT (id) DO UPDATE
   SET bundle_name = EXCLUDED.bundle_name,
       description = EXCLUDED.description,
       sort_order  = EXCLUDED.sort_order,
       updated_at  = now()
 WHERE (core_platform.cp_bundles.bundle_name, core_platform.cp_bundles.description,
        core_platform.cp_bundles.sort_order)
       IS DISTINCT FROM (EXCLUDED.bundle_name, EXCLUDED.description, EXCLUDED.sort_order);

-- Only apps that exist here, and only an app that is not already in another
-- bundle (ux_cp_bundle_apps_app_id would refuse it and stop the deploy; the
-- invariant below names it instead).
INSERT INTO core_platform.cp_bundle_apps (bundle_id, app_id, sort_order)
SELECT 'bundle-operations', v.app_id, v.ord
  FROM (VALUES ('app-scm', 1), ('app-mfg', 2)) AS v(app_id, ord)
 WHERE EXISTS (SELECT 1 FROM core_platform.cp_apps a WHERE a.id = v.app_id)
   AND NOT EXISTS (SELECT 1 FROM core_platform.cp_bundle_apps o
                    WHERE o.app_id = v.app_id AND o.bundle_id <> 'bundle-operations')
ON CONFLICT (bundle_id, app_id) DO UPDATE SET sort_order = EXCLUDED.sort_order
 WHERE core_platform.cp_bundle_apps.sort_order IS DISTINCT FROM EXCLUDED.sort_order;

-- ------------------------------------------- 2. the 2026-12-12 decision, once
DO $$
DECLARE
    tiers   int := 0;
    meters  int := 0;
    bundles int := 0;
BEGIN
    IF EXISTS (SELECT 1 FROM core_platform.cp_price_list_changes
                WHERE decision_key = '2026-12-12-market-prices') THEN
        RAISE NOTICE '20261212-20: the 2026-12-12 market prices were applied here already; the console owns them now';
        RETURN;
    END IF;

    -- App tiers. set_max false = leave max_login_users as it is; set_max true
    -- with max NULL = unlimited. Enterprise rows are not listed: a quote.
    CREATE TEMP TABLE _mp_tiers (app_id text, subscription_id text, price numeric,
                                 set_max boolean, max_users integer,
                                 PRIMARY KEY (app_id, subscription_id)) ON COMMIT DROP;
    INSERT INTO _mp_tiers VALUES
        ('app-zeloshr',    'shared-subscription-basic',     2.00, false, NULL),
        ('app-zeloshr',    'shared-subscription-advance',   3.50, false, NULL),
        ('app-zeloshr',    'shared-subscription-premium',   5.50, false, NULL),
        ('app-hospital',   'shared-subscription-basic',    35.00, true,     5),
        ('app-hospital',   'shared-subscription-advance',  95.00, true,    20),
        ('app-hospital',   'shared-subscription-premium', 240.00, true,    60),
        ('app-crm',        'shared-subscription-basic',    45.00, true,     3),
        ('app-crm',        'shared-subscription-advance', 150.00, true,    10),
        ('app-crm',        'shared-subscription-premium', 325.00, true,    25),
        ('app-projects',   'shared-subscription-basic',    29.00, true,     5),
        ('app-projects',   'shared-subscription-advance',  89.00, true,    12),
        ('app-projects',   'shared-subscription-premium', 199.00, true,    30),
        ('app-helpdesk',   'shared-subscription-basic',    39.00, false, NULL),
        ('app-helpdesk',   'shared-subscription-advance', 129.00, false, NULL),
        ('app-helpdesk',   'shared-subscription-premium', 299.00, false, NULL),
        ('app-workflows',  'shared-subscription-basic',    19.00, true,  NULL),
        ('app-workflows',  'shared-subscription-advance',  49.00, true,  NULL),
        ('app-workflows',  'shared-subscription-premium', 129.00, true,  NULL),
        ('app-accounting', 'shared-subscription-basic',    25.00, true,     3),
        ('app-accounting', 'shared-subscription-advance',  50.00, true,     5),
        ('app-accounting', 'shared-subscription-premium',  90.00, true,    15),
        ('app-invoicing',  'shared-subscription-basic',    10.00, true,     3),
        ('app-invoicing',  'shared-subscription-advance',  20.00, true,    10),
        ('app-invoicing',  'shared-subscription-premium',  45.00, true,    25),
        ('app-expenses',   'shared-subscription-basic',    15.00, true,    10),
        ('app-expenses',   'shared-subscription-advance',  30.00, true,    25),
        ('app-expenses',   'shared-subscription-premium',  60.00, true,    60),
        ('app-scm',        'shared-subscription-basic',    45.00, true,     5),
        ('app-scm',        'shared-subscription-advance',  99.00, true,    15),
        ('app-scm',        'shared-subscription-premium', 199.00, true,    40),
        ('app-mfg',        'shared-subscription-basic',    79.00, true,     5),
        ('app-mfg',        'shared-subscription-advance', 199.00, true,    15),
        ('app-mfg',        'shared-subscription-premium', 449.00, true,    40),
        ('app-qpickstore', 'shared-subscription-basic',    15.00, true,     3),
        ('app-qpickstore', 'shared-subscription-advance',  35.00, true,     8),
        ('app-qpickstore', 'shared-subscription-premium',  75.00, true,    20),
        ('app-trovechat',  'shared-subscription-basic',    15.00, true,    10),
        ('app-trovechat',  'shared-subscription-advance',  40.00, true,    30),
        ('app-trovechat',  'shared-subscription-premium',  90.00, true,    80),
        ('app-office',     'shared-subscription-basic',    15.00, true,     5),
        ('app-office',     'shared-subscription-advance',  40.00, true,    15),
        ('app-office',     'shared-subscription-premium',  90.00, true,    40);

    INSERT INTO core_platform.cp_price_list_changes
        (kind, config_id, app_id, subscription_id, old_price, new_price, old_rate, new_rate,
         old_max_login_users, new_max_login_users, old_min_units, new_min_units,
         reason, changed_by, source, decision_key)
    SELECT 'APP_TIER', c.id, c.app_id, c.subscription_id,
           c.price, v.price, c.rate, c.rate,
           c.max_login_users, CASE WHEN v.set_max THEN v.max_users ELSE c.max_login_users END,
           c.min_units, c.min_units,
           'Owner decision 2026-12-12: market prices',
           'migration:20261212-20', 'MIGRATION', '2026-12-12-market-prices'
      FROM core_platform.cp_app_tier_configs c
      JOIN _mp_tiers v ON v.app_id = c.app_id AND v.subscription_id = c.subscription_id
     WHERE c.delete_status = 'NOT_DELETED';

    UPDATE core_platform.cp_app_tier_configs c
       SET price = v.price,
           max_login_users = CASE WHEN v.set_max THEN v.max_users ELSE c.max_login_users END
      FROM _mp_tiers v
     WHERE v.app_id = c.app_id AND v.subscription_id = c.subscription_id
       AND c.delete_status = 'NOT_DELETED'
       AND (c.price, c.max_login_users) IS DISTINCT FROM
           (v.price, CASE WHEN v.set_max THEN v.max_users ELSE c.max_login_users END);
    GET DIAGNOSTICS tiers = ROW_COUNT;

    -- HMS: a restaurant outlet is free on Basic (the restaurant needs Advance);
    -- every other meter price is unchanged. Only where the meter table exists.
    IF to_regclass('core_platform.cp_app_tier_meter_prices') IS NOT NULL THEN
        INSERT INTO core_platform.cp_price_list_changes
            (kind, config_id, app_id, subscription_id, meter_key, old_price, new_price,
             reason, changed_by, source, decision_key)
        SELECT 'APP_METER', c.id, c.app_id, c.subscription_id, 'outlet', mp.price, 0,
               'Owner decision 2026-12-12: no outlet charge on HMS Basic (the restaurant needs Advance)',
               'migration:20261212-20', 'MIGRATION', '2026-12-12-market-prices'
          FROM core_platform.cp_app_tier_configs c
          LEFT JOIN core_platform.cp_app_tier_meter_prices mp
                 ON mp.tier_config_id = c.id AND mp.meter_key = 'outlet'
         WHERE c.app_id = 'app-hms' AND c.subscription_id = 'shared-subscription-basic'
           AND c.delete_status = 'NOT_DELETED';

        INSERT INTO core_platform.cp_app_tier_meter_prices (tier_config_id, meter_key, price, created_by)
        SELECT c.id, 'outlet', 0, 'migration:20261212-20'
          FROM core_platform.cp_app_tier_configs c
         WHERE c.app_id = 'app-hms' AND c.subscription_id = 'shared-subscription-basic'
           AND c.delete_status = 'NOT_DELETED'
        ON CONFLICT (tier_config_id, meter_key)
        DO UPDATE SET price = 0, udatetime = now(), updated_by = EXCLUDED.created_by
         WHERE core_platform.cp_app_tier_meter_prices.price IS DISTINCT FROM 0;
        GET DIAGNOSTICS meters = ROW_COUNT;
    END IF;

    -- Bundles: Finance Premium 155; the Operations bundle's first prices.
    -- Enterprise stays NULL (a quote).
    CREATE TEMP TABLE _mp_bundles (id text PRIMARY KEY, bundle_id text, subscription_id text,
                                   price numeric) ON COMMIT DROP;
    INSERT INTO _mp_bundles VALUES
        ('bundle-cfg-finance-premium',       'bundle-finance',    'shared-subscription-premium',    155.00),
        ('bundle-cfg-operations-basic',      'bundle-operations', 'shared-subscription-basic',      105.00),
        ('bundle-cfg-operations-advance',    'bundle-operations', 'shared-subscription-advance',    250.00),
        ('bundle-cfg-operations-premium',    'bundle-operations', 'shared-subscription-premium',    550.00),
        ('bundle-cfg-operations-enterprise', 'bundle-operations', 'shared-subscription-enterprise', NULL);

    INSERT INTO core_platform.cp_price_list_changes
        (kind, config_id, bundle_id, subscription_id, old_price, new_price, old_rate, new_rate,
         reason, changed_by, source, decision_key)
    SELECT 'BUNDLE_TIER', v.id, v.bundle_id, v.subscription_id,
           c.price, v.price, c.rate, COALESCE(c.rate, 12.0),
           CASE v.bundle_id WHEN 'bundle-finance'
                THEN 'Owner decision 2026-12-12: Finance bundle Premium 155'
                ELSE 'Owner decision 2026-12-12: Operations bundle (Supply Chain + Manufacturing)' END,
           'migration:20261212-20', 'MIGRATION', '2026-12-12-market-prices'
      FROM _mp_bundles v
      LEFT JOIN core_platform.cp_bundle_tier_configs c ON c.id = v.id
     WHERE EXISTS (SELECT 1 FROM core_platform.cp_bundles b WHERE b.id = v.bundle_id)
       AND EXISTS (SELECT 1 FROM core_platform.cp_subscriptions s WHERE s.id = v.subscription_id)
       AND c.price IS DISTINCT FROM v.price;

    INSERT INTO core_platform.cp_bundle_tier_configs (id, bundle_id, subscription_id, price, rate)
    SELECT v.id, v.bundle_id, v.subscription_id, v.price, 12.0
      FROM _mp_bundles v
     WHERE EXISTS (SELECT 1 FROM core_platform.cp_bundles b WHERE b.id = v.bundle_id)
       AND EXISTS (SELECT 1 FROM core_platform.cp_subscriptions s WHERE s.id = v.subscription_id)
    ON CONFLICT (id) DO UPDATE SET price = EXCLUDED.price, updated_at = now()
     WHERE core_platform.cp_bundle_tier_configs.price IS DISTINCT FROM EXCLUDED.price;
    GET DIAGNOSTICS bundles = ROW_COUNT;

    RAISE NOTICE '20261212-20: recorded the 2026-12-12 market prices (% tier row(s), % meter price(s), % bundle price(s) changed here)',
        tiers, meters, bundles;
END $$;

-- ------------------------------ 3. Operations bundle rows that are missing
-- Starting values only: an existing row keeps the price the console set.
INSERT INTO core_platform.cp_bundle_tier_configs (id, bundle_id, subscription_id, price, rate)
SELECT v.id, 'bundle-operations', v.sub, v.price, 12.0
  FROM (VALUES ('bundle-cfg-operations-basic',      'shared-subscription-basic',      105.00::numeric),
               ('bundle-cfg-operations-advance',    'shared-subscription-advance',    250.00::numeric),
               ('bundle-cfg-operations-premium',    'shared-subscription-premium',    550.00::numeric),
               ('bundle-cfg-operations-enterprise', 'shared-subscription-enterprise', NULL::numeric))
       AS v(id, sub, price)
 WHERE EXISTS (SELECT 1 FROM core_platform.cp_subscriptions s WHERE s.id = v.sub)
ON CONFLICT (id) DO NOTHING;

-- ------------------------- 4. MyEduGuard per pupil, once the unit has moved
DO $$
DECLARE
    unit  text;
    tiers int := 0;
BEGIN
    IF EXISTS (SELECT 1 FROM core_platform.cp_price_list_changes
                WHERE decision_key = '2026-12-12-market-prices-sms-per-pupil') THEN
        RETURN;
    END IF;
    SELECT a.billing_unit INTO unit FROM core_platform.cp_apps a WHERE a.id = 'app-sms';
    IF unit IS NULL OR unit IN ('LOCATION', 'BUSINESS', 'SITE') THEN
        RAISE NOTICE '20261212-20: MyEduGuard is still billed per % here; its per-pupil prices wait for the billing migration to move the unit',
            COALESCE(unit, '(no app row)');
        RETURN;
    END IF;

    CREATE TEMP TABLE _mp_sms (subscription_id text PRIMARY KEY, price numeric, max_users integer)
        ON COMMIT DROP;
    INSERT INTO _mp_sms VALUES
        ('shared-subscription-basic',   0.12, 15),
        ('shared-subscription-advance', 0.20, 50),
        ('shared-subscription-premium', 0.35, NULL);

    INSERT INTO core_platform.cp_price_list_changes
        (kind, config_id, app_id, subscription_id, old_price, new_price, old_rate, new_rate,
         old_max_login_users, new_max_login_users, old_min_units, new_min_units,
         reason, changed_by, source, decision_key)
    SELECT 'APP_TIER', c.id, c.app_id, c.subscription_id,
           c.price, v.price, c.rate, c.rate,
           c.max_login_users, v.max_users, c.min_units, c.min_units,
           'Owner decision 2026-12-12: MyEduGuard priced per active pupil',
           'migration:20261212-20', 'MIGRATION', '2026-12-12-market-prices-sms-per-pupil'
      FROM core_platform.cp_app_tier_configs c
      JOIN _mp_sms v ON v.subscription_id = c.subscription_id
     WHERE c.app_id = 'app-sms' AND c.delete_status = 'NOT_DELETED';

    UPDATE core_platform.cp_app_tier_configs c
       SET price = v.price, max_login_users = v.max_users
      FROM _mp_sms v
     WHERE c.app_id = 'app-sms' AND v.subscription_id = c.subscription_id
       AND c.delete_status = 'NOT_DELETED'
       AND (c.price, c.max_login_users) IS DISTINCT FROM (v.price, v.max_users);
    GET DIAGNOSTICS tiers = ROW_COUNT;

    RAISE NOTICE '20261212-20: recorded MyEduGuard per-pupil prices (% tier row(s) changed here)', tiers;
END $$;

-- ----------------------------------------------------------- invariants
-- About this file's own work, at any row count. (No assertion over the
-- prices themselves: the console owns them after the decision.)
DO $$
DECLARE
    wrong text;
BEGIN
    -- The Operations bundle holds exactly the apps it is meant to, of those
    -- that exist here; an app already in another bundle is named.
    SELECT string_agg(v.app_id, ', ') INTO wrong
      FROM (VALUES ('app-scm'), ('app-mfg')) AS v(app_id)
     WHERE EXISTS (SELECT 1 FROM core_platform.cp_apps a WHERE a.id = v.app_id)
       AND NOT EXISTS (SELECT 1 FROM core_platform.cp_bundle_apps ba
                        WHERE ba.bundle_id = 'bundle-operations' AND ba.app_id = v.app_id);
    IF wrong IS NOT NULL THEN
        RAISE EXCEPTION 'Operations bundle is missing % (already in another bundle?)', wrong;
    END IF;
    SELECT string_agg(ba.app_id, ', ') INTO wrong
      FROM core_platform.cp_bundle_apps ba
     WHERE ba.bundle_id = 'bundle-operations' AND ba.app_id NOT IN ('app-scm', 'app-mfg');
    IF wrong IS NOT NULL THEN
        RAISE EXCEPTION 'Operations bundle holds apps it should not: %', wrong;
    END IF;

    -- The decision never touches MyStoreGuard or LoanDrift.
    SELECT string_agg(DISTINCT app_id, ', ') INTO wrong
      FROM core_platform.cp_price_list_changes
     WHERE decision_key LIKE '2026-12-12-market-prices%'
       AND app_id IN ('app-mystoreguard', 'app-loandrift');
    IF wrong IS NOT NULL THEN
        RAISE EXCEPTION '2026-12-12 market prices touched %', wrong;
    END IF;
    -- ... nor an Enterprise tier (a quote).
    SELECT string_agg(config_id, ', ') INTO wrong
      FROM core_platform.cp_price_list_changes
     WHERE decision_key LIKE '2026-12-12-market-prices%'
       AND kind = 'APP_TIER' AND subscription_id = 'shared-subscription-enterprise';
    IF wrong IS NOT NULL THEN
        RAISE EXCEPTION '2026-12-12 market prices touched an Enterprise tier: %', wrong;
    END IF;
END $$;

COMMIT;
