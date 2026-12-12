-- ZelosHR: the plan an ORGANISATION is on is the plan it is billed on.
--
-- ZelosHR's people, and its bill, belong to the organisation. Core bills the org's employees
-- ONCE, on one subscription (tvs-coreplatform-bk app/src/utils/billing_unit.py,
-- counted_employees): among the org's ZelosHR subscriptions that are not deleted, the oldest
-- (cdatetime, then id) whose status is ACTIVE, PAST_DUE or PENDING_PAYMENT; when there is none,
-- the oldest TRIALING one. Every other business's subscription pays only its minimum.
--
-- So what ZelosHR unlocks (20261212-41) must be THAT subscription's tier for the whole
-- organisation, whichever business a request names. Before this, the API read the tier of the
-- business in the bus-id header, and switching business could unlock a higher plan than the one
-- the employees are billed on.
--
-- The tier counts only while that subscription is entitled right now, by the same test as
-- core_platform.cp_business_app_tier (20260821-02): enterprise, or a trial that has not ended,
-- or ACTIVE / PAST_DUE inside its period. A billed subscription that is not entitled (e.g.
-- PENDING_PAYMENT, or its period ran out) answers rank 0: nothing beyond what every plan has is
-- unlocked, and a newer subscription of another business does not stand in for it.
--
-- KEEP THE SELECTION IN STEP with counted_employees (its ORDER BY and status list). The API
-- (tvs-zeloshr-admin-bk Shared/Plan/PlanReader.cs) calls only these functions, so the rule lives
-- in one place in SQL.
--
-- Idempotent: CREATE OR REPLACE; re-runs on every deploy.

BEGIN;

CREATE OR REPLACE FUNCTION core_platform.fn_zeloshr_billed_subscription(p_tenant_id text, p_org_id text)
RETURNS TABLE (app_subscription_id text, business_id text, status text, tier_rank integer)
LANGUAGE sql STABLE AS $$
    WITH billed AS (
        SELECT s.*
          FROM core_platform.cp_app_subscriptions s
          JOIN core_platform.cp_businesses b
            ON b.id = s.business_id AND b.tenant_id = s.tenant_id
         WHERE s.tenant_id = p_tenant_id
           AND s.app_id = 'app-zeloshr'
           AND b.org_id = p_org_id
           AND s.delete_status = 'NOT_DELETED'
           AND s.status IN ('ACTIVE', 'PAST_DUE', 'PENDING_PAYMENT', 'TRIALING')
         ORDER BY (s.status IN ('ACTIVE', 'PAST_DUE', 'PENDING_PAYMENT')) DESC,
                  s.cdatetime ASC NULLS LAST, s.id ASC
         LIMIT 1
    )
    SELECT billed.id, billed.business_id, billed.status,
           CASE WHEN billed.is_active = true
                 AND sub.id IS NOT NULL
                 AND (billed.is_enterprise = true
                      OR (billed.status = 'TRIALING'
                          AND (t.free_trial_ends_at IS NULL OR t.free_trial_ends_at > now()))
                      OR (billed.status IN ('ACTIVE', 'PAST_DUE')
                          AND billed.current_period_end IS NOT NULL
                          AND billed.current_period_end > now()))
                THEN COALESCE(pl.tier_rank, 0)
                ELSE 0
           END
      FROM billed
      LEFT JOIN core_platform.cp_subscriptions sub
        ON sub.id = billed.shared_subscription_id
       AND sub.delete_status = 'NOT_DELETED' AND sub.is_active = true
      LEFT JOIN core_platform.cp_subscription_platform_limits pl
        ON pl.subscription_id = billed.shared_subscription_id
      LEFT JOIN core_platform.cp_tenants t
        ON t.id = billed.tenant_id
$$;

COMMENT ON FUNCTION core_platform.fn_zeloshr_billed_subscription(text, text) IS
    'The ZelosHR subscription an organisation is billed on (Core counted_employees rule) and its tier rank while entitled, else 0. Shared/20261212-44.';

-- The org's ZelosHR plan rank: 0 = nothing beyond what every plan has.
CREATE OR REPLACE FUNCTION core_platform.fn_zeloshr_plan_rank(p_tenant_id text, p_org_id text)
RETURNS integer
LANGUAGE sql STABLE AS $$
    SELECT COALESCE((SELECT tier_rank FROM core_platform.fn_zeloshr_billed_subscription(p_tenant_id, p_org_id)), 0)
$$;

COMMENT ON FUNCTION core_platform.fn_zeloshr_plan_rank(text, text) IS
    'The tier rank that decides what ZelosHR unlocks for a whole organisation: the billed subscription''s (fn_zeloshr_billed_subscription). Shared/20261212-44.';

-- Readable by the apps the same way as the view it mirrors.
DO $$
DECLARE r text;
BEGIN
    FOR r IN SELECT grantee FROM information_schema.role_table_grants
              WHERE table_schema = 'core_platform' AND table_name = 'cp_business_app_tier' AND privilege_type = 'SELECT'
                AND grantee NOT IN ('PUBLIC', current_user)
    LOOP
        EXECUTE format('GRANT EXECUTE ON FUNCTION core_platform.fn_zeloshr_billed_subscription(text, text) TO %I', r);
        EXECUTE format('GRANT EXECUTE ON FUNCTION core_platform.fn_zeloshr_plan_rank(text, text) TO %I', r);
    END LOOP;
END $$;

COMMIT;
