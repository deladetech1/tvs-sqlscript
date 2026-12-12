-- 20261212-50-helpdesk-paid-agents-and-reactivation.sql
--
-- Owner, 2026-12-12 (follow-up to 20261212-42): who is a PAID Help Desk agent follows industry
-- practice (Zendesk light agents, Jira Service Management):
--
--   paid      anyone who can be assigned or resolve tickets: the app admin, service managers,
--             agents, field technicians and HR agents;
--   free      collaborators (they view and add internal notes only), requesters, viewers and
--             portal customers: unlimited.
--
-- fn_helpdesk_agent_roles is the one definition: fn_helpdesk_agent_ids / _count (20261212-42),
-- Core's fn_helpdesk_billable_agents (20261212-10), the agent-limit triggers and tvs-shared-apps-bk's
-- GET /helpdesk/v1/agents/seats all read it. This file replaces it (later wins; 42 re-runs first).
--
-- It also closes the reactivation path: a user who holds a paid role and is switched back on
-- (is_active true, undeleted, or no longer an automation account) is refused past the plan's
-- maximum, like a new role or group membership. Role assignments and group memberships switched
-- back on were already guarded by 42's triggers (UPDATE OF is_active, delete_status).
--
-- Idempotent; re-runs every deploy. Asserts invariants, not counts.

BEGIN;

CREATE OR REPLACE FUNCTION core_platform.fn_helpdesk_agent_roles()
RETURNS text[] LANGUAGE sql IMMUTABLE AS $$
    SELECT ARRAY['role-subscribed-app-helpdesk-admin', 'role-helpdesk-service-manager',
                 'role-helpdesk-agent', 'role-helpdesk-field-technician', 'role-helpdesk-hr-agent']::text[]
$$;

-- Does this user hold a paid Help Desk role (directly or through an active group)?
CREATE OR REPLACE FUNCTION core_platform.fn_helpdesk_holds_agent_role(p_tenant text, p_user text)
RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT EXISTS (
        SELECT 1 FROM core_platform.cp_assign_roles ar
         WHERE ar.tenant_id = p_tenant AND ar.user_id = p_user
           AND ar.role_id = ANY(core_platform.fn_helpdesk_agent_roles())
           AND ar.is_active AND ar.delete_status = 'NOT_DELETED')
        OR EXISTS (
        SELECT 1 FROM core_platform.cp_assign_roles ar
          JOIN core_platform.cp_user_groups ug ON ug.group_id = ar.group_id AND ug.tenant_id = ar.tenant_id
                AND ug.is_active AND ug.delete_status = 'NOT_DELETED'
         WHERE ar.tenant_id = p_tenant AND ug.user_id = p_user
           AND ar.role_id = ANY(core_platform.fn_helpdesk_agent_roles())
           AND ar.is_active AND ar.delete_status = 'NOT_DELETED')
$$;

-- A user switched back on: counted again, so held to the cap. (BEFORE UPDATE: the row is still
-- inactive in the table, so the tenant's count does not include them yet.)
CREATE OR REPLACE FUNCTION core_platform.tg_helpdesk_agent_user_guard()
RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    cap integer;
    now_count integer;
BEGIN
    -- Only when the user becomes countable now and was not before.
    IF NOT (coalesce(NEW.is_active, false) AND NEW.delete_status = 'NOT_DELETED' AND NOT coalesce(NEW.is_automation, false)) THEN
        RETURN NEW;
    END IF;
    IF coalesce(OLD.is_active, false) AND OLD.delete_status = 'NOT_DELETED' AND NOT coalesce(OLD.is_automation, false) THEN
        RETURN NEW;
    END IF;
    IF NOT core_platform.fn_helpdesk_holds_agent_role(NEW.tenant_id, NEW.id) THEN
        RETURN NEW;
    END IF;
    cap := core_platform.fn_helpdesk_agent_cap(NEW.tenant_id);
    IF cap IS NULL THEN
        RETURN NEW;
    END IF;
    now_count := core_platform.fn_helpdesk_agent_count(NEW.tenant_id);
    IF now_count + 1 > cap THEN
        RAISE EXCEPTION 'Help Desk allows at most % agents on this plan, and % are already in use. Requesters, collaborators and portal customers are free. Upgrade Help Desk, or remove this person''s Help Desk agent role, to switch them back on.', cap, now_count
            USING ERRCODE = 'check_violation', HINT = 'helpdesk_agent_limit';
    END IF;
    RETURN NEW;
END
$$;

DROP TRIGGER IF EXISTS trg_helpdesk_agent_user_guard ON core_platform.cp_users;
CREATE TRIGGER trg_helpdesk_agent_user_guard
    BEFORE UPDATE OF is_active, delete_status, is_automation ON core_platform.cp_users
    FOR EACH ROW EXECUTE FUNCTION core_platform.tg_helpdesk_agent_user_guard();

DO $$
BEGIN
    IF 'role-helpdesk-collaborator' = ANY(core_platform.fn_helpdesk_agent_roles()) THEN
        RAISE EXCEPTION 'collaborators are free (light agents), never billed';
    END IF;
    IF NOT ('role-helpdesk-field-technician' = ANY(core_platform.fn_helpdesk_agent_roles())
            AND 'role-helpdesk-hr-agent' = ANY(core_platform.fn_helpdesk_agent_roles())) THEN
        RAISE EXCEPTION 'field technicians and HR agents work tickets: they are paid agents';
    END IF;
END $$;

COMMIT;
