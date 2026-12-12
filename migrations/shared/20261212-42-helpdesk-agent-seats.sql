-- 20261212-42-helpdesk-agent-seats.sql
--
-- Help Desk is billed PER AGENT (owner's price decision 2026-12-12). A plan includes 3 / 8 / 10
-- agents and extras are paid; Basic stops at 10 agents, Advance and Premium have no hard maximum.
-- Requesters and portal customers are never agents: free and unlimited.
--
-- An AGENT is an active user (cp_users.is_active, not deleted, not an automation account) who
-- holds a Help Desk role that works tickets, directly or through a group:
--   role-subscribed-app-helpdesk-admin, role-helpdesk-service-manager, role-helpdesk-agent,
--   role-helpdesk-collaborator
-- Roles are the tenant's, so agents are counted per tenant. The same definition is in
-- tvs-shared-apps-bk internal/apps/helpdesk/seats.go (GET /helpdesk/v1/agents/seats) and in Core's
-- bill (core_platform.fn_helpdesk_billable_agents).
--
-- This file:
--   * core_platform.fn_helpdesk_agent_count(tenant): that count;
--   * core_platform.fn_helpdesk_agent_cap(tenant): the most agents the tenant's Help Desk plans
--     allow (NULL: no maximum, or no Help Desk subscription). Per business it is the seat maximum
--     column of cp_app_tier_configs when the billing migration has added it (NULL there = no
--     maximum), else the included agents (3 / 8 / 10). The column names are read through to_jsonb,
--     so this file works before and after that migration. Across businesses the most generous wins;
--   * triggers on cp_assign_roles and cp_user_groups that refuse a change which would bring in an
--     agent past that maximum. What is already there is never touched (a downgrade keeps its
--     agents; it just cannot add more).
--
-- Idempotent; re-runs on every deploy. Asserts no row counts.

BEGIN;

CREATE OR REPLACE FUNCTION core_platform.fn_helpdesk_agent_roles()
RETURNS text[] LANGUAGE sql IMMUTABLE AS $$
    SELECT ARRAY['role-subscribed-app-helpdesk-admin', 'role-helpdesk-service-manager',
                 'role-helpdesk-agent', 'role-helpdesk-collaborator']::text[]
$$;

-- The tenant's agents now (excluding p_skip_user when given: "everyone but this one").
CREATE OR REPLACE FUNCTION core_platform.fn_helpdesk_agent_ids(p_tenant text)
RETURNS TABLE (user_id text) LANGUAGE sql STABLE AS $$
    SELECT u.id FROM core_platform.cp_users u
     WHERE u.tenant_id = p_tenant AND u.delete_status = 'NOT_DELETED' AND u.is_active
       AND NOT coalesce(u.is_automation, false)
       AND u.id IN (
            SELECT ar.user_id FROM core_platform.cp_assign_roles ar
             WHERE ar.tenant_id = p_tenant AND ar.role_id = ANY(core_platform.fn_helpdesk_agent_roles())
               AND ar.is_active AND ar.delete_status = 'NOT_DELETED' AND ar.user_id IS NOT NULL
            UNION
            SELECT ug.user_id FROM core_platform.cp_assign_roles ar
              JOIN core_platform.cp_user_groups ug ON ug.group_id = ar.group_id AND ug.tenant_id = ar.tenant_id
                    AND ug.is_active AND ug.delete_status = 'NOT_DELETED'
             WHERE ar.tenant_id = p_tenant AND ar.role_id = ANY(core_platform.fn_helpdesk_agent_roles())
               AND ar.is_active AND ar.delete_status = 'NOT_DELETED')
$$;

CREATE OR REPLACE FUNCTION core_platform.fn_helpdesk_agent_count(p_tenant text)
RETURNS integer LANGUAGE sql STABLE AS $$
    SELECT count(*)::int FROM core_platform.fn_helpdesk_agent_ids(p_tenant)
$$;

-- One business's maximum from its tier's config row (as jsonb). NULL = no maximum. ENTERPRISE
-- (rank 4) is the product self-hosted, never a bigger plan, so it has no maximum whatever the row
-- says (20261212-80 asserts it).
CREATE OR REPLACE FUNCTION core_platform.fn_helpdesk_seat_max(p_rank integer, p_cfg jsonb)
RETURNS integer LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    k text;
    included integer := CASE WHEN p_rank = 1 THEN 3 WHEN p_rank = 2 THEN 8 ELSE 10 END;
BEGIN
    IF p_rank >= 4 THEN
        RETURN NULL;
    END IF;
    IF p_cfg IS NOT NULL THEN
        FOREACH k IN ARRAY ARRAY['included_units', 'included_agents', 'included_seats', 'included_users'] LOOP
            IF p_cfg ? k THEN
                IF jsonb_typeof(p_cfg -> k) = 'number' THEN included := (p_cfg ->> k)::numeric::int; END IF;
                EXIT;
            END IF;
        END LOOP;
        FOREACH k IN ARRAY ARRAY['max_units', 'max_seats', 'max_agents', 'seat_max', 'max_extra_seats_total'] LOOP
            IF p_cfg ? k THEN
                IF jsonb_typeof(p_cfg -> k) = 'number' THEN RETURN (p_cfg ->> k)::numeric::int; END IF;
                RETURN NULL; -- present and empty: no hard maximum
            END IF;
        END LOOP;
    END IF;
    RETURN included; -- no seat-maximum column yet: stop at what the plan includes
END
$$;

-- The tenant's maximum: the most generous of its Help Desk businesses. NULL = no maximum (or no
-- Help Desk subscription at all: nothing to hold to).
CREATE OR REPLACE FUNCTION core_platform.fn_helpdesk_agent_cap(p_tenant text)
RETURNS integer LANGUAGE sql STABLE AS $$
    WITH per_bus AS (
        SELECT core_platform.fn_helpdesk_seat_max(t.tier_rank, to_jsonb(c)) AS cap
          FROM core_platform.cp_business_app_tier t
          LEFT JOIN core_platform.cp_app_tier_configs c ON c.app_id = t.app_id AND c.subscription_id = t.subscription_id
               AND c.delete_status = 'NOT_DELETED'
         WHERE t.tenant_id = p_tenant AND t.app_id = 'app-helpdesk' AND coalesce(t.tier_rank, 0) > 0)
    SELECT CASE WHEN NOT EXISTS (SELECT 1 FROM per_bus) OR bool_or(cap IS NULL) THEN NULL ELSE max(cap) END
      FROM per_bus
$$;

-- Refuse bringing in agents past the cap. p_new: the users this change would make agents.
CREATE OR REPLACE FUNCTION core_platform.fn_helpdesk_agent_guard(p_tenant text, p_new text[])
RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    cap integer;
    now_count integer;
    newcomers integer;
BEGIN
    IF p_new IS NULL OR cardinality(p_new) = 0 THEN RETURN; END IF;
    cap := core_platform.fn_helpdesk_agent_cap(p_tenant);
    IF cap IS NULL THEN RETURN; END IF;
    SELECT count(DISTINCT n) INTO newcomers
      FROM unnest(p_new) n
      JOIN core_platform.cp_users u ON u.tenant_id = p_tenant AND u.id = n AND u.delete_status = 'NOT_DELETED'
           AND u.is_active AND NOT coalesce(u.is_automation, false)
     WHERE n NOT IN (SELECT a.user_id FROM core_platform.fn_helpdesk_agent_ids(p_tenant) a);
    IF newcomers = 0 THEN RETURN; END IF;
    now_count := core_platform.fn_helpdesk_agent_count(p_tenant);
    IF now_count + newcomers > cap THEN
        RAISE EXCEPTION 'Help Desk allows at most % agents on this plan, and % are already in use. Requesters and portal customers are free. Upgrade Help Desk to add more agents.', cap, now_count
            USING ERRCODE = 'check_violation', HINT = 'helpdesk_agent_limit';
    END IF;
END
$$;

CREATE OR REPLACE FUNCTION core_platform.tg_helpdesk_agent_role_guard()
RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    users text[];
BEGIN
    IF NEW.role_id IS NULL OR NOT (NEW.role_id = ANY(core_platform.fn_helpdesk_agent_roles()))
       OR NOT coalesce(NEW.is_active, true) OR coalesce(NEW.delete_status, 'NOT_DELETED') <> 'NOT_DELETED' THEN
        RETURN NEW;
    END IF;
    IF NEW.user_id IS NOT NULL THEN
        users := ARRAY[NEW.user_id];
    ELSIF NEW.group_id IS NOT NULL THEN
        SELECT array_agg(ug.user_id) INTO users FROM core_platform.cp_user_groups ug
         WHERE ug.tenant_id = NEW.tenant_id AND ug.group_id = NEW.group_id AND ug.is_active AND ug.delete_status = 'NOT_DELETED';
    END IF;
    PERFORM core_platform.fn_helpdesk_agent_guard(NEW.tenant_id, users);
    RETURN NEW;
END
$$;

CREATE OR REPLACE FUNCTION core_platform.tg_helpdesk_agent_group_guard()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.user_id IS NULL OR NOT coalesce(NEW.is_active, true) OR coalesce(NEW.delete_status, 'NOT_DELETED') <> 'NOT_DELETED' THEN
        RETURN NEW;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM core_platform.cp_assign_roles ar
                    WHERE ar.tenant_id = NEW.tenant_id AND ar.group_id = NEW.group_id
                      AND ar.role_id = ANY(core_platform.fn_helpdesk_agent_roles())
                      AND ar.is_active AND ar.delete_status = 'NOT_DELETED') THEN
        RETURN NEW;
    END IF;
    PERFORM core_platform.fn_helpdesk_agent_guard(NEW.tenant_id, ARRAY[NEW.user_id]);
    RETURN NEW;
END
$$;

DROP TRIGGER IF EXISTS trg_helpdesk_agent_role_guard ON core_platform.cp_assign_roles;
CREATE TRIGGER trg_helpdesk_agent_role_guard
    BEFORE INSERT OR UPDATE OF role_id, user_id, group_id, is_active, delete_status ON core_platform.cp_assign_roles
    FOR EACH ROW EXECUTE FUNCTION core_platform.tg_helpdesk_agent_role_guard();

DROP TRIGGER IF EXISTS trg_helpdesk_agent_group_guard ON core_platform.cp_user_groups;
CREATE TRIGGER trg_helpdesk_agent_group_guard
    BEFORE INSERT OR UPDATE OF user_id, group_id, is_active, delete_status ON core_platform.cp_user_groups
    FOR EACH ROW EXECUTE FUNCTION core_platform.tg_helpdesk_agent_group_guard();

-- Invariants: the defaults this file falls back to.
DO $$
BEGIN
    IF core_platform.fn_helpdesk_seat_max(1, NULL) <> 3 OR core_platform.fn_helpdesk_seat_max(2, NULL) <> 8
       OR core_platform.fn_helpdesk_seat_max(3, NULL) <> 10 THEN
        RAISE EXCEPTION 'Help Desk includes 3 / 8 / 10 agents';
    END IF;
    IF core_platform.fn_helpdesk_seat_max(1, '{"max_units": 10}'::jsonb) <> 10
       OR core_platform.fn_helpdesk_seat_max(2, '{"max_units": null}'::jsonb) IS NOT NULL THEN
        RAISE EXCEPTION 'the seat maximum column wins, and empty means no maximum';
    END IF;
END $$;

COMMIT;
