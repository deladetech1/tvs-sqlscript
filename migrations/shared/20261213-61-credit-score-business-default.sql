-- 20261213-61-credit-score-business-default.sql
-- Credit-scoring weights and the instalment approval gates (approve at / block
-- below) get a business-wide default.
--
-- msg_credit_score_settings has always been one row per LOCATION (loc_id is part
-- of its key), so a business with six shops had to set the same weights six
-- times, and a shop opened next month started on the system defaults. Now:
--
--   a location's own row  (msg_credit_score_settings)          wins, else
--   the business default  (msg_credit_score_settings_defaults)  applies, else
--   the system defaults written in the code.
--
-- The default lives in its own table rather than as a NULL loc_id because
-- loc_id is in msg_credit_score_settings' primary key. Same columns and the same
-- rules (weights add to 100, bands rise, block <= approve). One row per business.
-- Existing location rows are untouched: they were set for that location, which
-- is exactly what an override is.
--
-- Idempotent; safe to re-run on every deploy.

CREATE TABLE IF NOT EXISTS mystoreguard.msg_credit_score_settings_defaults (
    id                        text        PRIMARY KEY,
    tenant_id                 text        NOT NULL,
    org_id                    text        NOT NULL,
    bus_id                    text        NOT NULL,
    weight_repayment_history  integer     NOT NULL,
    weight_plan_history       integer     NOT NULL,
    weight_outstanding_load   integer     NOT NULL,
    weight_relationship       integer     NOT NULL,
    band_excellent_min        integer     NOT NULL,
    band_good_min             integer     NOT NULL,
    band_fair_min             integer     NOT NULL,
    band_poor_min             integer     NOT NULL,
    approval_min_score        integer,
    block_min_score           integer,
    is_active                 boolean     NOT NULL DEFAULT true,
    cdatetime                 timestamptz NOT NULL DEFAULT now(),
    created_by                text,
    udatetime                 timestamptz,
    updated_by                text
);

CREATE UNIQUE INDEX IF NOT EXISTS ux_msg_credit_score_settings_defaults_bus
    ON mystoreguard.msg_credit_score_settings_defaults (tenant_id, org_id, bus_id);

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_msg_credit_score_defaults_weights') THEN
        ALTER TABLE mystoreguard.msg_credit_score_settings_defaults
            ADD CONSTRAINT ck_msg_credit_score_defaults_weights
            CHECK (weight_repayment_history + weight_plan_history
                   + weight_outstanding_load + weight_relationship = 100);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_msg_credit_score_defaults_bands') THEN
        ALTER TABLE mystoreguard.msg_credit_score_settings_defaults
            ADD CONSTRAINT ck_msg_credit_score_defaults_bands
            CHECK (band_poor_min < band_fair_min AND band_fair_min < band_good_min
                   AND band_good_min < band_excellent_min);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_msg_credit_score_defaults_gates') THEN
        ALTER TABLE mystoreguard.msg_credit_score_settings_defaults
            ADD CONSTRAINT ck_msg_credit_score_defaults_gates
            CHECK (block_min_score IS NULL OR approval_min_score IS NULL
                   OR block_min_score <= approval_min_score);
    END IF;
END $$;

-- The history table records the business default's changes too; its loc_id is
-- part of its key, so the default's history is written with the location the
-- person was working in and the summary says "business default".

-- Invariants, whatever later migrations add.
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_indexes
                    WHERE schemaname = 'mystoreguard'
                      AND indexname = 'ux_msg_credit_score_settings_defaults_bus'
                      AND indexdef ILIKE '%UNIQUE%') THEN
        RAISE EXCEPTION 'msg_credit_score_settings_defaults must be one row per business';
    END IF;
    IF EXISTS (SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'mystoreguard'
                  AND table_name = 'msg_credit_score_settings_defaults'
                  AND column_name = 'loc_id') THEN
        RAISE EXCEPTION 'the business default must not carry a location';
    END IF;
END $$;
