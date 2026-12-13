-- 20261213-41-mystoreguard-offline-sales.sql
-- Offline sales: a till that loses the internet keeps selling, and sends what
-- it sold when the connection comes back.
--
-- Four tables, all in mystoreguard:
--
--   msg_offline_sales_settings   "Allow offline sales". One row for the business
--                                (loc_id NULL) and, optionally, one per location
--                                that overrides it. No row at all means OFF, which
--                                is every business until somebody turns it on.
--   msg_offline_sales_setting_history
--                                Every change, so the sync can tell whether a sale
--                                was made while the setting was on. A batch made
--                                while it was on is still accepted after it is
--                                turned off; one made after is refused.
--   msg_offline_sales            One row per offline sale received, keyed by the
--                                device's idempotency key: a retried sync finds
--                                its row and records nothing twice.
--   msg_offline_payments         Card / mobile money taken offline, recorded "to
--                                confirm". None of it is money until a manager
--                                confirms it; only then does it become a payment
--                                on the sale (msg_sales_payments).
--   msg_offline_sync_issues      What a manager has to look at: stock that went
--                                below zero, a price that changed during the
--                                outage, a sale that could not be recorded. The
--                                sale is never dropped for any of these.
--
-- Idempotent; safe to re-run on every deploy.

CREATE TABLE IF NOT EXISTS mystoreguard.msg_offline_sales_settings (
    id                 text        PRIMARY KEY,
    tenant_id          text        NOT NULL,
    org_id             text        NOT NULL,
    bus_id             text        NOT NULL,
    -- NULL: the business default. A value: that location's override.
    loc_id             text,
    allow_offline      boolean     NOT NULL DEFAULT false,
    -- Which payment types a till may take offline. CASH is always in it; the
    -- others are recorded "to confirm".
    payment_methods    text[]      NOT NULL DEFAULT ARRAY['CASH','CARD','MOBILE_MONEY'],
    -- Selling stops this many hours after the till last reached the server.
    max_offline_hours  integer     NOT NULL DEFAULT 24,
    cdatetime          timestamptz NOT NULL DEFAULT now(),
    created_by         text,
    udatetime          timestamptz,
    updated_by         text
);

CREATE UNIQUE INDEX IF NOT EXISTS ux_msg_offline_sales_settings_scope
    ON mystoreguard.msg_offline_sales_settings (tenant_id, bus_id, COALESCE(loc_id, ''));

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_msg_offline_sales_settings_hours') THEN
        ALTER TABLE mystoreguard.msg_offline_sales_settings
            ADD CONSTRAINT ck_msg_offline_sales_settings_hours
            CHECK (max_offline_hours BETWEEN 1 AND 168);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_msg_offline_sales_settings_methods') THEN
        ALTER TABLE mystoreguard.msg_offline_sales_settings
            ADD CONSTRAINT ck_msg_offline_sales_settings_methods
            CHECK ('CASH' = ANY (payment_methods)
                   AND payment_methods <@ ARRAY['CASH','CARD','MOBILE_MONEY','BANK_TRANSFER']::text[]);
    END IF;
END $$;

CREATE TABLE IF NOT EXISTS mystoreguard.msg_offline_sales_setting_history (
    id             text        PRIMARY KEY,
    tenant_id      text        NOT NULL,
    org_id         text        NOT NULL,
    bus_id         text        NOT NULL,
    loc_id         text,
    -- NULL on a location row: the override was removed, the business applies.
    allow_offline  boolean,
    changed_at     timestamptz NOT NULL DEFAULT now(),
    changed_by     text
);

CREATE INDEX IF NOT EXISTS ix_msg_offline_sales_setting_history_scope
    ON mystoreguard.msg_offline_sales_setting_history (tenant_id, bus_id, loc_id, changed_at);

CREATE TABLE IF NOT EXISTS mystoreguard.msg_offline_sales (
    id                  text          PRIMARY KEY,
    tenant_id           text          NOT NULL,
    org_id              text          NOT NULL,
    bus_id              text          NOT NULL,
    loc_id              text          NOT NULL,
    idempotency_key     text          NOT NULL,
    device_id           text          NOT NULL,
    -- The temporary receipt number the customer was handed (OFF-<till>-0001).
    offline_number      text          NOT NULL,
    offline_created_at  timestamptz   NOT NULL,
    -- SYNCED: recorded as a sale. NOT_RECORDED: kept here for a manager, with
    -- an issue saying why (offline sales were off, or the sale was refused).
    status              text          NOT NULL,
    sale_id             text,
    sale_number         text,
    total_amount        numeric(18,2),
    cash_amount         numeric(18,2),
    to_confirm_amount   numeric(18,2),
    payload             jsonb         NOT NULL,
    error               text,
    synced_by           text          NOT NULL,
    synced_at           timestamptz   NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX IF NOT EXISTS ux_msg_offline_sales_key
    ON mystoreguard.msg_offline_sales (tenant_id, idempotency_key);
CREATE INDEX IF NOT EXISTS ix_msg_offline_sales_scope
    ON mystoreguard.msg_offline_sales (tenant_id, bus_id, loc_id, synced_at DESC);
CREATE INDEX IF NOT EXISTS ix_msg_offline_sales_sale
    ON mystoreguard.msg_offline_sales (sale_id) WHERE sale_id IS NOT NULL;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_msg_offline_sales_status') THEN
        ALTER TABLE mystoreguard.msg_offline_sales
            ADD CONSTRAINT ck_msg_offline_sales_status
            CHECK (status IN ('SYNCED', 'NOT_RECORDED'));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_msg_offline_sales_synced_has_sale') THEN
        ALTER TABLE mystoreguard.msg_offline_sales
            ADD CONSTRAINT ck_msg_offline_sales_synced_has_sale
            CHECK (status <> 'SYNCED' OR (sale_id IS NOT NULL AND sale_number IS NOT NULL));
    END IF;
END $$;

CREATE TABLE IF NOT EXISTS mystoreguard.msg_offline_payments (
    id                  text          PRIMARY KEY,
    tenant_id           text          NOT NULL,
    org_id              text          NOT NULL,
    bus_id              text          NOT NULL,
    loc_id              text          NOT NULL,
    offline_sale_id     text          NOT NULL REFERENCES mystoreguard.msg_offline_sales (id),
    sale_id             text          NOT NULL,
    payment_method      text          NOT NULL,
    amount              numeric(18,2) NOT NULL,
    -- What the cashier noted at the till: a transaction id, or the number the
    -- customer sent from.
    reference           text,
    phone               text,
    status              text          NOT NULL DEFAULT 'PENDING',
    -- The msg_sales_payments row written when it was confirmed.
    payment_id          text,
    decided_by          text,
    decided_at          timestamptz,
    decision_reference  text,
    decision_note       text,
    cdatetime           timestamptz   NOT NULL DEFAULT now(),
    created_by          text
);

CREATE INDEX IF NOT EXISTS ix_msg_offline_payments_open
    ON mystoreguard.msg_offline_payments (tenant_id, bus_id, loc_id, status, cdatetime DESC);
CREATE INDEX IF NOT EXISTS ix_msg_offline_payments_sale
    ON mystoreguard.msg_offline_payments (sale_id);

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_msg_offline_payments_method') THEN
        ALTER TABLE mystoreguard.msg_offline_payments
            ADD CONSTRAINT ck_msg_offline_payments_method
            CHECK (payment_method IN ('CARD', 'MOBILE_MONEY', 'BANK_TRANSFER'));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_msg_offline_payments_status') THEN
        ALTER TABLE mystoreguard.msg_offline_payments
            ADD CONSTRAINT ck_msg_offline_payments_status
            CHECK (status IN ('PENDING', 'CONFIRMED', 'REJECTED'));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_msg_offline_payments_amount') THEN
        ALTER TABLE mystoreguard.msg_offline_payments
            ADD CONSTRAINT ck_msg_offline_payments_amount CHECK (amount > 0);
    END IF;
    -- A confirmed payment is money on the sale; it must say which row it became.
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_msg_offline_payments_confirmed') THEN
        ALTER TABLE mystoreguard.msg_offline_payments
            ADD CONSTRAINT ck_msg_offline_payments_confirmed
            CHECK (status <> 'CONFIRMED' OR payment_id IS NOT NULL);
    END IF;
END $$;

CREATE TABLE IF NOT EXISTS mystoreguard.msg_offline_sync_issues (
    id               text        PRIMARY KEY,
    tenant_id        text        NOT NULL,
    org_id           text        NOT NULL,
    bus_id           text        NOT NULL,
    loc_id           text        NOT NULL,
    offline_sale_id  text        NOT NULL REFERENCES mystoreguard.msg_offline_sales (id),
    sale_id          text,
    kind             text        NOT NULL,
    product_id       text,
    product_name     text,
    message          text        NOT NULL,
    detail           jsonb,
    status           text        NOT NULL DEFAULT 'OPEN',
    resolved_by      text,
    resolved_at      timestamptz,
    resolution_note  text,
    cdatetime        timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS ix_msg_offline_sync_issues_open
    ON mystoreguard.msg_offline_sync_issues (tenant_id, bus_id, loc_id, status, cdatetime DESC);

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_msg_offline_sync_issues_kind') THEN
        ALTER TABLE mystoreguard.msg_offline_sync_issues
            ADD CONSTRAINT ck_msg_offline_sync_issues_kind
            CHECK (kind IN ('STOCK_SHORT', 'PRICE_CHANGED', 'NOT_RECORDED'));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_msg_offline_sync_issues_status') THEN
        ALTER TABLE mystoreguard.msg_offline_sync_issues
            ADD CONSTRAINT ck_msg_offline_sync_issues_status
            CHECK (status IN ('OPEN', 'RESOLVED'));
    END IF;
END $$;

-- Invariants, whatever later migrations add.
DO $$
DECLARE missing text;
BEGIN
    SELECT string_agg(t || '.' || c, ', ') INTO missing
      FROM (VALUES
            ('msg_offline_sales_settings', 'allow_offline'),
            ('msg_offline_sales_settings', 'payment_methods'),
            ('msg_offline_sales_settings', 'max_offline_hours'),
            ('msg_offline_sales_setting_history', 'allow_offline'),
            ('msg_offline_sales_setting_history', 'changed_at'),
            ('msg_offline_sales', 'idempotency_key'),
            ('msg_offline_sales', 'offline_number'),
            ('msg_offline_sales', 'sale_number'),
            ('msg_offline_payments', 'status'),
            ('msg_offline_payments', 'payment_id'),
            ('msg_offline_sync_issues', 'kind'),
            ('msg_offline_sync_issues', 'status')) AS v(t, c)
     WHERE NOT EXISTS (
        SELECT 1 FROM information_schema.columns
         WHERE table_schema = 'mystoreguard' AND table_name = v.t AND column_name = v.c);
    IF missing IS NOT NULL THEN
        RAISE EXCEPTION 'offline sales tables are missing columns: %', missing;
    END IF;

    -- The whole point of the key: one sale per device key, ever.
    IF NOT EXISTS (SELECT 1 FROM pg_indexes
                    WHERE schemaname = 'mystoreguard'
                      AND indexname = 'ux_msg_offline_sales_key'
                      AND indexdef ILIKE '%UNIQUE%') THEN
        RAISE EXCEPTION 'msg_offline_sales must be unique on (tenant_id, idempotency_key)';
    END IF;

    -- OFF unless somebody turned it on: the column default must stay false.
    IF (SELECT column_default FROM information_schema.columns
         WHERE table_schema = 'mystoreguard' AND table_name = 'msg_offline_sales_settings'
           AND column_name = 'allow_offline') IS DISTINCT FROM 'false' THEN
        RAISE EXCEPTION 'allow_offline must default to false';
    END IF;
END $$;
