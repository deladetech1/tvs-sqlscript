-- 20261213-60-storefront-version-product-modes.sql
-- How a storefront page version chooses its products.
--
-- Until now a version was always a hand-built list (msg_ecommerce_version_items),
-- whether the shop clicked products one at a time or pressed "Select all", which
-- copied every listed product into the list at that moment. Three modes now:
--
--   PICKED  the hand-built list, in the order the shop set. What every existing
--           version is, so every existing version is migrated to it and keeps
--           showing exactly what it shows today.
--   ALL     every product the storefront lists, worked out when the page is
--           drawn. A product listed tomorrow appears by itself.
--   RULES   products picked by their details (category, brand, tags, supplier,
--           price, stock, how new, batch custom fields...), matching all or any
--           of the conditions in product_rules. Also worked out when the page is
--           drawn. pinned_product_ids are always in (first, in that order);
--           excluded_product_ids never are.
--
-- The column default is PICKED, not ALL, so anything that inserts a version
-- without naming a mode (an older client, a template) still gets the
-- hand-built behaviour it was written for. The admin screen chooses ALL for a
-- new version itself.
--
-- Idempotent; safe to re-run on every deploy.

ALTER TABLE mystoreguard.msg_ecommerce_versions
    ADD COLUMN IF NOT EXISTS product_mode         text   NOT NULL DEFAULT 'PICKED',
    ADD COLUMN IF NOT EXISTS product_rules        jsonb  NOT NULL DEFAULT '{"match": "ALL", "conditions": []}'::jsonb,
    ADD COLUMN IF NOT EXISTS pinned_product_ids   text[] NOT NULL DEFAULT ARRAY[]::text[],
    ADD COLUMN IF NOT EXISTS excluded_product_ids text[] NOT NULL DEFAULT ARRAY[]::text[];

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint
                    WHERE conname = 'ck_msg_ecommerce_versions_product_mode') THEN
        ALTER TABLE mystoreguard.msg_ecommerce_versions
            ADD CONSTRAINT ck_msg_ecommerce_versions_product_mode
            CHECK (product_mode IN ('ALL', 'RULES', 'PICKED'));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint
                    WHERE conname = 'ck_msg_ecommerce_versions_product_rules') THEN
        ALTER TABLE mystoreguard.msg_ecommerce_versions
            ADD CONSTRAINT ck_msg_ecommerce_versions_product_rules
            CHECK (jsonb_typeof(product_rules) = 'object'
                   AND COALESCE(product_rules->>'match', 'ALL') IN ('ALL', 'ANY')
                   AND jsonb_typeof(COALESCE(product_rules->'conditions', '[]'::jsonb)) = 'array');
    END IF;
END $$;

-- Invariants, whatever later migrations add.
DO $$
DECLARE missing text;
BEGIN
    SELECT string_agg(c, ', ') INTO missing
      FROM (VALUES ('product_mode'), ('product_rules'),
                   ('pinned_product_ids'), ('excluded_product_ids')) AS v(c)
     WHERE NOT EXISTS (
        SELECT 1 FROM information_schema.columns
         WHERE table_schema = 'mystoreguard'
           AND table_name = 'msg_ecommerce_versions' AND column_name = v.c);
    IF missing IS NOT NULL THEN
        RAISE EXCEPTION 'msg_ecommerce_versions is missing: %', missing;
    END IF;

    -- A version that names no mode is a hand-built list. If this default ever
    -- moved to ALL, every version inserted by older code would silently start
    -- showing the whole catalogue.
    IF (SELECT column_default FROM information_schema.columns
         WHERE table_schema = 'mystoreguard' AND table_name = 'msg_ecommerce_versions'
           AND column_name = 'product_mode') NOT LIKE '''PICKED''%' THEN
        RAISE EXCEPTION 'msg_ecommerce_versions.product_mode must default to PICKED';
    END IF;
END $$;
