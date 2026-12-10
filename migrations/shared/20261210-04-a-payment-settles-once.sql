-- A payment settles a tenant's bills ONCE (2026-12-10).
--
-- GET /payments/verify?reference=R and the Paystack webhook both settle "everything the
-- tenant owes" when the payment R covers it. Nothing remembered that R had already done
-- so: a tenant who paid GHS 500 once could call /verify with the same reference next
-- month, Paystack still answers "success, 50000", that covers a GHS 400 bill, and the
-- new month was marked PAID for nothing -- every month, with one old payment.
--
-- Core now writes each reference here in the same transaction as the settlement. A
-- reference already here settles nothing again. The primary key is what makes the
-- webhook and /verify, arriving together for the same checkout, settle once between
-- them.
--
-- Core runs without this table (it settles as before) until it exists.
--
-- Idempotent; safe to re-run.

BEGIN;

CREATE TABLE IF NOT EXISTS core_platform.cp_settled_payment_references (
    reference     text        PRIMARY KEY,
    tenant_id     text        NOT NULL,
    amount_minor  bigint,
    settled_at    timestamptz NOT NULL DEFAULT now(),
    settled_by    text
);

-- WHAT THE PAYMENT PAID FOR, AND WHAT WAS GIVEN BACK.
--
-- A payment larger than the balance it settled (the balance went down between the
-- checkout opening and the money arriving -- the nightly charge took the card, or a
-- colleague paid in another tab) used to settle the bills and keep the rest, credited
-- nowhere. covered_minor is what it settled; the surplus is refunded to the payer and
-- the refund recorded here, so a refund that the gateway refused is still on a list
-- somebody can work from (refund_status = 'FAILED').
ALTER TABLE core_platform.cp_settled_payment_references
    ADD COLUMN IF NOT EXISTS covered_minor  bigint,
    ADD COLUMN IF NOT EXISTS refund_minor   bigint,
    ADD COLUMN IF NOT EXISTS refund_status  text,
    ADD COLUMN IF NOT EXISTS refund_error   text,
    ADD COLUMN IF NOT EXISTS refunded_at    timestamptz;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint
                    WHERE conname = 'ck_cp_settled_payment_references_refund_status') THEN
        ALTER TABLE core_platform.cp_settled_payment_references
            ADD CONSTRAINT ck_cp_settled_payment_references_refund_status
            CHECK (refund_status IS NULL OR refund_status IN ('DUE', 'REFUNDED', 'FAILED'));
    END IF;
END $$;

CREATE INDEX IF NOT EXISTS ix_cp_settled_payment_references_refund_failed
    ON core_platform.cp_settled_payment_references (settled_at)
    WHERE refund_status IN ('DUE', 'FAILED');

CREATE INDEX IF NOT EXISTS ix_cp_settled_payment_references_tenant
    ON core_platform.cp_settled_payment_references (tenant_id, settled_at DESC);

COMMENT ON TABLE core_platform.cp_settled_payment_references IS
    'Each payment reference that has settled a tenant''s bills. One settlement per reference (no replay).';

DO $$
DECLARE r text;
BEGIN
    FOR r IN SELECT control_plane.app_logins_here('coreplatform') LOOP
        EXECUTE format('GRANT SELECT, INSERT, UPDATE ON core_platform.cp_settled_payment_references TO %I', r);
    END LOOP;
    FOR r IN SELECT control_plane.app_logins_here('deladetech') LOOP
        EXECUTE format('GRANT SELECT ON core_platform.cp_settled_payment_references TO %I', r);
    END LOOP;
END $$;

COMMIT;
