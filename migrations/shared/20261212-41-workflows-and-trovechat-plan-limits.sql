-- 20261212-41-workflows-and-trovechat-plan-limits.sql
--
-- The plan page's words for the limits the 2026-12-12 price decision set (the numbers live in
-- tvs-shared-apps-bk: internal/apps/workflows/plan.go and internal/apps/trovechat/plan.go). Core
-- Platform's /subscriptions/plan-comparison reads these descriptions, so they must say the same.
--
--   Workflows   live workflows 5 / 20 / 100; runs a month 1,000 / 5,000 / 25,000;
--               AI step credits a month 50 / 500 / 2,000; steps in one run 500 / 2,000 / 5,000
--               (a For each counts every item's steps); builders unlimited on every plan.
--   TroveChat   people in one call 10 (Basic huddles) / 50 / 100; recording 20 hours a month
--               (Premium).
--
-- Only descriptions change (titles and tiers are the earlier files'). Runs after them (later
-- wins), every deploy. Asserts invariants, not counts.

BEGIN;

UPDATE core_platform.cp_app_feature_catalog SET description = v.description
  FROM (VALUES
    ('workflows.designer',
     'Start on any app''s event, on a schedule or by hand; conditions, email, SMS, bell notices, waits on working hours, variables and data steps, loops and sub-workflows. 5 live workflows, 1,000 runs a month and up to 500 steps in one run; unlimited builders'),
    ('workflows.app_actions',
     'Act inside your other apps (each needs its own subscription) as an automation account. 20 live workflows, 5,000 runs a month and up to 2,000 steps in one run'),
    ('workflows.ai',
     'Summarise, classify, extract and write with the organisation''s AI provider. 500 AI step credits a month (2,000 on Premium)'),
    ('workflows.scale',
     '100 live workflows, 25,000 runs a month, 2,000 AI step credits a month and up to 5,000 steps in one run'),
    ('trovechat.huddles',
     'Start a voice call in any conversation, up to 10 people in a call'),
    ('trovechat.video-meetings',
     'Video calls with screen sharing, a whiteboard, hands and recordings. Up to 50 people in a call (100 on Premium)'),
    ('trovechat.recording',
     'Record huddles and meetings and keep the recording in the conversation. 20 hours of recording a month')
  ) AS v(feature_key, description)
 WHERE core_platform.cp_app_feature_catalog.feature_key = v.feature_key
   AND core_platform.cp_app_feature_catalog.description IS DISTINCT FROM v.description;

-- Invariants: the rows this file words are still where the earlier files put them.
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM core_platform.cp_app_feature_catalog
                WHERE feature_key IN ('workflows.designer', 'workflows.app_actions', 'workflows.ai', 'workflows.scale')
                  AND app_id <> 'app-workflows') THEN
        RAISE EXCEPTION 'a workflows.* feature belongs to another app';
    END IF;
    IF EXISTS (SELECT 1 FROM core_platform.cp_app_feature_catalog
                WHERE feature_key IN ('trovechat.huddles', 'trovechat.video-meetings', 'trovechat.recording')
                  AND app_id <> 'app-trovechat') THEN
        RAISE EXCEPTION 'a trovechat.* feature belongs to another app';
    END IF;
    IF EXISTS (SELECT 1 FROM core_platform.cp_app_feature_catalog
                WHERE app_id IN ('app-workflows', 'app-trovechat') AND min_tier_rank >= 4) THEN
        RAISE EXCEPTION 'nothing is gated at rank 4 (Enterprise is self-hosted, not a bigger plan)';
    END IF;
END $$;

COMMIT;
