-- =====================================================================
-- LoanDrift sign-ins: 5 / 10 / unlimited
-- ---------------------------------------------------------------------
-- Owner decision 2026-12-12: LoanDrift's plans allow 5 (Basic), 10 (Advance)
-- and unlimited (Premium) users, as its public page has always said. The
-- price list carried 6 / 12 / 24 from launch. Prices are unchanged.
--
-- Lowering a cap removes nobody: users already holding access keep it; the
-- cap is checked only when access is added or a plan is changed.
--
-- Applied ONCE per database under decision_key '2026-12-12-loandrift-users'
-- with history rows (source MIGRATION); after that the console owns these
-- values. Idempotent; safe to re-run.
-- =====================================================================
BEGIN;

DO $$
DECLARE
    applied int := 0;
BEGIN
    IF EXISTS (SELECT 1 FROM core_platform.cp_price_list_changes
                WHERE decision_key = '2026-12-12-loandrift-users') THEN
        RAISE NOTICE '20261212-95: applied here already; the console owns these terms now';
        RETURN;
    END IF;

    CREATE TEMP TABLE _st (
        app_id text, plan text,
        extra_seat_price numeric, max_seats_total integer,
        clear_max_users boolean, reason text, new_max_users integer DEFAULT NULL) ON COMMIT DROP;
    INSERT INTO _st VALUES
        ('app-loandrift', 'BASIC',   NULL, NULL, false, 'Owner decision 2026-12-12: LoanDrift Basic allows 5 users', 5),
        ('app-loandrift', 'ADVANCE', NULL, NULL, false, 'Owner decision 2026-12-12: LoanDrift Advance allows 10 users', 10),
        ('app-loandrift', 'PREMIUM', NULL, NULL, true,  'Owner decision 2026-12-12: LoanDrift Premium has no user limit', NULL);

    CREATE TEMP TABLE _hit ON COMMIT DROP AS
    SELECT c.*, st.extra_seat_price AS n_esp, st.max_seats_total AS n_mst,
           st.clear_max_users, st.reason, st.new_max_users
      FROM core_platform.cp_app_tier_configs c
      JOIN core_platform.cp_subscriptions p ON p.id = c.subscription_id
      JOIN _st st ON st.app_id = c.app_id AND st.plan = upper(p.subscription_name)
     WHERE c.delete_status = 'NOT_DELETED';

    INSERT INTO core_platform.cp_price_list_changes
        (kind, config_id, app_id, subscription_id, old_price, new_price, old_rate, new_rate,
         old_max_login_users, new_max_login_users, old_min_units, new_min_units,
         old_terms, new_terms, reason, changed_by, source, decision_key)
    SELECT 'APP_TIER', h.id, h.app_id, h.subscription_id,
           h.price, h.price, h.rate, h.rate,
           h.max_login_users, CASE WHEN h.clear_max_users THEN NULL ELSE COALESCE(h.new_max_users, h.max_login_users) END,
           h.min_units, h.min_units,
           jsonb_build_object('extra_seat_price', h.extra_seat_price, 'max_seats_total', h.max_seats_total),
           jsonb_build_object('extra_seat_price', COALESCE(h.n_esp, h.extra_seat_price),
                              'max_seats_total', CASE WHEN h.n_esp IS NOT NULL THEN h.n_mst ELSE h.max_seats_total END),
           h.reason, 'migration:20261212-95', 'MIGRATION', '2026-12-12-loandrift-users'
      FROM _hit h;

    UPDATE core_platform.cp_app_tier_configs c
       SET extra_seat_price = COALESCE(h.n_esp, c.extra_seat_price),
           -- a row given a seat price takes its maximum as stated (NULL = none)
           max_seats_total  = CASE WHEN h.n_esp IS NOT NULL THEN h.n_mst ELSE c.max_seats_total END,
           max_login_users  = CASE WHEN h.clear_max_users THEN NULL ELSE COALESCE(h.new_max_users, c.max_login_users) END
      FROM _hit h
     WHERE h.id = c.id;
    GET DIAGNOSTICS applied = ROW_COUNT;

    -- Recorded even on a database without these apps, so a later deploy does
    -- not apply the decision over a console edit.
    IF NOT EXISTS (SELECT 1 FROM core_platform.cp_price_list_changes
                    WHERE decision_key = '2026-12-12-loandrift-users') THEN
        INSERT INTO core_platform.cp_price_list_changes
            (kind, config_id, app_id, subscription_id, reason, changed_by, source, decision_key)
        VALUES ('APP_TIER', 'none', 'app-loandrift', '*',
                'Owner decision 2026-12-12 recorded on a database without these apps',
                'migration:20261212-95', 'MIGRATION', '2026-12-12-loandrift-users');
    END IF;

    -- Invariant over this decision: LoanDrift's hosted plans read 5 / 10 / none.
    IF EXISTS (SELECT 1 FROM core_platform.cp_app_tier_configs c
                 JOIN core_platform.cp_subscriptions p ON p.id = c.subscription_id
                WHERE c.delete_status = 'NOT_DELETED' AND c.app_id = 'app-loandrift'
                  AND c.max_login_users IS DISTINCT FROM
                      CASE upper(p.subscription_name) WHEN 'BASIC' THEN 5 WHEN 'ADVANCE' THEN 10 ELSE NULL END
                  AND upper(p.subscription_name) IN ('BASIC', 'ADVANCE', 'PREMIUM')) THEN
        RAISE EXCEPTION '20261212-95: LoanDrift user caps are not 5 / 10 / unlimited';
    END IF;

    RAISE NOTICE '20261212-95: % tier row(s) changed here', applied;
END $$;

COMMIT;
