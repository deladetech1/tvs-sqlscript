-- =====================================================================================
-- The school portal (SMS, branded MyEduGuard) moves to its own domain: every school is at
-- <label>.myeduguard.com (dev: <label>.dev.myeduguard.com), <label> being the school's
-- sms_profiles.portal_label.
--
-- The browser sends that address as Origin and the tenancy gate resolves the Origin
-- (tenancy-gate-resolves-the-origin), so without a row every portal call is refused with
-- "This address is not configured". A wildcard is right here for the same reason it is for
-- the employee portal (20261001-04) and the shops (20261125-02): every school subdomain is,
-- by design, the same answer. The school is named by the label the portal sends to
-- /sms/v1/public/portal/..., not by the route, and a label that names no school is refused
-- by the portal itself, so a typo opens nothing. A school that later moves to its own
-- database gets an exact TENANT row, and an exact row always beats the wildcard.
--
-- PLATFORM / POOLED / no tenant, no silo. Each row goes in only where its cell exists
-- (dev.myeduguard.com on uksouth-dev, myeduguard.com on uksouth-prod); a silo or
-- enterprise database without the cell skips quietly. The UPDATE flags a row that an
-- earlier run (or a hand insert) left unflagged. 20261002-01's wildcard invariant admits
-- the myeduguard.com namespace. Idempotent; safe to re-run.
-- =====================================================================================

BEGIN;

-- myeduguard.com is ours: a client's address under it is built in our namespace, so the
-- reserved labels (api, www, ...) apply there as on trovesuite.com (20261020-01).
INSERT INTO control_plane.ctl_platform_domains (domain, reason, created_by)
SELECT 'myeduguard.com', 'a product domain: the school portal, <school>.myeduguard.com', 'migration:20261211-02'
 WHERE NOT EXISTS (SELECT 1 FROM control_plane.ctl_platform_domains d WHERE d.domain = 'myeduguard.com');

INSERT INTO control_plane.ctl_tenant_routes (host, tenant_id, tier, cell_key, status, is_wildcard, cdate, ctime, cdatetime, created_by)
SELECT h.host, NULL, 'POOLED', h.cell, 'ACTIVE', true, CURRENT_DATE::text, CURRENT_TIME::text, now(), 'migration 20261211-02'
  FROM (VALUES ('dev.myeduguard.com', 'uksouth-dev'),
               ('myeduguard.com',     'uksouth-prod')) AS h(host, cell)
 WHERE EXISTS (SELECT 1 FROM control_plane.ctl_cells c WHERE c.cell_key = h.cell)
ON CONFLICT (host) DO NOTHING;

UPDATE control_plane.ctl_tenant_routes
   SET is_wildcard = true,
       udatetime   = now(),
       updated_by  = 'migration 20261211-02'
 WHERE host IN ('dev.myeduguard.com', 'myeduguard.com')
   AND is_wildcard IS DISTINCT FROM true;

-- Invariants (not counts): a school-portal wildcard is ours, pooled and pinned to nobody.
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM control_plane.ctl_tenant_routes
                WHERE host IN ('dev.myeduguard.com', 'myeduguard.com')
                  AND (NOT is_wildcard OR route_kind <> 'PLATFORM' OR tier <> 'POOLED'
                       OR tenant_id IS NOT NULL OR silo_key IS NOT NULL)) THEN
        RAISE EXCEPTION 'a school-portal domain is not a pooled platform wildcard';
    END IF;
END $$;

COMMIT;
