-- 20261214-01-billing-catch-up-marker.sql
-- A marker the nightly bill run asks before using the 2026-12-13 billing rules.
--
-- tvs-coreplatform-bk (2026-12-13) changed the bill run:
--   * PAST_DUE subscriptions whose period ended with no bill raised get a
--     catch-up bill, due when it is raised, and their grace clock restarts then;
--   * renewal lines carry due_at (the moment the grace clock starts);
--   * a failed charge flips to PAST_DUE only what now has an owed bill, not every
--     ACTIVE subscription of the tenant;
--   * only subscriptions the generator can reach (deployed, priced) are billed.
--
-- One Core backend and one bill-run function serve the pooled database AND every
-- silo database. A silo's migrations can be held back while the shared code
-- ships (bgclt, release 2026-12-13). This function existing is the database's
-- consent to the new rules: where it is missing the bill run runs exactly the
-- old logic, and the first deploy that brings this file switches it on.
--
-- Read with to_regprocedure('core_platform.fn_billing_catch_up_enabled()'), so
-- nobody needs EXECUTE on it. Idempotent; safe to re-run on every deploy.

CREATE OR REPLACE FUNCTION core_platform.fn_billing_catch_up_enabled()
RETURNS boolean
LANGUAGE sql
IMMUTABLE
AS $$ SELECT true $$;

COMMENT ON FUNCTION core_platform.fn_billing_catch_up_enabled() IS
    'Marker: this database takes the 2026-12-13 bill-run rules (catch-up bills for '
    'stuck PAST_DUE, due_at on renewal lines, owed-only dunning flip, generator reach). '
    'Missing = the bill run keeps the old logic. See tvs-coreplatform-bk func/function_app.py.';

DO $$
BEGIN
    IF to_regprocedure('core_platform.fn_billing_catch_up_enabled()') IS NULL THEN
        RAISE EXCEPTION '20261214-01: fn_billing_catch_up_enabled() was not created';
    END IF;
END $$;
