-- =====================================================================
-- Premium always takes more seats; metered apps have no user cap
-- ---------------------------------------------------------------------
-- Owner decision 2026-12-12 ("with premium going we should be able to add
-- more seats"). Before this, five apps had a hard user cap with no way past
-- it: the next user was refused, and the only bigger plan, Enterprise, means
-- self-hosting.
--
--   TroveChat   extra user $1.50 on Advance (up to 50), $1.25 on Premium
--   Office      extra user $2.50 on Premium
--   QPickStore  extra staff $4 on Premium
--   (Premium has no maximum; Basic and Advance keep their caps as the step
--   up, except TroveChat Advance.)
--
--   HMS and ZelosHR: no user cap on any plan (max_login_users NULL). They are
--   billed per room and per employee, so the people using them are already
--   paid for; ZelosHR still carried 6 / 12 / 24 from per-location days.
--
-- Applied ONCE per database under decision_key
-- '2026-12-12-premium-extra-seats' with history rows (source MIGRATION);
-- after that the console owns these values and a re-run changes nothing.
-- Columns come from shared/20261212-10. Idempotent; safe to re-run.
-- =====================================================================
BEGIN;

DO $$
DECLARE
    applied int := 0;
BEGIN
    IF EXISTS (SELECT 1 FROM core_platform.cp_price_list_changes
                WHERE decision_key = '2026-12-12-premium-extra-seats') THEN
        RAISE NOTICE '20261212-70: applied here already; the console owns these terms now';
        RETURN;
    END IF;

    CREATE TEMP TABLE _st (
        app_id text, plan text,
        extra_seat_price numeric, max_seats_total integer,
        clear_max_users boolean, reason text) ON COMMIT DROP;
    INSERT INTO _st VALUES
        ('app-trovechat',  'ADVANCE', 1.50,   50, false, 'Owner decision 2026-12-12: TroveChat Advance extra user $1.50, up to 50'),
        ('app-trovechat',  'PREMIUM', 1.25, NULL, false, 'Owner decision 2026-12-12: TroveChat Premium extra user $1.25, no maximum'),
        ('app-office',     'PREMIUM', 2.50, NULL, false, 'Owner decision 2026-12-12: Office Premium extra user $2.50, no maximum'),
        ('app-qpickstore', 'PREMIUM', 4.00, NULL, false, 'Owner decision 2026-12-12: QPickStore Premium extra staff $4, no maximum'),
        ('app-hms',        'BASIC',   NULL, NULL, true,  'Owner decision 2026-12-12: HMS has no user cap (billed per room)'),
        ('app-hms',        'ADVANCE', NULL, NULL, true,  'Owner decision 2026-12-12: HMS has no user cap (billed per room)'),
        ('app-hms',        'PREMIUM', NULL, NULL, true,  'Owner decision 2026-12-12: HMS has no user cap (billed per room)'),
        ('app-zeloshr',    'BASIC',   NULL, NULL, true,  'Owner decision 2026-12-12: ZelosHR has no user cap (billed per employee)'),
        ('app-zeloshr',    'ADVANCE', NULL, NULL, true,  'Owner decision 2026-12-12: ZelosHR has no user cap (billed per employee)'),
        ('app-zeloshr',    'PREMIUM', NULL, NULL, true,  'Owner decision 2026-12-12: ZelosHR has no user cap (billed per employee)');

    CREATE TEMP TABLE _hit ON COMMIT DROP AS
    SELECT c.*, st.extra_seat_price AS n_esp, st.max_seats_total AS n_mst,
           st.clear_max_users, st.reason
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
           h.max_login_users, CASE WHEN h.clear_max_users THEN NULL ELSE h.max_login_users END,
           h.min_units, h.min_units,
           jsonb_build_object('extra_seat_price', h.extra_seat_price, 'max_seats_total', h.max_seats_total),
           jsonb_build_object('extra_seat_price', COALESCE(h.n_esp, h.extra_seat_price),
                              'max_seats_total', CASE WHEN h.n_esp IS NOT NULL THEN h.n_mst ELSE h.max_seats_total END),
           h.reason, 'migration:20261212-70', 'MIGRATION', '2026-12-12-premium-extra-seats'
      FROM _hit h;

    UPDATE core_platform.cp_app_tier_configs c
       SET extra_seat_price = COALESCE(h.n_esp, c.extra_seat_price),
           -- a row given a seat price takes its maximum as stated (NULL = none)
           max_seats_total  = CASE WHEN h.n_esp IS NOT NULL THEN h.n_mst ELSE c.max_seats_total END,
           max_login_users  = CASE WHEN h.clear_max_users THEN NULL ELSE c.max_login_users END
      FROM _hit h
     WHERE h.id = c.id;
    GET DIAGNOSTICS applied = ROW_COUNT;

    -- Recorded even on a database without these apps, so a later deploy does
    -- not apply the decision over a console edit.
    IF NOT EXISTS (SELECT 1 FROM core_platform.cp_price_list_changes
                    WHERE decision_key = '2026-12-12-premium-extra-seats') THEN
        INSERT INTO core_platform.cp_price_list_changes
            (kind, config_id, app_id, subscription_id, reason, changed_by, source, decision_key)
        VALUES ('APP_TIER', 'none', 'app-trovechat', '*',
                'Owner decision 2026-12-12 recorded on a database without these apps',
                'migration:20261212-70', 'MIGRATION', '2026-12-12-premium-extra-seats');
    END IF;

    -- Invariant over this decision: no hosted Premium row of these apps is
    -- left a dead end (it is uncapped or sells seats).
    IF EXISTS (SELECT 1 FROM core_platform.cp_app_tier_configs c
                 JOIN core_platform.cp_subscriptions p ON p.id = c.subscription_id
                WHERE c.delete_status = 'NOT_DELETED'
                  AND upper(p.subscription_name) = 'PREMIUM'
                  AND c.app_id IN ('app-trovechat', 'app-office', 'app-qpickstore', 'app-hms', 'app-zeloshr')
                  AND c.max_login_users IS NOT NULL
                  AND c.extra_seat_price IS NULL) THEN
        RAISE EXCEPTION '20261212-70: a Premium plan is still a hard user cap';
    END IF;

    RAISE NOTICE '20261212-70: % tier row(s) changed here', applied;
END $$;

COMMIT;
