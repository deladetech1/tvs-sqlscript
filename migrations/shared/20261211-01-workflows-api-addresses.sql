-- Workflows' own API addresses: api.workflows.dev.trovesuite.com (dev) and
-- api.workflows.trovesuite.com (production).
--
-- Workflows moved from Core Platform to its own Go API on 2026-12-10/11 (tvs-shared-apps-bk
-- internal/apps/workflows). 20261111-41 gave only the website a route, because the API was then
-- Core's (api.coreplatform.<domain>). The API's own host had no row, so with the tenancy gate
-- enforcing (dev) every request that carries no Origin -- an incoming webhook, a vendor trigger, a
-- "Wait for a callback" URL, inbound mail, a public API call -- was refused 404 "This address is
-- not configured" before its handler ran. Core's forwards of the old /api/v1/workflow-hooks/* and
-- /api/v1/public/* addresses land there too.
--
-- PLATFORM rows (no tenant), as for every other app's API host (20261020-24, 20261210-01). Each
-- goes in only where its cell exists, so a silo or enterprise database without it skips quietly.
--
-- Idempotent; safe to re-run.

BEGIN;

INSERT INTO control_plane.ctl_reserved_labels (label, reason, created_by)
SELECT 'workflows', 'a product: workflows.<domain> and api.workflows.<domain>', 'migration:20261211-01'
 WHERE NOT EXISTS (SELECT 1 FROM control_plane.ctl_reserved_labels r WHERE r.label = 'workflows');

INSERT INTO control_plane.ctl_tenant_routes (host, tenant_id, tier, cell_key, status, is_wildcard, cdate, ctime, cdatetime, created_by)
SELECT h.host, NULL, 'POOLED', h.cell, 'ACTIVE', false, CURRENT_DATE::text, CURRENT_TIME::text, now(), 'migration 20261211-01'
  FROM (VALUES ('api.workflows.dev.trovesuite.com', 'uksouth-dev'),
               ('api.workflows.trovesuite.com',     'uksouth-prod')) AS h(host, cell)
 WHERE EXISTS (SELECT 1 FROM control_plane.ctl_cells c WHERE c.cell_key = h.cell)
ON CONFLICT (host) DO NOTHING;

-- Invariant (not a count): neither address may belong to a tenant or be a wildcard.
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM control_plane.ctl_tenant_routes
                WHERE host IN ('api.workflows.dev.trovesuite.com', 'api.workflows.trovesuite.com')
                  AND (tenant_id IS NOT NULL OR is_wildcard)) THEN
        RAISE EXCEPTION 'a Workflows API address has been given to a tenant or a wildcard';
    END IF;
END $$;

COMMIT;
