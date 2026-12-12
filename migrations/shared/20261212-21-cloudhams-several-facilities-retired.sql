-- =====================================================================
-- CloudHams: "Several Facilities" is no longer a plan feature
-- ---------------------------------------------------------------------
-- Owner decision 2026-12-12 (market prices): a CloudHams facility is a Core
-- location (one facility per location since 2026-12-10) and each one is
-- billed (shared/20261210-03), so running several is not something a plan
-- unlocks. The hospital.multi-facility gate is dropped from the API
-- (tvs-shared-apps-bk internal/apps/hospital/plan.go); this file retires its
-- catalogue row so the App Store and plan comparison stop listing it as an
-- Advance feature.
--
-- shared/20261107-01 inserts the row and sets is_active = true on every
-- deploy; this file runs after it, so it wins (later migration wins). The
-- row is kept (inactive), not deleted, so 20261107-01's upsert stays a
-- plain update. Only this one catalogue row is touched.
--
-- Idempotent; safe to re-run on every deploy.
-- =====================================================================
BEGIN;

UPDATE core_platform.cp_app_feature_catalog
   SET is_active = false
 WHERE feature_key = 'hospital.multi-facility'
   AND is_active IS DISTINCT FROM false;

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM core_platform.cp_app_feature_catalog
                WHERE feature_key = 'hospital.multi-facility' AND is_active) THEN
        RAISE EXCEPTION 'hospital.multi-facility is still a live plan feature';
    END IF;
END $$;

COMMIT;
