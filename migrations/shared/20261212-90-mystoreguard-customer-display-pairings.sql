-- 20261212-90-mystoreguard-customer-display-pairings.sql
-- Customer display on a tablet or phone, paired to a till with a short code.
--
-- The sales screen shows a 6-digit code; a tablet opening the customer display
-- enters it and from then on follows that till's basket: the lines, the total,
-- paid and change. One row per pairing:
--
--   code / code_expires_at   the code the tablet types; single use, gone once
--                            claimed or after ten minutes.
--   token_hash               sha256 of the read-only token the tablet is handed
--                            when it claims the code. Only the hash is kept.
--   snapshot / version       the last display-safe snapshot the till published,
--                            and a counter the tablet polls against.
--   last_seen_at             the till's heartbeat. A till that stops publishing
--                            (the sale screen was closed) ends the pairing.
--   expires_at / revoked_at  twelve hours at most; the till can revoke it.
--
-- Why a table and not memory or Redis: the API runs several replicas with two
-- workers each, so a till's publish and a tablet's read land on different
-- processes, and there is no Redis in this deployment. One small row per paired
-- till, updated a few times a second at most while items are scanned, is well
-- within what Postgres does without noticing; dead rows are purged by the API.
--
-- Idempotent; safe to re-run on every deploy.

CREATE TABLE IF NOT EXISTS mystoreguard.msg_customer_display_pairings (
    id               text        PRIMARY KEY,
    tenant_id        text        NOT NULL,
    org_id           text        NOT NULL,
    bus_id           text        NOT NULL,
    loc_id           text        NOT NULL,
    -- The cashier who paired it, and the session (token jti) they paired from.
    created_by       text        NOT NULL,
    session_jti      text,

    code             text,
    code_expires_at  timestamptz,
    token_hash       text,
    claimed_at       timestamptz,

    snapshot         jsonb,
    version          bigint      NOT NULL DEFAULT 0,
    snapshot_at      timestamptz,
    last_seen_at     timestamptz NOT NULL DEFAULT now(),
    last_read_at     timestamptz,

    expires_at       timestamptz NOT NULL,
    revoked_at       timestamptz,
    cdatetime        timestamptz NOT NULL DEFAULT now()
);

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_msg_customer_display_pairings_code') THEN
        ALTER TABLE mystoreguard.msg_customer_display_pairings
            ADD CONSTRAINT ck_msg_customer_display_pairings_code
            CHECK (code IS NULL OR code ~ '^[0-9]{6}$');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_msg_customer_display_pairings_life') THEN
        ALTER TABLE mystoreguard.msg_customer_display_pairings
            ADD CONSTRAINT ck_msg_customer_display_pairings_life
            CHECK (expires_at > cdatetime AND expires_at <= cdatetime + interval '12 hours 1 minute');
    END IF;
END $$;

-- A code names one pairing while it is waiting to be claimed. Across tenants on
-- purpose: the tablet has no tenant to say, only the code.
CREATE UNIQUE INDEX IF NOT EXISTS ux_msg_customer_display_pairings_code
    ON mystoreguard.msg_customer_display_pairings (code)
    WHERE code IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS ux_msg_customer_display_pairings_token
    ON mystoreguard.msg_customer_display_pairings (token_hash)
    WHERE token_hash IS NOT NULL;
CREATE INDEX IF NOT EXISTS ix_msg_customer_display_pairings_till
    ON mystoreguard.msg_customer_display_pairings (tenant_id, bus_id, loc_id, created_by)
    WHERE revoked_at IS NULL;
CREATE INDEX IF NOT EXISTS ix_msg_customer_display_pairings_expiry
    ON mystoreguard.msg_customer_display_pairings (expires_at);

-- Invariants, whatever later migrations add.
DO $$
DECLARE missing text;
BEGIN
    SELECT string_agg(c, ', ') INTO missing
      FROM unnest(ARRAY['id','tenant_id','org_id','bus_id','loc_id','created_by','code',
                        'code_expires_at','token_hash','snapshot','version','last_seen_at',
                        'expires_at','revoked_at']) AS c
     WHERE NOT EXISTS (
        SELECT 1 FROM information_schema.columns
         WHERE table_schema = 'mystoreguard'
           AND table_name = 'msg_customer_display_pairings'
           AND column_name = c);
    IF missing IS NOT NULL THEN
        RAISE EXCEPTION 'msg_customer_display_pairings is missing columns: %', missing;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM pg_indexes
                    WHERE schemaname = 'mystoreguard'
                      AND indexname = 'ux_msg_customer_display_pairings_code'
                      AND indexdef ILIKE '%UNIQUE%') THEN
        RAISE EXCEPTION 'pairing codes must be unique while waiting to be claimed';
    END IF;

    -- A token is only ever stored hashed: 64 hex characters (sha256).
    IF EXISTS (SELECT 1 FROM mystoreguard.msg_customer_display_pairings
                WHERE token_hash IS NOT NULL AND token_hash !~ '^[0-9a-f]{64}$') THEN
        RAISE EXCEPTION 'msg_customer_display_pairings holds a token that is not a sha256 hash';
    END IF;
END $$;
