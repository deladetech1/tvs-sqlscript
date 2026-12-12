-- =====================================================================
-- Features that move between plans, and the counts plans now cap
-- ---------------------------------------------------------------------
-- Owner-approved pricing change, 2026-12-12 (decision '2026-12-12-market-prices'). Prices are
-- the console's and live in another file; this one moves FEATURES. Each earlier catalogue file
-- (20261022-75, 20261022-85, 20261029-30, 20261107-01, 20261026-01) re-inserts its rows with
-- ON CONFLICT DO UPDATE on every deploy, and migrations run in name order, so this later file
-- wins every time. Never edit those files' ranks; change them here or later.
--
--   feature                       was        now
--   hospital.insurance            ADVANCE    BASIC    NHIS and private insurance claims are how
--                                                      most clinics are paid
--   invoicing.e-invoicing         PREMIUM    ADVANCE  a tax authority's rule is no premium extra
--   accounting.multi-currency     PREMIUM    ADVANCE
--   accounting.fx-revaluation     PREMIUM    ADVANCE  goes with multi-currency
--   mfg.costing                   ADVANCE    BASIC    standard costing: cost sets, roll-ups,
--                                                      actual cost and variances (one feature)
--
-- The accounting audit trail stays PREMIUM (owner, 2026-10-22). hospital.multi-facility is
-- retired by 20261212-21 (the API no longer gates on it).
--
-- Counts capped per plan (enforced by the API, tvs-shared-apps-bk entitle.Limit; a ceiling on
-- creating, never a cut, so a business already over keeps what it has):
--   SCM warehouses            2 / 5 / unlimited
--   Manufacturing plants      1 / 1 / 3          (mfg.multi-plant; extra plants sold later)
--   Manufacturing stations    5 / 20 / unlimited (shop-floor tablets; mfg.mfg_stations below)
-- The descriptions below say so on the plan comparison page.
--
-- Idempotent; safe to re-run.
-- =====================================================================

BEGIN;

-- ================================================================== ranks
UPDATE core_platform.cp_app_feature_catalog f
   SET min_tier_rank = v.rank, description = coalesce(v.descr, f.description)
  FROM (VALUES
        ('hospital.insurance',        'app-hospital',   1, NULL::text),
        ('invoicing.e-invoicing',     'app-invoicing',  2, NULL),
        ('accounting.multi-currency', 'app-accounting', 2, NULL),
        ('accounting.fx-revaluation', 'app-accounting', 2, NULL),
        ('mfg.costing',               'app-mfg',        1, 'Standard cost sets, cost roll-ups, actual cost and variances'),
        ('scm.warehouses',            'app-scm',        1, 'Warehouses and their addresses: 2 on Basic, 5 on Advance, as many as you need on Premium'),
        ('mfg.shop-floor',            'app-mfg',        1, 'Offline tablet stations (5 on Basic, 20 on Advance, as many as you need on Premium; operators sign in free), work instructions, quantities, scrap and downtime'),
        ('mfg.multi-plant',           'app-mfg',        3, 'Up to 3 plants per business (1 on Basic and Advance), cross-plant planning')
       ) AS v(key, app, rank, descr)
 WHERE f.feature_key = v.key AND f.app_id = v.app
   AND (f.min_tier_rank IS DISTINCT FROM v.rank OR (v.descr IS NOT NULL AND f.description IS DISTINCT FROM v.descr));

-- ======================================================= shop-floor stations
-- A station is one shop-floor device (tablet, kiosk PC) that a business has put to work: the
-- station app registers it by the device id it makes once and keeps (tvs-mfg-ft offline/queue.ts).
-- Plans cap how many are live; retiring one frees its place. The operators who sign in at a
-- station are not what is counted.
CREATE TABLE IF NOT EXISTS mfg.mfg_stations (
    id              text PRIMARY KEY DEFAULT gen_random_uuid()::text,
    tenant_id       text NOT NULL,
    org_id          text,
    bus_id          text NOT NULL,
    device_id       text NOT NULL,
    name            text NOT NULL,
    plant_id        text REFERENCES mfg.mfg_plants (id),
    work_center_id  text REFERENCES mfg.mfg_work_centers (id),
    last_seen_at    timestamptz NOT NULL DEFAULT now(),
    last_seen_by    text,
    retired_at      timestamptz,
    retired_by      text,
    cdatetime       timestamptz NOT NULL DEFAULT now(),
    created_by      text,
    updated_at      timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT mfg_stations_device_len CHECK (length(device_id) BETWEEN 1 AND 100),
    CONSTRAINT mfg_stations_name_len CHECK (length(btrim(name)) BETWEEN 1 AND 120)
);
CREATE UNIQUE INDEX IF NOT EXISTS mfg_stations_device_uq ON mfg.mfg_stations (bus_id, device_id);
CREATE INDEX IF NOT EXISTS mfg_stations_live_ix ON mfg.mfg_stations (bus_id) WHERE retired_at IS NULL;

-- ============================================================== invariants
DO $$
DECLARE bad text;
BEGIN
    SELECT string_agg(v.key || ' at ' || coalesce(f.min_tier_rank::text, 'missing'), ', ') INTO bad
      FROM (VALUES ('hospital.insurance', 1), ('invoicing.e-invoicing', 2), ('accounting.multi-currency', 2),
                   ('accounting.fx-revaluation', 2), ('mfg.costing', 1), ('accounting.audit-trail', 3)) AS v(key, rank)
      LEFT JOIN core_platform.cp_app_feature_catalog f ON f.feature_key = v.key AND f.is_active
     WHERE f.min_tier_rank IS DISTINCT FROM v.rank;
    IF bad IS NOT NULL THEN
        RAISE EXCEPTION 'plan moves of 2026-12-12 did not hold: %', bad;
    END IF;
    IF EXISTS (SELECT 1 FROM core_platform.cp_app_feature_catalog
                WHERE app_id IN ('app-hospital', 'app-invoicing', 'app-accounting', 'app-mfg', 'app-scm')
                  AND is_active AND min_tier_rank > 3) THEN
        RAISE EXCEPTION 'a feature is gated at ENTERPRISE, which buys no features';
    END IF;
END $$;

COMMIT;
