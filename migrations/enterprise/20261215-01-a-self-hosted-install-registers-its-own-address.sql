-- =====================================================================
-- A self-hosted install registers its own address
-- ---------------------------------------------------------------------
-- Runs on every ENTERPRISE database (TVS_TARGET_CLASS=enterprise), never on
-- the hosted platform.
--
-- The bootstrap command (tvs-coreplatform-bk: python -m src.bootstrap.owner)
-- creates the install's first tenant the way signup does, and signup binds the
-- address the request arrived at to the new tenant (reconcile_route_tenant).
-- On a fresh install that address has no route yet, so something has to write
-- one first. The application roles cannot INSERT into ctl_tenant_routes (only
-- the migrator can), so this is a SECURITY DEFINER function with a narrow job:
--
--   * one cell, 'self-hosted', for the install (POOLED: the pod's own database);
--   * a TENANT route for the install's host, POOLED, carrying the placeholder
--     tenant id 'tnt_selfhosted' until signup binds it. silo_key 'selfhosted'
--     is what makes that id read as a placeholder everywhere the code already
--     recognises one (tnt_<silo_key>: sign-in scoping, signup's bind), and
--     keeps the address fixed when the tenant is renamed. POOLED still means
--     the pod's own database: only the SILO_* tiers have one of their own;
--   * refuses a host that already exists as a PLATFORM address or that already
--     names a real tenant -- the same rule reconcile_route_tenant keeps;
--   * re-running for a route still on the placeholder is not an error.
--
-- Kept out of migrations/shared on purpose: on the hosted platform nothing may
-- create a route from inside an app.
--
-- Idempotent; re-runs on every deploy.
-- =====================================================================

INSERT INTO control_plane.ctl_cells
    (cell_key, region, api_base, status, cdate, ctime, cdatetime, created_by)
VALUES
    ('self-hosted', 'local', NULL, 'ACTIVE',
     CURRENT_DATE::text, CURRENT_TIME::text, CURRENT_TIMESTAMP, 'migration')
ON CONFLICT (cell_key) DO NOTHING;

CREATE OR REPLACE FUNCTION control_plane.register_self_hosted_route(
    p_host text, p_created_by text DEFAULT NULL)
RETURNS control_plane.ctl_tenant_routes
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'control_plane', 'pg_catalog'
AS $$
DECLARE
    h text := lower(btrim(coalesce(p_host, '')));
    r control_plane.ctl_tenant_routes;
BEGIN
    -- Normalised the way the resolver stores hosts: no port, no trailing dot.
    h := regexp_replace(h, ':[0-9]+$', '');
    h := rtrim(h, '.');
    IF h = '' OR h !~ '^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$' THEN
        RAISE EXCEPTION 'not a usable host: %', p_host
            USING ERRCODE = 'invalid_parameter_value';
    END IF;

    SELECT * INTO r FROM control_plane.ctl_tenant_routes WHERE host = h;
    IF FOUND THEN
        IF r.route_kind <> 'TENANT' THEN
            RAISE EXCEPTION 'host % is a platform address', h
                USING ERRCODE = 'check_violation';
        END IF;
        IF r.tenant_id IS NOT NULL AND r.tenant_id <> 'tnt_selfhosted' THEN
            RAISE EXCEPTION 'host % already points at tenant %', h, r.tenant_id
                USING ERRCODE = 'check_violation';
        END IF;
        RETURN r;
    END IF;

    INSERT INTO control_plane.ctl_tenant_routes
        (host, tenant_id, tier, cell_key, status, route_kind, silo_key,
         cdate, ctime, cdatetime, created_by)
    VALUES
        (h, 'tnt_selfhosted', 'POOLED', 'self-hosted', 'ACTIVE', 'TENANT', 'selfhosted',
         CURRENT_DATE::text, CURRENT_TIME::text, CURRENT_TIMESTAMP,
         coalesce(p_created_by, session_user))
    RETURNING * INTO r;
    RETURN r;
END
$$;

COMMENT ON FUNCTION control_plane.register_self_hosted_route(text, text) IS
    'Self-hosted bootstrap: a TENANT/POOLED route for the install host on the placeholder tnt_selfhosted. Enterprise databases only.';

REVOKE ALL ON FUNCTION control_plane.register_self_hosted_route(text, text) FROM PUBLIC;
DO $$
DECLARE grp text;
BEGIN
    -- This database's own group(s) only, never every tvs_app_% in the cluster.
    FOR grp IN SELECT control_plane.app_groups_here()
    LOOP
        EXECUTE format(
            'GRANT EXECUTE ON FUNCTION control_plane.register_self_hosted_route(text, text) TO %I',
            grp);
    END LOOP;
END $$;
