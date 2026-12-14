-- 20261214-10-storefront-version-page-defaults.sql
-- Daily offers and Instalment versions can choose their products by rule.
--
-- 20261213-60 let a version take "All products" or "By details", except on the
-- three pages whose every item needs something typed in: Bidding (an auction
-- window), Daily offers (an offer window) and Instalment (the plan it is sold
-- on). A product that arrives by rule had nowhere to carry that, so those pages
-- stayed hand-picked. The owner wants Daily offers and Instalment to work like
-- every other page.
--
-- So the version itself carries it, for every product it matches:
--   offer_starts_at / offer_ends_at   DAILY_OFFER: one window for the whole
--                                      version (end required, start optional).
--   installment_policy_id              INSTALLMENT: the plan every matched
--                                      product is sold on.
-- Hand-picked (PICKED) versions ignore these and keep their per-item values.
-- Bidding stays hand-picked: each lot is its own auction.
--
-- Nullable, no default: an older client that names none of them gets a version
-- exactly like before. Idempotent; safe to re-run on every deploy.

ALTER TABLE mystoreguard.msg_ecommerce_versions
    ADD COLUMN IF NOT EXISTS offer_starts_at       timestamptz,
    ADD COLUMN IF NOT EXISTS offer_ends_at         timestamptz,
    ADD COLUMN IF NOT EXISTS installment_policy_id text;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint
                    WHERE conname = 'ck_msg_ecommerce_versions_offer_window') THEN
        ALTER TABLE mystoreguard.msg_ecommerce_versions
            ADD CONSTRAINT ck_msg_ecommerce_versions_offer_window
            CHECK (offer_starts_at IS NULL OR offer_ends_at IS NULL
                   OR offer_ends_at > offer_starts_at);
    END IF;
END $$;

-- Invariants, whatever later migrations add.
DO $$
DECLARE missing text;
BEGIN
    SELECT string_agg(c, ', ') INTO missing
      FROM (VALUES ('offer_starts_at'), ('offer_ends_at'), ('installment_policy_id')) AS v(c)
     WHERE NOT EXISTS (
        SELECT 1 FROM information_schema.columns
         WHERE table_schema = 'mystoreguard'
           AND table_name = 'msg_ecommerce_versions' AND column_name = v.c);
    IF missing IS NOT NULL THEN
        RAISE EXCEPTION 'msg_ecommerce_versions is missing: %', missing;
    END IF;
END $$;
