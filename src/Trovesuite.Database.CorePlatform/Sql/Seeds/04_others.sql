-- Set the search path to core_platform schema for this session
SET search_path TO core_platform;

-- System tenant is now created in 5_insert_role.sql (before roles are inserted)

-- Note: Role-permission mappings are handled automatically by triggers
-- Only the default role mapping is defined here for the system default group

-- Link User Profile role to permissions (self-service permissions for regular users)
INSERT INTO core_platform.cp_role_permissions (tenant_id, role_id, permission_id) VALUES
('system-tenant-id', 'role-default-group', 'permission-user-get-own'),
('system-tenant-id', 'role-default-group', 'permission-user-update-own'),
('system-tenant-id', 'role-default-group', 'permission-user-groups-get-own'),
('system-tenant-id', 'role-default-group', 'permission-user-roles-get-own'),
('system-tenant-id', 'role-default-group', 'permission-user-login-settings-get'),
('system-tenant-id', 'role-default-group', 'permission-user-login-settings-update'),
('system-tenant-id', 'role-default-group', 'permission-user-change-password'),
('system-tenant-id', 'role-default-group', 'permission-user-upload-profile-picture'),
('system-tenant-id', 'role-default-group', 'permission-user-locations-get-own'),
('system-tenant-id', 'role-default-group', 'permission-theme-get'),
('system-tenant-id', 'role-default-group', 'permission-theme-update'),
('system-tenant-id', 'role-default-group', 'permission-business-app-get'),
('system-tenant-id', 'role-default-group', 'permission-currency-get')
ON CONFLICT (tenant_id, role_id, permission_id) DO NOTHING;
-- cp_role_permissions has no data columns worth overwriting (pure many-to-many), keep DO NOTHING.

-- Business App Admin needs to read the current app subscription when opening
-- the appstore Subscribe modal (the tier picker hides itself if a tier already
-- exists for this (tenant, app)). The trigger-based auto-assignment only gives
-- this role rt-business-app permissions, so we grant subscription-get explicitly.
INSERT INTO core_platform.cp_role_permissions (tenant_id, role_id, permission_id) VALUES
('system-tenant-id', 'role-business-app-admin', 'permission-subscription-get')
ON CONFLICT (tenant_id, role_id, permission_id) DO NOTHING;

-- =============================================
-- CORE PLATFORM ADMIN: every Core Platform permission, and nothing from any app
-- =============================================
-- Granted here rather than by a trigger. The resource-type trigger hands a role only the
-- permissions of its own resource type, and this role spans all twenty of them; the
-- alternative was a fourth bespoke trigger function beside the three already in
-- Triggers/01_auto_assign_permissions.sql, each of which has to be edited in two places to
-- stay complete. A SELECT states the rule once, and because seeds re-run on every deploy it
-- picks up Core Platform permissions added later without anyone remembering to.
--
-- The boundary is the permission's own namespace, NOT its resource type. Resource types look
-- like the obvious test and are the wrong one: rt-expenses and rt-file are Core Platform
-- resource types that MyStoreGuard and LoanDrift re-parent under their own rt-subscribed-app-%
-- when their seeds run. A parentage test would therefore include permission-expense-* and
-- permission-cp-file-* on a fresh database — this file runs before the apps re-parent anything
-- — and exclude them on the next deploy, when it runs after. Same seeds, two different roles.
--
-- Every app permission is prefixed with its app (permission-msg-, permission-loandrift-,
-- permission-zeloshr-) and no Core Platform permission is, so the namespace says plainly what
-- the hierarchy only implies, and says the same thing whenever it is asked. A new app means
-- adding a line here — as it means adding lines in a dozen other places.
--
-- Deleting activity logs is withheld: an administrator who can erase the record of what they
-- did is not one the record can be trusted about. Reading them is included.
INSERT INTO core_platform.cp_role_permissions (tenant_id, role_id, permission_id)
SELECT 'system-tenant-id', 'role-cp-admin', p.id
FROM core_platform.cp_permissions p
WHERE p.id NOT LIKE 'permission-msg-%'
  AND p.id NOT LIKE 'permission-loandrift-%'
  AND p.id NOT LIKE 'permission-zeloshr-%'
  AND p.id NOT LIKE 'permission-crm-%'
  AND p.id NOT LIKE 'permission-projects-%'
  AND p.id NOT LIKE 'permission-invoicing-%'
  AND p.id NOT LIKE 'permission-accounting-%'
  AND p.id NOT LIKE 'permission-expenses-%'
  AND p.id NOT LIKE 'permission-hms-%'
  AND p.id NOT LIKE 'permission-scm-%'
  AND p.id NOT LIKE 'permission-sms-%'
  AND p.id NOT LIKE 'permission-mfg-%'
  AND p.id NOT LIKE 'permission-helpdesk-%'
  AND p.id NOT LIKE 'permission-office-%'
  AND p.id NOT LIKE 'permission-workflows-%'
  -- The retired R0 apps (dev only): kept so the deploy that retires them (20261110-03, which runs
  -- after this seed) does not first hand their permissions to role-cp-admin.
  AND p.id NOT LIKE 'permission-docs-%'
  AND p.id NOT LIKE 'permission-sheets-%'
  AND p.id NOT LIKE 'permission-slides-%'
  AND p.id NOT LIKE 'permission-hospital-%'
  AND p.id NOT LIKE 'permission-trovechat-%'
  AND p.id <> 'permission-cp-logs-delete'
ON CONFLICT (tenant_id, role_id, permission_id) DO NOTHING;

-- An app's permissions reach role-cp-admin if its exclusion line above is missing when they are
-- created (seeds re-run on every deploy and see what shared files created last time). Remove any
-- grant of another app's permission so the cross-app check in migrations/shared/20260929-11 holds.
-- Only rows whose permission carries an app_prefix other than the platform's are touched.
DELETE FROM core_platform.cp_role_permissions rp
 USING core_platform.cp_permissions p
 WHERE p.id = rp.permission_id
   AND rp.role_id = 'role-cp-admin'
   AND COALESCE(p.app_prefix, '') NOT IN ('', 'cp');

-- =============================================
-- NAVIGATION PERMISSIONS FOR EVERY CORE PLATFORM ADMIN ROLE
-- =============================================
-- Nothing in this platform sits on its own: a location belongs to a business,
-- a business to an organization, and every screen begins by asking which one
-- you are standing in. The auto-assign trigger only ever hands a role the
-- permissions of its OWN resource type, so a Location Admin could administer
-- locations but could not list the businesses they belong to — the picker at
-- the top of the page came back empty and the screen had nothing to show.
--
-- Every app role (MyStoreGuard, LoanDrift, ZelosHR) has been granted this same
-- block in its own 04_others.sql since the beginning, for exactly this reason.
-- The core platform's own roles never were. Read-only, and the floor below
-- which a role cannot navigate at all.
--
-- Three more permissions belong to this floor — business-app-get,
-- user-change-password and user-get-own — and are deliberately NOT repeated
-- here: every user is put in sysgrp-default-group, whose role-default-group
-- already grants all three (see above). Granting them again would be duplicating
-- a floor that is already under everybody.
INSERT INTO core_platform.cp_role_permissions (tenant_id, role_id, permission_id)
SELECT 'system-tenant-id', r.id, p.permission_id
FROM core_platform.cp_roles r
CROSS JOIN (VALUES
  ('permission-business-get'),
  ('permission-organization-get'),
  ('permission-business-app-get-locations'),
  ('permission-user-get-locations'),
  -- The App Store is where a person chooses which app to open, and it is gated on this: the
  -- page asks hasAnyPermissionForResource("app"), which only permission-app-* satisfies.
  -- Every app role has been given it since the beginning; the platform's own roles never
  -- were, so a Location Admin signing in met Unauthorized where the list of apps belongs.
  ('permission-app-get')
) AS p(permission_id)
WHERE r.tenant_id = 'system-tenant-id'
  AND r.is_system = true
  -- Owner and Admin already hold everything via their own triggers, and
  -- role-default-group is the self-service floor itself, not an admin role.
  AND r.id NOT IN ('role-owner', 'role-admin', 'role-default-group')
  -- App roles seed this block themselves, alongside the app-store permissions
  -- they also need. Left to them so each app keeps one place to look.
  AND r.resource_type_id NOT LIKE 'rt-subscribed-app-%'
ON CONFLICT (tenant_id, role_id, permission_id) DO NOTHING;

-- =============================================
-- CLEANUP: business-app-subscribe belongs to whoever manages subscriptions, not to everybody
-- =============================================
-- It had been travelling inside the navigation block every app role is given, so 64 seeded
-- roles held it — a cashier, a stock counter, a loan officer. It is not navigation. It is
-- the call that picks a paid tier out of cp_app_tier_configs and can spend the tenant's
-- one free-trial window.
--
-- Nothing was ever exposed by it: /business-apps/subscribe checks the permission and then
-- checks the caller's role against a hard-coded list of role-owner and role-admin, so every
-- other caller was refused at the second gate. That is the problem. The grant did nothing, so it read as
-- an ability people had, and the only thing standing behind it was a list of role ids that
-- somebody will one day, quite reasonably, replace with the permission check in front of it.
-- Removing it now means that day is uneventful.
--
-- Three roles keep it, and all three receive it from a trigger rather than a seeded row —
-- so there is nothing to re-grant here:
--   role-owner              every permission, by the Owner trigger
--   role-admin              every non-log permission, by the Admin trigger
--   role-business-app-admin its resource type IS rt-business-app; this is its whole job
--
-- Tenant-created roles are left alone: is_system = false means somebody ticked that box on
-- purpose, and this is not the place to overrule them.
--
-- Idempotent. Safe to re-run.
DELETE FROM core_platform.cp_role_permissions rp
USING core_platform.cp_roles r
WHERE rp.role_id = r.id
  AND rp.permission_id = 'permission-business-app-subscribe'
  AND r.is_system = true
  AND r.id NOT IN ('role-owner', 'role-admin')
  AND (r.resource_type_id IS DISTINCT FROM 'rt-business-app');

-- =============================================
-- NOTE: permission-app-get is load-bearing after all
-- =============================================
-- It was briefly retired here on the grounds that no endpoint checks it. No endpoint does —
-- but the App Store page does, and that is where somebody chooses which app to open. The
-- check is written hasAnyPermissionForResource("app"), which builds the id at runtime, so
-- grepping the frontends for the literal "permission-app-get" found nothing and the
-- conclusion drawn from that was wrong. Removing it left every role except Owner, Admin and
-- App Admin looking at Unauthorized where the list of apps should be.
--
-- The grants are back in each app's own seed file. Nothing to do here; this note exists so
-- the next person to notice it is enforced by no router does not reach the same conclusion.

-- Then insert into cp_groups
INSERT INTO core_platform.cp_groups (id, tenant_id, group_name, description, is_active, is_system, cdate, ctime, cdatetime) VALUES
('sysgrp-default-group', 'system-tenant-id', 'Default Group', 'Default system group for all users - provides basic self-service permissions', true, true, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP)
ON CONFLICT (tenant_id, group_name) DO UPDATE SET
    description = EXCLUDED.description,
    is_active   = EXCLUDED.is_active,
    is_system   = EXCLUDED.is_system;

-- Assign User Profile role to User Profile system group
-- Now using cp_assign_roles table with is_system=true instead of separate system_assign_roles table
INSERT INTO core_platform.cp_assign_roles (tenant_id, group_id, role_id, resource_type, is_active, is_system, cdate, ctime, cdatetime) VALUES
('system-tenant-id', 'sysgrp-default-group', 'role-default-group', 'system-group', true, true, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP)
ON CONFLICT (tenant_id, group_id, role_id) DO UPDATE SET
    resource_type = EXCLUDED.resource_type,
    is_active     = EXCLUDED.is_active,
    is_system     = EXCLUDED.is_system;

-- INSERT INTO SUBSCRIPTION TABLE --
INSERT INTO core_platform.cp_subscriptions (id, subscription_name, description, cdate, ctime, cdatetime) VALUES
('shared-subscription-enterprise', 'ENTERPRISE', 'Enterprise subscription', CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('shared-subscription-premium', 'PREMIUM', 'Premium subscription', CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('shared-subscription-advance', 'ADVANCE', 'Advance subscription', CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('shared-subscription-basic', 'BASIC', 'Basic subscription', CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP)
ON CONFLICT (id) DO UPDATE SET
    subscription_name = EXCLUDED.subscription_name,
    description       = EXCLUDED.description;

-- INSERT INTO APPS TABLE --
INSERT INTO core_platform.cp_apps (id, app_name, feature1, feature2, feature3, feature4, feature5, description, cdate, ctime, cdatetime, status, is_active) VALUES
('app-mystoreguard', 'MYSTOREGUARD', 'Point of Sale', 'Inventory Management', 'Sales Analytics', 'Customer Management', 'Receipt Printing', 'Complete POS solution for retail businesses with inventory tracking, sales reporting, and customer management', CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP, 'live', true),
('app-loandrift', 'LOANDRIFT', 'Loan Application', 'Credit Scoring', 'Approval Workflow', 'Payment Tracking', 'Document Management', 'Comprehensive loan approval system with automated credit scoring, multi-stage approval workflows, and payment tracking', CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP, 'live', true),
('app-zeloshr', 'ZELOSHR', 'Employee Management', 'Leave & Attendance', 'Org Structure', 'Onboarding & Recruitment', 'Performance Reviews', 'Complete HR platform for employee records, org structure, leave and attendance, onboarding, recruitment, and performance management', CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP, 'live', true),
-- CRM: hosted by the shared apps backend (tvs-shared-apps-bk), frontend tvs-crm-ft. 'beta'
-- while only the shell exists -- its modules are listed as coming soon. Registration
-- beyond this row (schema, role, routes) is migrations/shared/20261015-01-crm-joins-the-platform.sql.
('app-crm', 'CRM', 'Contacts & Companies', 'Leads & Pipeline', 'Activities & Follow-ups', 'Messaging & Campaigns', 'Support Tickets', 'Every customer, lead and conversation in one place: contacts, sales pipeline, follow-ups, messaging and support, connected to the rest of the suite', CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP, 'beta', true),
-- Projects: the project manager, hosted by the shared apps backend like the CRM; frontend
-- tvs-projects-ft. Registration beyond this row is migrations/shared/20261016-01-projects-joins-the-platform.sql.
('app-projects', 'PROJECTS', 'Boards & Backlogs', 'Sprints & Planning', 'Docs & Wikis', 'Time & Budgets', 'Reports & Automations', 'Plan and track every project in one place: boards, backlogs and sprints, docs, time and budgets, connected to the rest of the suite', CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP, 'beta', true),
-- Invoicing: invoices, quotes and payments for any business in any country, hosted by the
-- shared apps backend; frontend tvs-invoicing-ft. Registration beyond this row is
-- migrations/shared/20261019-01-invoicing-joins-the-platform.sql.
('app-invoicing', 'INVOICING', 'Invoices & Quotes', 'Online Payments', 'Taxes for Any Country', 'Recurring Billing', 'Reports & Reminders', 'Bill any customer anywhere: invoices and quotes in their currency and language, your own taxes, paid online, with reminders, recurring billing and reports', CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP, 'beta', true),
-- Expenses: claims, approvals, paying people back and budgets, hosted by the shared apps
-- backend; frontend tvs-expenses-ft. Registration beyond this row is
-- migrations/shared/20261019-26-expenses-joins-the-platform.sql.
('app-expenses', 'EXPENSES', 'Receipts & Claims', 'Approvals', 'Pay Back by MoMo or Bank', 'Budgets & Policies', 'Reports & Exports', 'Every business expense in one place: snap a receipt, claim it, get it approved and paid back by mobile money or bank, within budget and policy', CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP, 'beta', true),
-- HMS: hospitality and property management -- hotels, guest houses, short stays, restaurants,
-- landlords and property managers -- hosted by the shared apps backend; frontend tvs-hms-ft.
-- Registration beyond this row is migrations/shared/20261022-61-hms-joins-the-platform.sql.
-- Not app-hams below, which is a hospital system.
('app-hms', 'HMS', 'Reservations & Front Desk', 'Housekeeping & Maintenance', 'Restaurant & Bar POS', 'Rentals & Leases', 'Occupancy & Revenue Reports', 'Run hotels, guest houses, short stays, restaurants and rentals from one place: reservations, check-in, guest bills, housekeeping, POS, leases and rent, set up for your kind of business', CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP, 'beta', true),
-- SCM: supply chain management -- items, suppliers, purchasing and receiving, the inventory
-- ledger, sales orders, shipments and an exceptions control tower -- hosted by the shared apps
-- backend; frontend tvs-scm-ft. Billed once per business (shared/20261022-70).
-- Registration beyond this row is migrations/shared/20261026-01-scm-joins-the-platform.sql.
('app-scm', 'SCM', 'Items & Suppliers', 'Purchasing & Receiving', 'Inventory Ledger', 'Orders & Shipments', 'Control Tower', 'Run purchasing, stock and fulfilment from one place: items, suppliers, requisitions, purchase orders, receiving, a full inventory ledger, sales orders, shipments and an exceptions control tower', CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP, 'beta', true),
-- Manufacturing: plants, BOMs and routings, production orders and an offline shop floor, then
-- MRP, quality, traceability, maintenance and OEE -- hosted by the shared apps backend; frontend
-- tvs-mfg-ft. Stands alone; SCM is optional and shares its stock ledger. Registration beyond this row is
-- migrations/shared/20261029-30-mfg-joins-the-platform.sql.
('app-mfg', 'Manufacturing', 'BOMs & Routings', 'Production Orders', 'Shop Floor (offline)', 'Finite Scheduling', 'Readiness & Traceability', 'Run production from one place: plants, bills of materials, routings and work instructions, production orders with live material readiness, and an offline tablet shop floor, with SCM optional for purchasing and sales on the same stock', CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP, 'beta', true),
-- Help Desk (app-helpdesk): a service desk -- tickets, replies and internal notes, the employee portal,
-- queues, teams and SLAs, then catalogue, approvals, assets and ITSM -- hosted by the shared apps
-- backend; frontend tvs-helpdesk-ft. Stands alone, billed per business. Registration beyond this row
-- is migrations/shared/20261106-01-helpdesk-joins-the-platform.sql.
('app-helpdesk', 'Help Desk', 'Service Desk', 'Employee Portal', 'SLAs & Business Hours', 'Service Catalogue', 'Knowledge Base', 'Run a service desk from one place: tickets with public replies and internal notes, an employee portal, shared queues and teams, SLAs on business hours, a service catalogue and a knowledge base', CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP, 'beta', true),
-- Office (app-office): one suite of three editors -- Docs (documents), Sheets (workbooks) and
-- Slides (presentations) -- over one library, one editor at a time behind a lock, versions and
-- sharing; a business admin switches each editor on or off. Hosted by the shared apps backend
-- (module "office"); frontend tvs-office-ft. Stands alone, billed per business. Never "Word",
-- "Excel" or "PowerPoint" (trademarks). Registration beyond this row is
-- migrations/shared/20261110-01-office-joins-the-platform.sql. It replaces the R0 apps app-docs,
-- app-sheets and app-slides (dev only, never prod), retired by 20261110-03.
('app-office', 'Office', 'One Library', 'Docs, Sheets & Slides', 'Versions', 'Sharing', 'Audit Export', 'Write documents, build spreadsheets and make presentations in one place: one library of folders, editors in the browser for Word, Excel, PowerPoint, OpenDocument and CSV files, every save kept as a version, and sharing with the people you choose', CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP, 'beta', true),
-- Workflows (app-workflows): automations across the suite -- triggers on any app's events, on a
-- schedule or by hand; conditions, approvals, waits, App actions into the other apps, connectors,
-- AI and webhooks. Its engine and API are Core Platform's (tvs-coreplatform-bk
-- src/entities/workflows); its screens are served by the hub at /workflows until it has its own
-- frontend. Stands alone, billed per business. Registration beyond this row is
-- migrations/shared/20261111-41-workflows-joins-the-platform.sql. It was Settings > Workflows
-- before (2026-11-09..11, dev only, nobody subscribed).
('app-workflows', 'Workflows', 'Event, Schedule & Manual Triggers', 'Approvals & Waits', 'App Actions Across the Suite', 'Connectors & AI', 'Run History & Retries', 'Automate the work between your apps: start on any event, on a schedule or by hand, check conditions, ask for approval, act in the other apps, call outside services and AI, and see every run step by step', CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP, 'beta', true),
-- SMS: school management -- creches, primary, basic and high schools, colleges, universities,
-- technical and vocational institutes -- hosted by the shared apps backend; frontend tvs-sms-ft.
-- Billed per location (one school profile per location). Registration beyond this row is
-- migrations/shared/20261028-01-sms-joins-the-platform.sql. Not SMS the text message.
('app-sms', 'MyEduGuard', 'School Profile & Setup', 'Academic Structure', 'Students & Classes', 'Fees & Billing', 'Report Cards', 'Run a creche, a school, a college or a university from one place: its profile and levels, academic structure, students and classes, fees and report cards, set up for your kind of institution', CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP, 'beta', true),
-- QPickStore: MyStoreGuard's ecommerce sold as its own app, standalone or beside MyStoreGuard (owner,
-- 2026-10-28) -- served by the MyStoreGuard API and frontend, billed per business. Registration
-- beyond this row is
-- migrations/shared/20261028-50-qpickstore-joins-the-platform.sql.
('app-qpickstore', 'QPICKSTORE', 'Online Storefront', 'Pages & Appearance', 'Products & Stock', 'Offers & Online Prices', 'Orders & Deliveries', 'Sell online: your own storefront and pages, your products and stock, offers and online prices, orders and deliveries -- on its own, or inside MyStoreGuard when you have both', CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP, 'live', true),
('app-accounting', 'ACCOUNTING', 'General Ledger & Journals', 'Receivables & Payables', 'Bank Reconciliation', 'Multi-Currency', 'Financial Reports', 'Double-entry books for every organisation: chart of accounts, journals with approvals, invoices and bills, bank reconciliation, multi-currency and financial statements', CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP, 'beta', true),
('app-payroll', 'PAYROLL', 'Employee Payroll', 'Salary Processing', 'Tax Deductions', 'Payslip Generation', 'Compliance Management', 'Complete payroll management system for salary computation, payslip generation, tax deductions, and statutory compliance tracking', CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP, 'coming_soon', false),
-- Hospital: hospital and clinic management for any country -- clinics, maternity homes, health
-- centres, district and private hospitals, teaching hospitals and hospital groups -- hosted by the
-- shared apps backend (module "hospital"); frontend tvs-hospital-management-system-ft. Billed per
-- location (one facility profile per location). Registration beyond this row is
-- migrations/shared/20261107-01-hospital-joins-the-platform.sql. It replaces the old placeholder
-- app-hams (coming soon, never sold), which that file removes. Not app-hms, which is hospitality.
('app-hospital', 'CloudHams', 'Patients & Records', 'Appointments & Queues', 'Consultations & Orders', 'Lab & Pharmacy', 'Billing & Insurance Claims', 'Run a clinic, a hospital or a group of them from one place: one record per patient across every branch, appointments and queues, consultations, lab and pharmacy, wards, billing and insurance claims, set up for any country', CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP, 'beta', true),
-- TroveChat: a business's team chat -- channels, direct and group messages, threads, files and
-- voice notes -- with audio huddles and video meetings on the TroveSuite video service. Its own
-- backend (tvs-trovechat-bk, Go, REST + WebSocket) and frontend (tvs-trovechat-ft). Billed per
-- business. Registration beyond this row is
-- migrations/shared/20261207-01-trovechat-joins-the-platform.sql.
('app-trovechat', 'TroveChat', 'Channels & Direct Messages', 'Threads, Reactions & Mentions', 'Files & Voice Notes', 'Audio Huddles', 'Video Meetings', 'Your team''s chat in one place: channels for every team and topic, direct and group messages, threads, files and voice notes, and calls and video meetings started from any conversation', CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP, 'beta', true)
ON CONFLICT (id) DO UPDATE SET
    app_name    = EXCLUDED.app_name,
    feature1    = EXCLUDED.feature1,
    feature2    = EXCLUDED.feature2,
    feature3    = EXCLUDED.feature3,
    feature4    = EXCLUDED.feature4,
    feature5    = EXCLUDED.feature5,
    description = EXCLUDED.description,
    status      = EXCLUDED.status,
    is_active   = EXCLUDED.is_active;

-- INSERT INTO APP TIER CONFIGS (caps + pricing per (app, tier)) --
-- THE PRICES BELOW ARE OLD PLACEHOLDERS, NOT THE PRICE LIST. Many (HMS, ZelosHR,
-- CloudHams, MyEduGuard, Help Desk, Workflows, SCM, Manufacturing, Office, ...)
-- were replaced long ago. The source of truth is the Deladetech console (Billing >
-- Price list) and, before it, the owner's decision migrations in
-- migrations/shared/, which apply once per database and record history in
-- core_platform.cp_price_list_changes: 20261023-30 (business apps), 20261026-10
-- (ZelosHR per employee), 20261026-11 (HMS per unit), 20261210-03 (CloudHams /
-- MyEduGuard per site), 20261212-20 (market prices, 2026-12-12). This block only
-- inserts a row that is missing; do not edit prices here.
-- max_login_users is a per-(business, app) SEAT cap, separate from the tenant-wide
-- account cap in cp_subscription_platform_limits. Keep MyStoreGuard BASIC at 5 to
-- match that plan's 5 users: a lower number here means an account a tenant is
-- entitled to create simply cannot sign in to the app, which reads as a bug.
--
-- Retire the pre-rename `tier-cfg-hr-*` rows first. On an environment that was
-- already seeded under `app-hr`, the 20260706 rename repointed those rows to
-- app-zeloshr but kept their old ids, so the zeloshr rows below collide with
-- them on ix_cp_app_tier_configs_app_id_subscription_id — and ON CONFLICT (id)
-- cannot see that conflict. Seeds run before migrations/shared, so the cleanup
-- has to live here or the deploy dies before the shared SQL gets a turn.
-- Nothing references cp_app_tier_configs.id (every reader joins on
-- app_id + subscription_id), and the rows are re-created immediately below, so
-- deleting them is safe. No-op on a fresh or already-reconciled DB.
DELETE FROM core_platform.cp_app_tier_configs WHERE id LIKE 'tier-cfg-hr-%';

INSERT INTO core_platform.cp_app_tier_configs (id, app_id, subscription_id, max_login_users, price, rate, cdate, ctime, cdatetime) VALUES
('tier-cfg-msg-basic',      'app-mystoreguard', 'shared-subscription-basic',      5,    70.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-msg-advance',    'app-mystoreguard', 'shared-subscription-advance',    8,   100.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-msg-premium',    'app-mystoreguard', 'shared-subscription-premium',   16,   190.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-msg-enterprise', 'app-mystoreguard', 'shared-subscription-enterprise', NULL, 3000.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-ld-basic',       'app-loandrift',    'shared-subscription-basic',      6,   100.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-ld-advance',     'app-loandrift',    'shared-subscription-advance',   12,   150.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-ld-premium',     'app-loandrift',    'shared-subscription-premium',   24,   200.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-ld-enterprise',  'app-loandrift',    'shared-subscription-enterprise', NULL, 3000.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-zhr-basic',      'app-zeloshr',      'shared-subscription-basic',      6,   100.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-zhr-advance',    'app-zeloshr',      'shared-subscription-advance',   12,   150.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-zhr-premium',    'app-zeloshr',      'shared-subscription-premium',   24,   200.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-zhr-enterprise', 'app-zeloshr',      'shared-subscription-enterprise', NULL, 3000.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
-- ---------------------------------------------------------------------------------------
-- The five business apps (CRM, Projects, Invoicing, Expenses, Accounting): prices decided
-- by the owner 2026-10-22. USD per BUSINESS per month, not per location --
-- core_platform.cp_apps.billing_unit = 'BUSINESS' for these five (shared/20261022-70).
-- max_login_users is the seat cap per (business, app).
--
-- ENTERPRISE for these five is sold only for the whole suite, by quote, self-hosted. The
-- rows stay because a self-hosted tenant must still resolve a tier; the hub never shows
-- their price (it says "Contact us") and plan_eligibility never offers ENTERPRISE to a
-- hosted client. A client's agreed price (cp_app_subscriptions.price_override) still wins
-- over every number here.
-- ---------------------------------------------------------------------------------------
-- CRM, decided 2026-10-22.
('tier-cfg-crm-basic',      'app-crm',          'shared-subscription-basic',      3,    45.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-crm-advance',    'app-crm',          'shared-subscription-advance',   10,   120.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-crm-premium',    'app-crm',          'shared-subscription-premium',   25,   250.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-crm-enterprise', 'app-crm',          'shared-subscription-enterprise', NULL, 3000.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
-- Projects, decided 2026-10-22.
('tier-cfg-prj-basic',      'app-projects',     'shared-subscription-basic',      5,    25.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-prj-advance',    'app-projects',     'shared-subscription-advance',   15,    60.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-prj-premium',    'app-projects',     'shared-subscription-premium',   40,   120.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-prj-enterprise', 'app-projects',     'shared-subscription-enterprise', NULL, 3000.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
-- Invoicing, decided 2026-10-22.
('tier-cfg-inv-basic',      'app-invoicing',    'shared-subscription-basic',      3,    10.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-inv-advance',    'app-invoicing',    'shared-subscription-advance',   10,    20.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-inv-premium',    'app-invoicing',    'shared-subscription-premium',   25,    35.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-inv-enterprise', 'app-invoicing',    'shared-subscription-enterprise', NULL, 3000.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
-- Expenses, decided 2026-10-22.
('tier-cfg-exp-basic',      'app-expenses',     'shared-subscription-basic',     10,    15.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-exp-advance',    'app-expenses',     'shared-subscription-advance',   25,    30.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-exp-premium',    'app-expenses',     'shared-subscription-premium',   60,    60.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-exp-enterprise', 'app-expenses',     'shared-subscription-enterprise', NULL, 3000.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
-- HMS: priced per property (a location) per month, below the suite default because a
-- guest house is smaller than a lender. How many units a property may hold per tier is in
-- tvs-shared-apps-bk internal/apps/hms/plan.go. 2026-10-22, placeholder, not yet confirmed.
('tier-cfg-hms-basic',      'app-hms',          'shared-subscription-basic',      5,    40.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-hms-advance',    'app-hms',          'shared-subscription-advance',   15,    80.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-hms-premium',    'app-hms',          'shared-subscription-premium',   40,   150.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-hms-enterprise', 'app-hms',          'shared-subscription-enterprise', NULL, 3000.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
-- SCM: USD per BUSINESS per month like the five business apps (billing_unit BUSINESS,
-- shared/20261022-70). PLACEHOLDER, owner sets prices (in the console; see the note below).
('tier-cfg-scm-basic',      'app-scm',          'shared-subscription-basic',      5,    30.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-scm-advance',    'app-scm',          'shared-subscription-advance',   15,    70.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-scm-premium',    'app-scm',          'shared-subscription-premium',   40,   140.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-scm-enterprise', 'app-scm',          'shared-subscription-enterprise', NULL, 3000.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
-- Manufacturing: USD per BUSINESS per month like SCM. PLACEHOLDER, owner sets
-- prices (in the console; see the note below); the design proposes plant and station tiers.
('tier-cfg-mfg-basic',      'app-mfg',          'shared-subscription-basic',      5,    40.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-mfg-advance',    'app-mfg',          'shared-subscription-advance',   15,    90.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-mfg-premium',    'app-mfg',          'shared-subscription-premium',   40,   180.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-mfg-enterprise', 'app-mfg',          'shared-subscription-enterprise', NULL, 3000.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
-- Help Desk: USD per BUSINESS per month like SCM. PLACEHOLDER: these are SCM's numbers copied
-- (2026-11-06), not a price; the owner sets prices (in the console; see the note below).
('tier-cfg-helpdesk-basic',      'app-helpdesk', 'shared-subscription-basic',      5,    30.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-helpdesk-advance',    'app-helpdesk', 'shared-subscription-advance',   15,    70.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-helpdesk-premium',    'app-helpdesk', 'shared-subscription-premium',   40,   140.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-helpdesk-enterprise', 'app-helpdesk', 'shared-subscription-enterprise', NULL, 3000.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
-- Office: USD per BUSINESS per month like Help Desk; one price for the whole suite (every tier
-- includes all three editors). PROVISIONAL PLACEHOLDER: Help Desk's numbers copied (2026-11-10),
-- not a price; the owner sets prices (in the console; see the note below).
('tier-cfg-office-basic',      'app-office',      'shared-subscription-basic',      5,      30.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-office-advance',    'app-office',      'shared-subscription-advance',    15,     70.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-office-premium',    'app-office',      'shared-subscription-premium',    40,    140.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-office-enterprise', 'app-office',      'shared-subscription-enterprise', NULL, 3000.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
-- Workflows: USD per BUSINESS per month like Help Desk. PLACEHOLDER (2026-11-11), not a price;
-- the owner sets prices (in the console; see the note below). What each tier includes is
-- cp_app_feature_catalog (20261111-41); its run limits are in tvs-coreplatform-bk wf_plan.LIMITS.
('tier-cfg-workflows-basic',      'app-workflows', 'shared-subscription-basic',      5,    15.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-workflows-advance',    'app-workflows', 'shared-subscription-advance',   15,    35.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-workflows-premium',    'app-workflows', 'shared-subscription-premium',   40,    75.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-workflows-enterprise', 'app-workflows', 'shared-subscription-enterprise', NULL, 3000.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
-- SMS: USD per location (one school) per month. PLACEHOLDER, owner sets prices (in the
-- console; see the note below).
('tier-cfg-sms-basic',      'app-sms',          'shared-subscription-basic',      5,    30.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-sms-advance',    'app-sms',          'shared-subscription-advance',   15,    60.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-sms-premium',    'app-sms',          'shared-subscription-premium',   40,   120.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-sms-enterprise', 'app-sms',          'shared-subscription-enterprise', NULL, 3000.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
-- Hospital: USD per location (one facility) per month. PLACEHOLDER, owner sets prices (in the
-- console; see the note below).
('tier-cfg-hospital-basic',      'app-hospital', 'shared-subscription-basic',      5,    45.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-hospital-advance',    'app-hospital', 'shared-subscription-advance',   15,   110.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-hospital-premium',    'app-hospital', 'shared-subscription-premium',   40,   220.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-hospital-enterprise', 'app-hospital', 'shared-subscription-enterprise', NULL, 3000.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
-- TroveChat: USD per BUSINESS per month. PLACEHOLDER (2026-12-07), not a price; the owner sets
-- prices (in the console; see the note below).
('tier-cfg-trovechat-basic',      'app-trovechat', 'shared-subscription-basic',      10,    15.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-trovechat-advance',    'app-trovechat', 'shared-subscription-advance',    30,    40.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-trovechat-premium',    'app-trovechat', 'shared-subscription-premium',    80,    90.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-trovechat-enterprise', 'app-trovechat', 'shared-subscription-enterprise', NULL, 3000.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
-- Accounting (TapantaBooks), decided 2026-10-22. Per business, like the four above.
-- QPickStore, per business. PLACEHOLDER, the console owns the price.
('tier-cfg-qps-basic',      'app-qpickstore',   'shared-subscription-basic',      3,    20.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-qps-advance',    'app-qpickstore',   'shared-subscription-advance',   10,    45.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-qps-premium',    'app-qpickstore',   'shared-subscription-premium',   25,    90.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-qps-enterprise', 'app-qpickstore',   'shared-subscription-enterprise', NULL, 3000.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-acc-basic',      'app-accounting',   'shared-subscription-basic',      2,    25.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-acc-advance',    'app-accounting',   'shared-subscription-advance',    5,    50.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-acc-premium',    'app-accounting',   'shared-subscription-premium',   15,    90.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP),
('tier-cfg-acc-enterprise', 'app-accounting',   'shared-subscription-enterprise', NULL, 3000.00, 12.0, CURRENT_DATE::TEXT, CURRENT_TIME::TEXT, CURRENT_TIMESTAMP)
-- THE PRICES ABOVE ARE STARTING VALUES, NOT THE PRICE LIST (2026-10-23).
-- A row that does not exist yet is created with them; a row that exists keeps
-- its price, rate and max_login_users. The price list belongs to the Deladetech
-- console (Billing > Price list), which fans a change out to every database and
-- records it in core_platform.cp_price_list_changes. Before this, the upsert
-- overwrote price and rate on every deploy, so a console change "succeeded" and
-- was silently reverted by the next tvs-sqlscript run. Changing a number here
-- changes nothing on an existing database; a price decision is made in the
-- console. (The 2026-10-22 decision was applied once, recorded, by
-- migrations/shared/20261023-30.)
ON CONFLICT (id) DO UPDATE SET
    app_id          = EXCLUDED.app_id,
    subscription_id = EXCLUDED.subscription_id;

INSERT INTO cp_app_features (id, feature_type, title, description) VALUES
('upcoming-01', 'upcoming', 'Attendance Tracking', 'Enable employees or users to check in and out, track presence, and generate attendance logs.'),
('upcoming-02', 'available', 'Advanced Reporting', 'Provide deeper analytics with customizable filters, charts, and downloadable report formats.'),
('upcoming-03', 'upcoming', 'Group-Level Login Settings', 'Allow login policies to be configured per group, such as always allowed, restricted days, or customized rules.'),
('upcoming-04', 'upcoming', 'Day & Time-based Login Rules', 'Restrict login access to specific days and time ranges, such as Mondays & Tuesdays from 6:00 AM to 10:00 AM.'),
('upcoming-05', 'available', 'Enhanced Reporting Features', 'Improve existing reporting modules with new metrics, summaries, and audit-based insights.'),
('upcoming-06', 'upcoming', 'Hardware POS Integration', 'Connect the system with physical POS devices for sales processing and syncing transactions.'),
('upcoming-07', 'upcoming', 'Hardware Attendance Integration', 'Integrate biometric or RFID attendance devices to sync clock-in/clock-out data.'),
('upcoming-08', 'available', 'Receipt Printer Integration', 'Allow printing of receipts directly from supported hardware thermal printers.'),
('availble-01', 'available', 'Currency Setup', 'Configure multiple currencies with symbols, codes, exchange settings, and minor units.'),
('availble-02', 'available', 'Unit of Measure Setup', 'Create and manage units of measure for stock, sales, and inventory operations.'),
('availble-03', 'available', 'Multi-Organization Support', 'Enable managing multiple organizations within one platform.'),
('availble-04', 'available', 'Multi-Business Management', 'Allow each organization to have multiple business entities under it.'),
('availble-05', 'available', 'Group & User Management', 'Create groups and assign permissions for managing multiple users effectively.')
ON CONFLICT (id) DO UPDATE SET
    feature_type = EXCLUDED.feature_type,
    title        = EXCLUDED.title,
    description  = EXCLUDED.description;