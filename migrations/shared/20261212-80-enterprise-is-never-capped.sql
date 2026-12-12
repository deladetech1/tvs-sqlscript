-- =====================================================================
-- ENTERPRISE is never capped
-- ---------------------------------------------------------------------
-- ENTERPRISE (tier rank 4) is the same product SELF-HOSTED in the client's
-- own Azure or on premises. It is never a bigger plan. Seat, agent and user
-- caps exist to protect OUR shared infrastructure and costs, so a
-- self-hosted client is never held to one.
--
--   1. cp_app_tier_configs: no ENTERPRISE row of any app carries a user
--      cap (max_login_users), a seat maximum (max_seats_total) or a unit /
--      agent maximum (max_units). A value found there is cleared, with a
--      history row (source MIGRATION), and a CHECK keeps it so: the console
--      cannot put one back.
--   2. cp_subscription_platform_limits: the rank-4 row caps no
--      organisations, businesses, users or locations.
--   3. Help Desk: core_platform.fn_helpdesk_seat_max gives rank 4 no
--      maximum (20261212-42), whatever its config row says.
--
-- The apps' own tables say the same (tvs-shared-apps-bk: workflows and
-- trovechat plan.go, entitle.Limit.MaxFor, helpdesk seats.go).
--
-- Idempotent; re-runs every deploy. Asserts the invariant, never counts.
-- =====================================================================
BEGIN;

DO $$
DECLARE
    n int := 0;
BEGIN
    -- 1. clear any cap an ENTERPRISE tier row carries, keeping the history
    INSERT INTO core_platform.cp_price_list_changes
        (kind, config_id, app_id, subscription_id, old_price, new_price, old_rate, new_rate,
         old_max_login_users, new_max_login_users, old_terms, new_terms,
         reason, changed_by, source, decision_key)
    SELECT 'APP_TIER', c.id, c.app_id, c.subscription_id, c.price, c.price, c.rate, c.rate,
           c.max_login_users, NULL,
           jsonb_build_object('max_seats_total', c.max_seats_total, 'max_units', c.max_units),
           jsonb_build_object('max_seats_total', NULL, 'max_units', NULL),
           'ENTERPRISE is self-hosted, never a bigger plan: it carries no seat, agent or user cap',
           'migration:20261212-80', 'MIGRATION', '2026-12-12-enterprise-never-capped'
      FROM core_platform.cp_app_tier_configs c
     WHERE c.subscription_id = 'shared-subscription-enterprise'
       AND (c.max_login_users IS NOT NULL OR c.max_seats_total IS NOT NULL OR c.max_units IS NOT NULL);

    UPDATE core_platform.cp_app_tier_configs
       SET max_login_users = NULL, max_seats_total = NULL, max_units = NULL
     WHERE subscription_id = 'shared-subscription-enterprise'
       AND (max_login_users IS NOT NULL OR max_seats_total IS NOT NULL OR max_units IS NOT NULL);
    GET DIAGNOSTICS n = ROW_COUNT;
    IF n > 0 THEN
        RAISE NOTICE '20261212-80: cleared the caps of % ENTERPRISE tier row(s)', n;
    END IF;

    -- 2. the rank-4 platform row caps nothing
    UPDATE core_platform.cp_subscription_platform_limits
       SET max_organizations = NULL, max_businesses = NULL, max_users = NULL, max_locations = NULL
     WHERE tier_rank >= 4
       AND (max_organizations IS NOT NULL OR max_businesses IS NOT NULL
            OR max_users IS NOT NULL OR max_locations IS NOT NULL);
END $$;

ALTER TABLE core_platform.cp_app_tier_configs DROP CONSTRAINT IF EXISTS ck_cp_atc_enterprise_uncapped;
ALTER TABLE core_platform.cp_app_tier_configs
    ADD CONSTRAINT ck_cp_atc_enterprise_uncapped CHECK (
        subscription_id <> 'shared-subscription-enterprise'
        OR (max_login_users IS NULL AND max_seats_total IS NULL AND max_units IS NULL));
COMMENT ON CONSTRAINT ck_cp_atc_enterprise_uncapped ON core_platform.cp_app_tier_configs IS
    'ENTERPRISE is self-hosted, never a bigger plan: no seat, agent or user cap (shared/20261212-80).';

-- Invariant: no ENTERPRISE tier row of any app has a seat, agent or user cap.
DO $$
BEGIN
    -- the rank-4 tier is the one this file (and the CHECK) names
    IF EXISTS (SELECT 1 FROM core_platform.cp_subscription_platform_limits
                WHERE tier_rank >= 4 AND subscription_id <> 'shared-subscription-enterprise') THEN
        RAISE EXCEPTION '20261212-80: a rank-4 tier other than shared-subscription-enterprise; widen this file';
    END IF;
    IF EXISTS (SELECT 1 FROM core_platform.cp_app_tier_configs c
                 JOIN core_platform.cp_subscription_platform_limits pl ON pl.subscription_id = c.subscription_id
                WHERE pl.tier_rank >= 4
                  AND (c.max_login_users IS NOT NULL OR c.max_seats_total IS NOT NULL OR c.max_units IS NOT NULL)) THEN
        RAISE EXCEPTION '20261212-80: an ENTERPRISE tier row has a seat, agent or user cap';
    END IF;
    IF EXISTS (SELECT 1 FROM core_platform.cp_subscription_platform_limits
                WHERE tier_rank >= 4
                  AND (max_organizations IS NOT NULL OR max_businesses IS NOT NULL
                       OR max_users IS NOT NULL OR max_locations IS NOT NULL)) THEN
        RAISE EXCEPTION '20261212-80: the ENTERPRISE platform row caps capacity';
    END IF;
    IF to_regprocedure('core_platform.fn_helpdesk_seat_max(integer,jsonb)') IS NOT NULL
       AND (core_platform.fn_helpdesk_seat_max(4, NULL) IS NOT NULL
            OR core_platform.fn_helpdesk_seat_max(4, '{"max_units": 10}'::jsonb) IS NOT NULL) THEN
        RAISE EXCEPTION '20261212-80: Help Desk gives ENTERPRISE an agent maximum';
    END IF;
END $$;

COMMIT;
