-- The production addresses of the apps that went to production on 2026-12-10 (phase 2):
-- TroveChat, Help Desk, SCM, Manufacturing, SMS, HMS, Hospital (website CloudHAMS), Office and
-- Workflows.
--
-- Each app's "joins the platform" migration gave its frontend and API PLATFORM rows for dev
-- only (<app>.dev.trovesuite.com and api.<app>.dev.trovesuite.com, cell uksouth-dev). On
-- production Core Platform would resolve their Origin to no route, so the gate (enforcing or
-- not) has nothing to say about them. Same pattern as 20261019-49 for CRM, Projects,
-- Invoicing, Expenses and Accounting.
--
-- Only *.trovesuite.com production hosts; the labels are already reserved by the apps' own
-- migrations. Rows go in only where the uksouth-prod cell exists (every pooled database has
-- it; a silo or enterprise database without it skips quietly).
--
-- Idempotent; safe to re-run.

BEGIN;

INSERT INTO control_plane.ctl_tenant_routes (host, tenant_id, tier, cell_key, status, is_wildcard, cdate, ctime, cdatetime, created_by)
SELECT h.host, NULL, 'POOLED', 'uksouth-prod', 'ACTIVE', false, CURRENT_DATE::text, CURRENT_TIME::text, now(), 'migration 20261210-01'
  FROM (VALUES
        ('trovechat.trovesuite.com'), ('api.trovechat.trovesuite.com'),
        ('helpdesk.trovesuite.com'),  ('api.helpdesk.trovesuite.com'),
        ('scm.trovesuite.com'),       ('api.scm.trovesuite.com'),
        ('mfg.trovesuite.com'),       ('api.mfg.trovesuite.com'),
        ('sms.trovesuite.com'),       ('api.sms.trovesuite.com'),
        ('hms.trovesuite.com'),       ('api.hms.trovesuite.com'),
        ('hospital.trovesuite.com'),  ('api.hospital.trovesuite.com'),
        ('cloudhams.trovesuite.com'),
        ('office.trovesuite.com'),    ('api.office.trovesuite.com'),
        ('workflows.trovesuite.com')
       ) AS h(host)
 WHERE EXISTS (SELECT 1 FROM control_plane.ctl_cells c WHERE c.cell_key = 'uksouth-prod')
ON CONFLICT (host) DO NOTHING;

-- Invariant (not a count): none of these addresses may belong to a tenant or be a wildcard.
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM control_plane.ctl_tenant_routes
                WHERE created_by = 'migration 20261210-01'
                  AND (tenant_id IS NOT NULL OR is_wildcard)) THEN
        RAISE EXCEPTION 'a phase-2 production product address has been given to a tenant or a wildcard';
    END IF;
END $$;

COMMIT;
