-- 20261212-43-qpickstore-plans-differ.sql
--
-- QPickStore's plans differ (owner's price decision 2026-12-12). Until now every tier included
-- the whole storefront (20261028-50) and the tiers differed only by seats.
--
--   BASIC    the shop, templates, orders, stock and the back office
--            (qpickstore.storefront, .pages, .pricing, .orders)
--   ADVANCE  + auctions and coins            (qpickstore.auctions, moves up from BASIC)
--            + the Pre-used page             (qpickstore.pre-used, new)
--            + the shop's own domain         (qpickstore.custom-domain, new)
--   PREMIUM  + several locations             (qpickstore.locations, new)
--
-- The Market stays on every plan: it is the shop's always-on buy-now page (the back office
-- gives it no switch), so the owner's "Market and Pre-used pages" is the Pre-used page here.
--
-- tvs-mystoreguard-bk src/utils/qpick_plan.py reads these rows (QPickStore's tier, from
-- cp_business_app_tier) and refuses a write that STARTS one of them on a lower plan with 403
-- plan_required; what a shop already made stays readable (and can be wound down). The
-- MyStoreGuard frontend padlocks the same keys (src/data/qpickPlan.ts).
--
-- Runs after 20261028-50 every deploy (later wins: qpickstore.auctions ends at ADVANCE).
-- Asserts invariants, never counts.

BEGIN;

INSERT INTO core_platform.cp_app_feature_catalog (feature_key, app_id, title, min_tier_rank, description) VALUES
('qpickstore.pages',         'app-qpickstore', 'Pages & Appearance', 1, 'Home, Market and pages you build, with templates, versions, promotion and your own look'),
('qpickstore.auctions',      'app-qpickstore', 'Auctions & Coins',   2, 'Timed auctions on the storefront, bidding with coins your shoppers buy, and coin packages'),
('qpickstore.pre-used',      'app-qpickstore', 'Pre-used Page',      2, 'A page for second-hand and refurbished goods, with their condition shown'),
('qpickstore.custom-domain', 'app-qpickstore', 'Your Own Domain',    2, 'Your shop at your own address (shop.yourname.com) as well as the one it was given'),
('qpickstore.locations',     'app-qpickstore', 'Several Locations',  3, 'Run the shop from more than one of your locations')
ON CONFLICT (feature_key) DO UPDATE SET
    app_id        = EXCLUDED.app_id,
    title         = EXCLUDED.title,
    min_tier_rank = EXCLUDED.min_tier_rank,
    description   = EXCLUDED.description,
    is_active     = true;

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM core_platform.cp_app_feature_catalog
                WHERE feature_key LIKE 'qpickstore.%' AND app_id <> 'app-qpickstore') THEN
        RAISE EXCEPTION 'a qpickstore.* feature belongs to another app';
    END IF;
    IF EXISTS (SELECT 1 FROM core_platform.cp_app_feature_catalog
                WHERE app_id = 'app-qpickstore' AND (min_tier_rank < 1 OR min_tier_rank > 3)) THEN
        RAISE EXCEPTION 'QPickStore features sit at Basic, Advance or Premium (never Enterprise)';
    END IF;
    -- The plans differ: something at every tier.
    IF (SELECT count(DISTINCT min_tier_rank) FROM core_platform.cp_app_feature_catalog
         WHERE app_id = 'app-qpickstore' AND is_active) < 3 THEN
        RAISE EXCEPTION 'QPickStore must sell something at Basic, Advance and Premium';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM core_platform.cp_app_feature_catalog
                    WHERE feature_key = 'qpickstore.auctions' AND min_tier_rank = 2) THEN
        RAISE EXCEPTION 'auctions and coins are Advance';
    END IF;
END $$;

COMMIT;
