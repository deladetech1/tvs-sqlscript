-- CloudHams: a bill line at 0.00 is "price not set" until billing either sets the price or
-- approves it as free with a reason (the redesign's four price states: priced, price not set,
-- approved free, waived).
--
-- Charges are never changed (hospital.charges_are_final), so the approval is its own row:
-- who approved the line as free, when and why. One per line; audited.
--
-- Idempotent; safe to re-run.

BEGIN;

CREATE TABLE IF NOT EXISTS hospital.hospital_charge_free_approvals (
    charge_id   text PRIMARY KEY REFERENCES hospital.hospital_charges(id) ON DELETE CASCADE,
    tenant_id   text NOT NULL,
    bus_id      text NOT NULL,
    approved_by text,
    approved_at timestamptz NOT NULL DEFAULT now(),
    reason      text NOT NULL CHECK (length(btrim(reason)) BETWEEN 1 AND 300)
);

COMMIT;
