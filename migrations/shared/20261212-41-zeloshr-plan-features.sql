-- What each ZelosHR plan includes.
--
-- Until now every ZelosHR plan unlocked the same features, so the new per-employee prices
-- (2026-12-12: USD 2 / 3.50 / 5.50 on Basic / Advance / Premium) bought nothing extra at each
-- step. From here:
--
--   BASIC   (1)  core HR, leave, attendance, payroll and the employee portal
--   ADVANCE (2)  hiring, onboarding and leaving, performance, devices, loans, approvals, pay changes
--   PREMIUM (3)  surveys, disciplinary cases, payroll in more than one country, the audit trail
--   ENTERPRISE (4) is the same product SELF-HOSTED: it includes everything PREMIUM does and
--   never gates a feature on its own. Nothing here is rank 4 (asserted below).
--
-- Tiers are cumulative (20260821-02): a business on rank R has every feature whose
-- min_tier_rank <= R. The tier is the highest live ZelosHR subscription the business holds
-- (core_platform.cp_business_app_tier).
--
-- feature_key is the contract between this file, the API (tvs-zeloshr-admin-bk
-- app/src/Shared/Plan/ZelosHrPlan.cs: route rules, in-handler checks, background work) and the
-- padlocks in the HR app and the employee portal (GET /api/v1/plan). title and description are
-- shown to CUSTOMERS on the Core Platform plan comparison, so they say what the feature does for
-- them, not how it is built.
--
-- Rank 1 rows are listed so the plan page shows the whole offer; the API does not gate them.
-- Downgrading never deletes anything: a locked feature keeps what was made with it readable
-- (except the audit trail, where viewing IS the feature), only creating and changing stop, and
-- its background work (interview and pre-hire reminders, device clock-ins) pauses.
--
-- Not listed because they are not built yet (so not sold): learning, API access and webhooks,
-- e-signature on HR documents. Add their rows in a NEW file once they exist (later file wins).
--
-- Idempotent: re-runs on every deploy; a later edit to a row here wins.

BEGIN;

INSERT INTO core_platform.cp_app_feature_catalog (feature_key, app_id, title, min_tier_rank, description) VALUES
-- ---- BASIC: run HR and pay people ---------------------------------------------------
('zeloshr.people',          'app-zeloshr', 'Employee Records & Org Chart',    1, 'One record for every employee, a searchable directory, the org chart and every change from hire to exit'),
('zeloshr.documents',       'app-zeloshr', 'Employee Documents',              1, 'Contracts, IDs and certificates kept on each employee, with expiry reminders'),
('zeloshr.custom-fields',   'app-zeloshr', 'Custom Fields',                   1, 'Record the employee details that matter to your company'),
('zeloshr.assets',          'app-zeloshr', 'Company Assets',                  1, 'Laptops, phones and keys: who has what, and getting them back'),
('zeloshr.leave',           'app-zeloshr', 'Leave Management',                1, 'Leave types, balances, requests, approvals, public holidays and a team calendar'),
('zeloshr.attendance',      'app-zeloshr', 'Attendance & Timesheets',         1, 'Clock in from phone or browser with location and office-network checks, shifts, schedules and timesheets'),
('zeloshr.payroll',         'app-zeloshr', 'Payroll with SSNIT & PAYE',       1, 'Monthly payroll with statutory deductions, payslips, bank and mobile money payment files and returns'),
('zeloshr.employee-portal', 'app-zeloshr', 'Employee Self-Service Portal',    1, 'Employees see their payslips, request leave, clock in and keep their details up to date'),
-- ---- ADVANCE: hire, grow and manage people ------------------------------------------
('zeloshr.recruitment',     'app-zeloshr', 'Recruitment & Applicant Tracking', 2, 'A careers page, job openings, a candidate pipeline, interview booking, assessments and offers'),
('zeloshr.onboarding',      'app-zeloshr', 'Onboarding',                      2, 'New hires fill in their details before day one, with checklists so nothing is missed'),
('zeloshr.offboarding',     'app-zeloshr', 'Offboarding',                     2, 'Handover, clearance, exit interviews and final settlement when someone leaves'),
('zeloshr.performance',     'app-zeloshr', 'Goals & Performance Reviews',     2, 'Goals with check-ins, review cycles, self-reviews, calibration and coaching notes'),
('zeloshr.biometric-devices','app-zeloshr','Biometric Clock-in Devices',      2, 'Connect ZKTeco and Hikvision fingerprint and face devices so clock-ins arrive by themselves'),
('zeloshr.loans',           'app-zeloshr', 'Staff Loans & Advances',          2, 'Lend to staff and recover it from payroll automatically'),
('zeloshr.approval-routing','app-zeloshr', 'Approval Routing',                2, 'Decide who approves each kind of request, in what order, and when it escalates'),
('zeloshr.compensation',    'app-zeloshr', 'Compensation Changes',            2, 'Propose, approve and track pay rises and pay changes, with a full history'),
-- ---- PREMIUM: the whole organisation ------------------------------------------------
('zeloshr.surveys',         'app-zeloshr', 'Employee Surveys',                3, 'Pulse and engagement surveys with anonymous answers and results'),
('zeloshr.disciplinary',    'app-zeloshr', 'Disciplinary Cases',              3, 'Raise, investigate and close disciplinary cases with hearings, outcomes and appeals'),
('zeloshr.multi-country-payroll','app-zeloshr','Payroll in Several Countries', 3, 'Pay people in more than one country, each with its own rules, such as Kenya and Nigeria'),
('zeloshr.audit-trail',     'app-zeloshr', 'Audit Trail',                     3, 'Who changed what, and when, across the whole of ZelosHR')
ON CONFLICT (feature_key) DO UPDATE SET
    app_id        = EXCLUDED.app_id,
    title         = EXCLUDED.title,
    min_tier_rank = EXCLUDED.min_tier_rank,
    description   = EXCLUDED.description,
    is_active     = true;

-- ===================================================================== invariants
DO $$
DECLARE bad text;
BEGIN
    -- ENTERPRISE is self-hosted PREMIUM: a rank-4 feature is sold to nobody.
    SELECT string_agg(feature_key, ', ') INTO bad FROM core_platform.cp_app_feature_catalog
     WHERE app_id = 'app-zeloshr' AND min_tier_rank > 3;
    IF bad IS NOT NULL THEN
        RAISE EXCEPTION 'ZelosHR feature(s) gated at ENTERPRISE, which buys no features: %', bad;
    END IF;
    -- Every key names its own app: zeloshr.* is app-zeloshr, and nothing of app-zeloshr is named otherwise.
    SELECT string_agg(feature_key || ' (' || app_id || ')', ', ') INTO bad FROM core_platform.cp_app_feature_catalog
     WHERE (app_id = 'app-zeloshr' OR feature_key LIKE 'zeloshr.%')
       AND NOT (app_id = 'app-zeloshr' AND feature_key LIKE 'zeloshr.%');
    IF bad IS NOT NULL THEN
        RAISE EXCEPTION 'ZelosHR feature key(s) not prefixed by their app: %', bad;
    END IF;
    -- Customers read these on the plan comparison: no blank titles or descriptions.
    SELECT string_agg(feature_key, ', ') INTO bad FROM core_platform.cp_app_feature_catalog
     WHERE app_id = 'app-zeloshr' AND (btrim(title) = '' OR btrim(coalesce(description, '')) = '');
    IF bad IS NOT NULL THEN
        RAISE EXCEPTION 'ZelosHR feature(s) without a customer-facing title or description: %', bad;
    END IF;
    -- Each hosted tier sells something, so each step up is worth paying for.
    SELECT string_agg('rank ' || r.rank, ', ') INTO bad
      FROM (VALUES (1), (2), (3)) AS r(rank)
     WHERE NOT EXISTS (SELECT 1 FROM core_platform.cp_app_feature_catalog f
                        WHERE f.app_id = 'app-zeloshr' AND f.min_tier_rank = r.rank AND f.is_active);
    IF bad IS NOT NULL THEN
        RAISE EXCEPTION 'ZelosHR has no active feature at: %', bad;
    END IF;
    -- The keys the API gates on (ZelosHrFeatures in tvs-zeloshr-admin-bk) are all here and active:
    -- a missing row makes the API refuse that feature to every plan.
    SELECT string_agg(k, ', ') INTO bad
      FROM unnest(ARRAY['zeloshr.recruitment', 'zeloshr.onboarding', 'zeloshr.offboarding', 'zeloshr.performance',
                        'zeloshr.biometric-devices', 'zeloshr.loans', 'zeloshr.approval-routing', 'zeloshr.compensation',
                        'zeloshr.surveys', 'zeloshr.disciplinary', 'zeloshr.multi-country-payroll', 'zeloshr.audit-trail']) AS k
     WHERE NOT EXISTS (SELECT 1 FROM core_platform.cp_app_feature_catalog f
                        WHERE f.feature_key = k AND f.app_id = 'app-zeloshr' AND f.is_active AND f.min_tier_rank BETWEEN 2 AND 3);
    IF bad IS NOT NULL THEN
        RAISE EXCEPTION 'ZelosHR gated feature(s) missing, retired or not Advance/Premium: %', bad;
    END IF;
END $$;

COMMIT;
