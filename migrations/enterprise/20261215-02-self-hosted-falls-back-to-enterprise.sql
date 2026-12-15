-- =====================================================================
-- A self-hosted install is ENTERPRISE before its first app subscription
-- ---------------------------------------------------------------------
-- Runs on every ENTERPRISE-class database (TVS_TARGET_CLASS=enterprise), after
-- migrations/shared, so it replaces the view shared/20260924-04 defines on
-- each deploy. Same columns, same logic; ONE change: the plan a tenant falls
-- back to when no app subscription entitles it.
--
-- Shared falls back to BASIC (1 organisation, 1 business, 5 users,
-- 2 locations). On a fresh self-hosted install nobody has subscribed to an
-- app yet, so the Owner was told "businesses limit reached - Your BASIC
-- allows 1" and could not add a second business. Found on the published
-- 2026.12.0-dev1 images, 2026-12-15.
--
-- Self-hosted is recognised by the installer's own route (cell 'self-hosted',
-- silo_key 'selfhosted', written by control_plane.register_self_hosted_route
-- when the install bootstraps its Owner) -- NOT by the 'self-hosted' cell,
-- which 20261215-01 creates on every enterprise-class database, including
-- hosted ones such as bgclt. On those the CASE answers BASIC, exactly as
-- before. Read at query time, so it holds from the first sign-in, before the
-- next migrate.
--
-- Idempotent; re-runs on every deploy.
-- =====================================================================

CREATE OR REPLACE VIEW core_platform.cp_tenant_platform_limits AS
WITH fallback AS (
         -- What a tenant with no entitled app subscription falls back to:
         -- ENTERPRISE on a self-hosted install, BASIC everywhere else.
         SELECT CASE WHEN EXISTS (
                    SELECT 1 FROM control_plane.ctl_tenant_routes r
                     WHERE r.silo_key = 'selfhosted' AND r.cell_key = 'self-hosted')
                 THEN 'shared-subscription-enterprise'::text
                 ELSE 'shared-subscription-basic'::text
                END AS subscription_id
        ), entitled AS (
         SELECT aps.tenant_id,
            aps.shared_subscription_id,
            COALESCE(pl.tier_rank, 0) AS tier_rank
           FROM core_platform.cp_app_subscriptions aps
             JOIN core_platform.cp_subscriptions s_1 ON s_1.id = aps.shared_subscription_id AND s_1.delete_status = 'NOT_DELETED'::text AND s_1.is_active = true
             LEFT JOIN core_platform.cp_subscription_platform_limits pl ON pl.subscription_id = aps.shared_subscription_id
             LEFT JOIN core_platform.cp_tenants t_1 ON t_1.id = aps.tenant_id
          WHERE aps.delete_status = 'NOT_DELETED'::text AND aps.is_active = true AND (aps.is_enterprise = true OR aps.status = 'TRIALING'::text AND (t_1.free_trial_ends_at IS NULL OR (t_1.free_trial_ends_at + make_interval(days => 4)) > now()) OR (aps.status = ANY (ARRAY['ACTIVE'::text, 'PAST_DUE'::text])) AND aps.current_period_end IS NOT NULL AND (aps.current_period_end + make_interval(days => 4)) > now())
        ), best AS (
         SELECT DISTINCT ON (entitled.tenant_id) entitled.tenant_id,
            entitled.shared_subscription_id
           FROM entitled
          ORDER BY entitled.tenant_id, entitled.tier_rank DESC, entitled.shared_subscription_id
        )
 SELECT t.id AS tenant_id,
    COALESCE(b.shared_subscription_id, (SELECT fb.subscription_id FROM fallback fb)) AS subscription_id,
    COALESCE(upper(s.subscription_name), 'BASIC'::text) AS subscription_name,
    COALESCE(l.tier_rank, 1) AS tier_rank,
    l.max_organizations,
    l.max_businesses,
    l.max_users,
    l.max_locations,
    COALESCE(l.groups_enabled, false) AS groups_enabled,
    COALESCE(l.security_dashboard_enabled, false) AS security_dashboard_enabled
   FROM core_platform.cp_tenants t
     LEFT JOIN best b ON b.tenant_id = t.id
     LEFT JOIN core_platform.cp_subscriptions s ON s.id = COALESCE(b.shared_subscription_id, (SELECT fb.subscription_id FROM fallback fb))
     LEFT JOIN core_platform.cp_subscription_platform_limits l ON l.subscription_id = COALESCE(b.shared_subscription_id, (SELECT fb.subscription_id FROM fallback fb));

-- Invariant: hosted enterprise-class databases keep the BASIC fallback.
DO $$
DECLARE fb text;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM control_plane.ctl_tenant_routes
                    WHERE silo_key = 'selfhosted' AND cell_key = 'self-hosted') THEN
        SELECT subscription_id INTO fb FROM core_platform.cp_tenant_platform_limits
         WHERE tenant_id NOT IN (SELECT tenant_id FROM core_platform.cp_app_subscriptions)
         LIMIT 1;
        IF fb IS NOT NULL AND fb <> 'shared-subscription-basic' THEN
            RAISE EXCEPTION 'cp_tenant_platform_limits: hosted fallback is %, expected BASIC', fb;
        END IF;
    END IF;
END $$;
