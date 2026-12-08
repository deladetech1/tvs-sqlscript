-- TroveChat joins the platform: a business's own chat -- channels (public and private), direct
-- and group messages, threads, reactions, mentions, pins, files and voice notes, presence -- with
-- audio huddles and video meetings on the TroveSuite video service.
--
-- Its own backend (deladetech1/tvs-trovechat-bk, Go: REST and a WebSocket gateway) and frontend
-- (tvs-trovechat-ft), like LoanDrift and ZelosHR. Its cp_apps row, tier prices and the
-- role-cp-admin exclusion live in the CorePlatform seed (04_others.sql), which owns every app row.
-- Billed per BUSINESS: one workspace per business, whatever its locations. This file holds the
-- rest:
--
--   * the trovechat schema: conversations, members, messages, reactions, files, calls, presence
--     and the event log the WebSocket gateway fans out from (a trigger NOTIFYs each new event, so
--     every instance of the API hears every write, and a client that reconnects catches up from
--     the last event it saw);
--   * its cp_app_schemas row, so activity-log retention finds trovechat.trovechat_audit_logs;
--   * resource types, permissions (trovechat|<resource>|<action>||any) and the roles: TroveChat
--     Admin is allowed by BEING the role and holds no trovechat rows; the job roles carry grants;
--   * which features each subscription tier includes (cp_app_feature_catalog);
--   * the reserved label "trovechat" and the route rows for the website and the API (dev only).
--
-- Every table carries tenant_id and bus_id, so unsubscribing can purge one business's chat
-- (cp_app_data_owners: PURGE). Idempotent; safe to re-run.

BEGIN;

CREATE SCHEMA IF NOT EXISTS trovechat;

INSERT INTO core_platform.cp_app_schemas (app_id, schema_name, description)
VALUES ('app-trovechat', 'trovechat', 'TroveChat (team chat and calls) audit logs')
ON CONFLICT (app_id) DO UPDATE SET schema_name = EXCLUDED.schema_name,
                                   description = EXCLUDED.description;

-- ============================================================================ tables
CREATE TABLE IF NOT EXISTS trovechat.trovechat_audit_logs (
    id           text PRIMARY KEY DEFAULT gen_random_uuid()::text,
    tenant_id    text NOT NULL,
    bus_id       text,
    entity_type  text NOT NULL,
    entity_id    text NOT NULL,
    action       text NOT NULL,
    changes      jsonb NOT NULL DEFAULT '{}',
    actor_id     text,
    cdatetime    timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS trovechat_audit_entity_idx
    ON trovechat.trovechat_audit_logs (tenant_id, entity_type, entity_id, cdatetime DESC);
CREATE INDEX IF NOT EXISTS trovechat_audit_business_idx
    ON trovechat.trovechat_audit_logs (bus_id, cdatetime DESC);

-- A conversation: a channel (named, public or private), a direct message between two people
-- (dm_key: the two user ids, sorted, joined by '|', so there is only ever one), or a group
-- message (several people, no name needed).
CREATE TABLE IF NOT EXISTS trovechat.trovechat_conversations (
    id               text PRIMARY KEY DEFAULT gen_random_uuid()::text,
    tenant_id        text NOT NULL,
    bus_id           text NOT NULL,
    kind             text NOT NULL,
    name             text,
    topic            text NOT NULL DEFAULT '',
    description      text NOT NULL DEFAULT '',
    is_private       boolean NOT NULL DEFAULT false,
    is_default       boolean NOT NULL DEFAULT false,
    dm_key           text,
    created_by       text NOT NULL,
    cdatetime        timestamptz NOT NULL DEFAULT now(),
    updated_at       timestamptz NOT NULL DEFAULT now(),
    archived_at      timestamptz,
    archived_by      text,
    last_message_at  timestamptz,
    CONSTRAINT trovechat_conversations_kind_check CHECK (kind IN ('channel', 'dm', 'group')),
    CONSTRAINT trovechat_conversations_name_check CHECK (kind <> 'channel' OR coalesce(btrim(name), '') <> ''),
    CONSTRAINT trovechat_conversations_dm_check CHECK ((kind = 'dm') = (dm_key IS NOT NULL)),
    CONSTRAINT trovechat_conversations_private_check CHECK (kind = 'channel' OR is_private)
);
-- One channel per name in a business (archived ones keep theirs), one DM per pair.
CREATE UNIQUE INDEX IF NOT EXISTS trovechat_channel_name_uq
    ON trovechat.trovechat_conversations (bus_id, lower(name)) WHERE kind = 'channel';
CREATE UNIQUE INDEX IF NOT EXISTS trovechat_dm_key_uq
    ON trovechat.trovechat_conversations (bus_id, dm_key) WHERE kind = 'dm';
CREATE INDEX IF NOT EXISTS trovechat_conversations_business_idx
    ON trovechat.trovechat_conversations (tenant_id, bus_id, kind);

-- Who is in a conversation, and their own view of it: what they have read, starred or muted.
-- last_read_seq is the seq of the last message they have seen (trovechat_messages.seq).
CREATE TABLE IF NOT EXISTS trovechat.trovechat_members (
    conversation_id  text NOT NULL REFERENCES trovechat.trovechat_conversations (id) ON DELETE CASCADE,
    user_id          text NOT NULL,
    tenant_id        text NOT NULL,
    bus_id           text NOT NULL,
    role             text NOT NULL DEFAULT 'member',
    joined_at        timestamptz NOT NULL DEFAULT now(),
    added_by         text,
    last_read_seq    bigint NOT NULL DEFAULT 0,
    last_read_at     timestamptz,
    starred          boolean NOT NULL DEFAULT false,
    muted            boolean NOT NULL DEFAULT false,
    hidden           boolean NOT NULL DEFAULT false,
    PRIMARY KEY (conversation_id, user_id),
    CONSTRAINT trovechat_members_role_check CHECK (role IN ('owner', 'member'))
);
CREATE INDEX IF NOT EXISTS trovechat_members_user_idx
    ON trovechat.trovechat_members (tenant_id, bus_id, user_id);

-- A message. Thread replies point at their thread's first message (parent_id); the first
-- message keeps the reply count and when the last reply came, for the "3 replies" line.
-- seq orders everything: the server's order, never the client's clock.
CREATE TABLE IF NOT EXISTS trovechat.trovechat_messages (
    id               text PRIMARY KEY DEFAULT gen_random_uuid()::text,
    seq              bigint GENERATED ALWAYS AS IDENTITY,
    tenant_id        text NOT NULL,
    bus_id           text NOT NULL,
    conversation_id  text NOT NULL REFERENCES trovechat.trovechat_conversations (id) ON DELETE CASCADE,
    parent_id        text REFERENCES trovechat.trovechat_messages (id) ON DELETE CASCADE,
    author_id        text NOT NULL,
    kind             text NOT NULL DEFAULT 'text',
    body             text NOT NULL DEFAULT '',
    attachments      jsonb NOT NULL DEFAULT '[]',
    mentions         text[] NOT NULL DEFAULT '{}',
    call_id          text,
    client_id        text,
    reply_count      integer NOT NULL DEFAULT 0,
    last_reply_at    timestamptz,
    reply_user_ids   text[] NOT NULL DEFAULT '{}',
    also_in_channel  boolean NOT NULL DEFAULT false,
    edited_at        timestamptz,
    deleted_at       timestamptz,
    deleted_by       text,
    pinned_at        timestamptz,
    pinned_by        text,
    cdatetime        timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT trovechat_messages_kind_check CHECK (kind IN ('text', 'voice', 'file', 'call', 'system'))
);
CREATE UNIQUE INDEX IF NOT EXISTS trovechat_messages_seq_uq ON trovechat.trovechat_messages (seq);
CREATE INDEX IF NOT EXISTS trovechat_messages_conversation_idx
    ON trovechat.trovechat_messages (conversation_id, seq DESC) WHERE parent_id IS NULL;
CREATE INDEX IF NOT EXISTS trovechat_messages_thread_idx
    ON trovechat.trovechat_messages (parent_id, seq) WHERE parent_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS trovechat_messages_mentions_idx
    ON trovechat.trovechat_messages USING gin (mentions);
CREATE INDEX IF NOT EXISTS trovechat_messages_business_idx
    ON trovechat.trovechat_messages (tenant_id, bus_id, seq DESC);
-- A retried send (the same client_id from the same author) is the same message.
CREATE UNIQUE INDEX IF NOT EXISTS trovechat_messages_client_uq
    ON trovechat.trovechat_messages (conversation_id, author_id, client_id) WHERE client_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS trovechat.trovechat_reactions (
    message_id  text NOT NULL REFERENCES trovechat.trovechat_messages (id) ON DELETE CASCADE,
    user_id     text NOT NULL,
    emoji       text NOT NULL,
    tenant_id   text NOT NULL,
    bus_id      text NOT NULL,
    cdatetime   timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (message_id, user_id, emoji),
    CONSTRAINT trovechat_reactions_emoji_check CHECK (char_length(emoji) BETWEEN 1 AND 32)
);

-- Files and voice notes. The bytes are in the app's blob container (storage_path); a message
-- carries the file ids it shows. A file uploaded but never sent is cleaned up after a day.
CREATE TABLE IF NOT EXISTS trovechat.trovechat_files (
    id               text PRIMARY KEY DEFAULT gen_random_uuid()::text,
    tenant_id        text NOT NULL,
    bus_id           text NOT NULL,
    conversation_id  text NOT NULL REFERENCES trovechat.trovechat_conversations (id) ON DELETE CASCADE,
    message_id       text REFERENCES trovechat.trovechat_messages (id) ON DELETE SET NULL,
    uploaded_by      text NOT NULL,
    name             text NOT NULL,
    content_type     text NOT NULL,
    size_bytes       bigint NOT NULL,
    storage_path     text NOT NULL,
    duration_ms      integer,
    waveform         jsonb,
    cdatetime        timestamptz NOT NULL DEFAULT now(),
    deleted_at       timestamptz
);
CREATE INDEX IF NOT EXISTS trovechat_files_conversation_idx
    ON trovechat.trovechat_files (conversation_id, cdatetime DESC) WHERE deleted_at IS NULL;

-- A call in a conversation: an audio huddle or a video meeting, held on the video service
-- (room). Ended when the last person leaves or whoever started it ends it for everyone.
CREATE TABLE IF NOT EXISTS trovechat.trovechat_calls (
    id               text PRIMARY KEY DEFAULT gen_random_uuid()::text,
    tenant_id        text NOT NULL,
    bus_id           text NOT NULL,
    conversation_id  text NOT NULL REFERENCES trovechat.trovechat_conversations (id) ON DELETE CASCADE,
    kind             text NOT NULL,
    room             text NOT NULL,
    title            text NOT NULL DEFAULT '',
    started_by       text NOT NULL,
    started_at       timestamptz NOT NULL DEFAULT now(),
    ended_at         timestamptz,
    participant_ids  text[] NOT NULL DEFAULT '{}',
    active_ids       text[] NOT NULL DEFAULT '{}',
    message_id       text,
    CONSTRAINT trovechat_calls_kind_check CHECK (kind IN ('audio', 'video'))
);
-- One live call per conversation.
CREATE UNIQUE INDEX IF NOT EXISTS trovechat_calls_live_uq
    ON trovechat.trovechat_calls (conversation_id) WHERE ended_at IS NULL;
CREATE INDEX IF NOT EXISTS trovechat_calls_business_idx
    ON trovechat.trovechat_calls (tenant_id, bus_id, started_at DESC);

-- A person's status in a business's chat: what they chose (available, busy, away, do not
-- disturb) and a custom line. Online or not is last_seen_at, kept fresh by the WebSocket
-- gateway while they have the app open.
CREATE TABLE IF NOT EXISTS trovechat.trovechat_presence (
    tenant_id     text NOT NULL,
    bus_id        text NOT NULL,
    user_id       text NOT NULL,
    status        text NOT NULL DEFAULT 'available',
    status_text   text NOT NULL DEFAULT '',
    status_emoji  text NOT NULL DEFAULT '',
    status_until  timestamptz,
    last_seen_at  timestamptz,
    -- When they last opened Activity: what came after is new to them.
    activity_seen_at timestamptz,
    updated_at    timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, bus_id, user_id),
    CONSTRAINT trovechat_presence_status_check CHECK (status IN ('available', 'busy', 'away', 'dnd'))
);

-- The event log the WebSocket gateway sends from. audience: the users it goes to (NULL: everyone
-- in the business). Kept a day: long enough for any client to catch up after a reconnect;
-- older than that, a client reloads instead.
CREATE TABLE IF NOT EXISTS trovechat.trovechat_events (
    id               bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    tenant_id        text NOT NULL,
    bus_id           text NOT NULL,
    kind             text NOT NULL,
    conversation_id  text,
    audience         text[],
    payload          jsonb NOT NULL DEFAULT '{}',
    cdatetime        timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS trovechat_events_business_idx
    ON trovechat.trovechat_events (tenant_id, bus_id, id);
CREATE INDEX IF NOT EXISTS trovechat_events_age_idx
    ON trovechat.trovechat_events (cdatetime);

-- Every API instance LISTENs on trovechat_events; the id is all a NOTIFY carries (payloads are
-- capped at 8000 bytes), and the listener reads the row. Sent on commit, so never ahead of it.
CREATE OR REPLACE FUNCTION trovechat.trovechat_events_notify() RETURNS trigger
LANGUAGE plpgsql AS $f$
BEGIN
    PERFORM pg_notify('trovechat_events', NEW.id::text);
    RETURN NULL;
END
$f$;
DROP TRIGGER IF EXISTS trovechat_events_notify ON trovechat.trovechat_events;
CREATE TRIGGER trovechat_events_notify AFTER INSERT ON trovechat.trovechat_events
    FOR EACH ROW EXECUTE FUNCTION trovechat.trovechat_events_notify();

-- ======================================================================= permissions
INSERT INTO core_platform.cp_resource_types (id, resource_type_name, description, parent_resource_id) VALUES
('rt-subscribed-app-trovechat', 'TROVECHAT APP', 'TroveChat (team chat and calls) Subscribed APP', NULL)
ON CONFLICT (id) DO UPDATE SET resource_type_name = EXCLUDED.resource_type_name,
                               description        = EXCLUDED.description;

INSERT INTO core_platform.cp_resource_types (id, resource_type_name, description, parent_resource_id) VALUES
('rt-trovechat-channels', 'TroveChat Channels', 'Channels, direct and group messages, and who is in them', 'rt-subscribed-app-trovechat'),
('rt-trovechat-messages', 'TroveChat Messages', 'Messages, threads, reactions, pins and files',           'rt-subscribed-app-trovechat'),
('rt-trovechat-calls',    'TroveChat Calls',    'Audio huddles and video meetings',                       'rt-subscribed-app-trovechat'),
('rt-trovechat-logs',     'TroveChat Logs',     'The audit trail of the chat',                            'rt-subscribed-app-trovechat')
ON CONFLICT (id) DO UPDATE SET resource_type_name = EXCLUDED.resource_type_name,
                               description        = EXCLUDED.description,
                               parent_resource_id = EXCLUDED.parent_resource_id;

WITH spec(resource_key, resource_type_id, action, label) AS (VALUES
    ('channels', 'rt-trovechat-channels', 'get',      'Use the chat: browse and join public channels, message people'),
    ('channels', 'rt-trovechat-channels', 'create',   'Create channels'),
    ('channels', 'rt-trovechat-channels', 'manage',   'Rename, archive and manage the members of any channel'),
    ('messages', 'rt-trovechat-messages', 'get',      'Read the conversations they are in'),
    ('messages', 'rt-trovechat-messages', 'send',     'Send messages, files and voice notes'),
    ('messages', 'rt-trovechat-messages', 'remove',   'Delete or pin anyone''s message'),
    ('calls',    'rt-trovechat-calls',    'create',   'Start and join audio huddles and video meetings'),
    ('logs',     'rt-trovechat-logs',     'get',      'View the chat audit trail')
)
INSERT INTO core_platform.cp_permissions (id, permission_name, resource_type_id, description, cdate, ctime, cdatetime)
SELECT 'permission-trovechat-' || spec.resource_key || '-' || spec.action,
       'TroveChat ' || initcap(spec.resource_key) || ' ' || initcap(spec.action),
       spec.resource_type_id, spec.label, CURRENT_DATE::text, CURRENT_TIME::text, CURRENT_TIMESTAMP
  FROM spec
ON CONFLICT (id) DO UPDATE SET permission_name  = EXCLUDED.permission_name,
                               resource_type_id = EXCLUDED.resource_type_id,
                               description      = EXCLUDED.description;

UPDATE core_platform.cp_permissions p
   SET app_prefix = 'trovechat',
       resource_key = substring(p.id FROM '^permission-trovechat-(.+)-[a-z]+$'),
       action = substring(p.id FROM '-([a-z]+)$'),
       target = '',
       scope = 'any'
 WHERE p.id LIKE 'permission-trovechat-%'
   AND (p.app_prefix IS DISTINCT FROM 'trovechat' OR p.action IS NULL);

-- ============================================================================ roles
INSERT INTO core_platform.cp_roles (id, tenant_id, role_name, description, resource_type_id, is_system, is_active, cdate, ctime, cdatetime) VALUES
('role-subscribed-app-trovechat-admin', 'system-tenant-id', 'TroveChat Admin',     'Administrator of the chat: every TroveChat permission',                         'rt-subscribed-app-trovechat', true, true, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('role-trovechat-member',               'system-tenant-id', 'TroveChat Member',    'Chats in channels and messages, creates channels, starts calls',                'rt-system-role',              true, true, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('role-trovechat-moderator',            'system-tenant-id', 'TroveChat Moderator', 'A member who also manages every channel and removes or pins anyone''s message', 'rt-system-role',              true, true, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('role-trovechat-guest',                'system-tenant-id', 'TroveChat Guest',     'Chats only in the conversations they are added to; no channels of their own',  'rt-system-role',              true, true, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP)
ON CONFLICT (id) DO UPDATE SET role_name        = EXCLUDED.role_name,
                               description      = EXCLUDED.description,
                               resource_type_id = EXCLUDED.resource_type_id,
                               is_system        = EXCLUDED.is_system,
                               is_active        = EXCLUDED.is_active;

INSERT INTO core_platform.cp_role_permissions (tenant_id, role_id, permission_id, description, cdate, ctime, cdatetime)
SELECT 'system-tenant-id', spec.role_id, p.id, r.role_name || ' can ' || lower(p.description),
       CURRENT_DATE::text, CURRENT_TIME::text, CURRENT_TIMESTAMP
  FROM (
    SELECT 'role-trovechat-member' AS role_id, k AS resource_key, a AS action FROM (VALUES
        ('channels', 'get'), ('channels', 'create'), ('messages', 'get'), ('messages', 'send'),
        ('calls', 'create')) AS g(k, a)
    UNION ALL
    SELECT 'role-trovechat-moderator', k, a FROM (VALUES
        ('channels', 'get'), ('channels', 'create'), ('channels', 'manage'), ('messages', 'get'),
        ('messages', 'send'), ('messages', 'remove'), ('calls', 'create'), ('logs', 'get')) AS g(k, a)
    UNION ALL
    -- A guest has no channels get: they cannot browse the business's channels or its people,
    -- only the conversations someone added them to.
    SELECT 'role-trovechat-guest', k, a FROM (VALUES
        ('messages', 'get'), ('messages', 'send'), ('calls', 'create')) AS g(k, a)
  ) AS spec
  JOIN core_platform.cp_roles r ON r.id = spec.role_id
  JOIN core_platform.cp_permissions p
    ON p.app_prefix = 'trovechat' AND p.resource_key = spec.resource_key AND p.action = spec.action
   AND coalesce(p.target, '') = '' AND p.delete_status = 'NOT_DELETED'
ON CONFLICT (tenant_id, role_id, permission_id) DO NOTHING;

-- The core-platform navigation block every app role seeds for itself.
INSERT INTO core_platform.cp_role_permissions (tenant_id, role_id, permission_id)
SELECT 'system-tenant-id', r.id, p.id
  FROM core_platform.cp_roles r
  JOIN core_platform.cp_permissions p
    ON p.id IN ('permission-app-get', 'permission-business-get', 'permission-organization-get',
                'permission-business-app-get', 'permission-business-app-get-locations',
                'permission-user-get-locations')
 WHERE r.id IN ('role-subscribed-app-trovechat-admin', 'role-trovechat-member', 'role-trovechat-moderator',
                'role-trovechat-guest')
ON CONFLICT (tenant_id, role_id, permission_id) DO NOTHING;

-- ============================================================ features per tier
-- Tiers are cumulative (20260821-02): a business on rank R has every feature whose
-- min_tier_rank <= R. 1=BASIC 2=ADVANCE 3=PREMIUM 4=ENTERPRISE. feature_key is the contract
-- between this file, the API (internal/chat/plan.go) and the UI (src/data/features.ts).
INSERT INTO core_platform.cp_app_feature_catalog (feature_key, app_id, title, min_tier_rank, description) VALUES
-- ---- BASIC: a team that talks ------------------------------------------------------------
('trovechat.channels',        'app-trovechat', 'Channels',               1, 'Public and private channels with topics, members and pinned messages'),
('trovechat.messages',        'app-trovechat', 'Direct & Group Messages', 1, 'One-to-one and small-group conversations'),
('trovechat.threads',         'app-trovechat', 'Threads & Reactions',    1, 'Replies in a thread, emoji reactions, @mentions and the activity feed'),
('trovechat.files',           'app-trovechat', 'Files & Voice Notes',    1, 'Share files and images; record and play voice notes'),
('trovechat.huddles',         'app-trovechat', 'Audio Huddles',          1, 'Start a voice call in any conversation'),
('trovechat.search',          'app-trovechat', 'Search',                 1, 'Find any message in the conversations you are in'),
-- ---- ADVANCE: meetings --------------------------------------------------------------------
('trovechat.video-meetings',  'app-trovechat', 'Video Meetings',         2, 'Video calls with screen sharing, a whiteboard, hands and recordings'),
('trovechat.guests',          'app-trovechat', 'Guests',                 2, 'People who only see the conversations they are added to'),
-- ---- PREMIUM: governance ------------------------------------------------------------------
('trovechat.audit-logs',      'app-trovechat', 'Audit Trail',            3, 'Who created, archived, removed and deleted what, and when')
ON CONFLICT (feature_key) DO UPDATE SET
    app_id        = EXCLUDED.app_id,
    title         = EXCLUDED.title,
    min_tier_rank = EXCLUDED.min_tier_rank,
    description   = EXCLUDED.description,
    is_active     = true;

-- ==================================================================== billing unit
-- One workspace per business: billed per business (20261022-70), like Help Desk.
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'core_platform' AND table_name = 'cp_apps' AND column_name = 'billing_unit') THEN
        UPDATE core_platform.cp_apps SET billing_unit = 'BUSINESS'
         WHERE id = 'app-trovechat' AND billing_unit IS DISTINCT FROM 'BUSINESS';
    END IF;
END $$;

-- ==================================================================== label and routes
INSERT INTO control_plane.ctl_reserved_labels (label, reason, created_by)
SELECT v.label, v.reason, 'migration:20261207-01'
  FROM (VALUES ('trovechat', 'a product: trovechat.dev.trovesuite.com, team chat and calls')) AS v(label, reason)
 WHERE NOT EXISTS (SELECT 1 FROM control_plane.ctl_reserved_labels r WHERE r.label = v.label);

-- Both the website and the API host, dev only (the WHERE EXISTS on the dev cell keeps these
-- rows out of production).
INSERT INTO control_plane.ctl_tenant_routes (host, tenant_id, tier, cell_key, status, is_wildcard, cdate, ctime, cdatetime, created_by)
SELECT h.host, NULL, 'POOLED', h.cell, 'ACTIVE', false, CURRENT_DATE::text, CURRENT_TIME::text, now(), 'migration 20261207-01'
  FROM (VALUES ('trovechat.dev.trovesuite.com',     'uksouth-dev'),
               ('api.trovechat.dev.trovesuite.com', 'uksouth-dev')) AS h(host, cell)
 WHERE EXISTS (SELECT 1 FROM control_plane.ctl_cells c WHERE c.cell_key = h.cell)
ON CONFLICT (host) DO NOTHING;

-- ====================================================================== unsubscribing
-- Chat belongs to the business and to nothing else: purged when it unsubscribes (after the
-- grace period), files with it. Only where the register exists (20261028-60).
DO $$
BEGIN
    IF to_regclass('core_platform.cp_app_data_owners') IS NOT NULL THEN
        INSERT INTO core_platform.cp_app_data_owners (app_id, schema_name, fate, note)
        VALUES ('app-trovechat', 'trovechat', 'PURGE', 'TroveChat keeps its data in its own schema (and its blob container) only; nothing is shared with another app.')
        ON CONFLICT (app_id) DO UPDATE SET schema_name = EXCLUDED.schema_name, fate = EXCLUDED.fate, note = EXCLUDED.note;
    END IF;
END $$;

-- ======================================================================= invariants
DO $$
DECLARE n int;
BEGIN
    SELECT count(*) INTO n FROM core_platform.cp_permissions
     WHERE id LIKE 'permission-trovechat-%'
       AND (app_prefix IS DISTINCT FROM 'trovechat' OR resource_key IS NULL OR action IS NULL
            OR coalesce(target, '') <> '' OR scope IS DISTINCT FROM 'any');
    IF n > 0 THEN
        RAISE EXCEPTION '% TroveChat permission(s) have no pair; nothing would match them', n;
    END IF;
    IF EXISTS (SELECT 1 FROM core_platform.cp_role_permissions
                WHERE role_id = 'role-subscribed-app-trovechat-admin' AND permission_id LIKE 'permission-trovechat-%') THEN
        RAISE EXCEPTION 'role-subscribed-app-trovechat-admin holds TroveChat permission rows';
    END IF;
    IF EXISTS (SELECT 1 FROM core_platform.cp_role_permissions
                WHERE role_id = 'role-trovechat-guest'
                  AND permission_id IN ('permission-trovechat-channels-get', 'permission-trovechat-channels-create',
                                        'permission-trovechat-channels-manage', 'permission-trovechat-messages-remove')) THEN
        RAISE EXCEPTION 'role-trovechat-guest can reach beyond the conversations they are added to';
    END IF;
    -- Every table can be purged by business.
    SELECT count(*) INTO n FROM pg_class c JOIN pg_namespace s ON s.oid = c.relnamespace
     WHERE s.nspname = 'trovechat' AND c.relkind = 'r'
       AND NOT EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = c.oid AND a.attname = 'tenant_id' AND NOT a.attisdropped)
       OR (s.nspname = 'trovechat' AND c.relkind = 'r'
           AND NOT EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = c.oid AND a.attname = 'bus_id' AND NOT a.attisdropped));
    IF n > 0 THEN
        RAISE EXCEPTION '% TroveChat table(s) lack tenant_id or bus_id; unsubscribing could not purge them', n;
    END IF;
END $$;

COMMIT;
