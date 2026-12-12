-- MyEduGuard: temporary passwords, and watching who signs in to the school portal.
--
-- A student, or a parent, with no email and no phone gets a temporary password from the school:
-- staff print it (or read it out) once, the person signs in with it and must choose their own
-- before anything else. The account's password is the temporary one's hash (on cp_users, as
-- any password); what is SMS's own is kept here, keyed by the account:
--
--   sms_portal_logins   per portal account (a student's or a guardian's cp_users row)
--     must_change       the password is a temporary one: choose a new one before anything else
--     temp_expires_at   when the temporary password stops working (14 days after it is given)
--     username          a sign-in name the school gave a guardian with no phone and no email
--                       (they sign in with it, as a student does with their number)
--
--   sms_portal_events   every sign-in to the school portal, and what changed an account's
--                       access: signed_in, failed, locked, login_off, temp_expired,
--                       password_set, password_changed, temp_password_issued, link_sent,
--                       access_turned_off. Never a password.
--
-- Idempotent; safe to re-run.

BEGIN;

CREATE TABLE IF NOT EXISTS sms.sms_portal_logins (
    user_id          text PRIMARY KEY,
    tenant_id        text NOT NULL,
    bus_id           text NOT NULL,
    must_change      boolean NOT NULL DEFAULT false,
    temp_expires_at  timestamptz,
    temp_issued_by   text,
    temp_issued_at   timestamptz,
    username         text,
    cdatetime        timestamptz NOT NULL DEFAULT now(),
    updated_at       timestamptz NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX IF NOT EXISTS sms_portal_logins_username_uq
    ON sms.sms_portal_logins (bus_id, lower(username)) WHERE username IS NOT NULL;

COMMENT ON TABLE sms.sms_portal_logins IS 'A school portal account''s SMS state: a temporary password to change, and a sign-in name given by the school.';
COMMENT ON COLUMN sms.sms_portal_logins.must_change IS 'The password is a temporary one: the person chooses their own before anything else.';
COMMENT ON COLUMN sms.sms_portal_logins.temp_expires_at IS 'When the temporary password stops working.';
COMMENT ON COLUMN sms.sms_portal_logins.username IS 'A sign-in name the school gave a guardian with no phone and no email.';

CREATE TABLE IF NOT EXISTS sms.sms_portal_events (
    id          text PRIMARY KEY DEFAULT gen_random_uuid()::text,
    tenant_id   text NOT NULL,
    bus_id      text NOT NULL,
    profile_id  text,
    user_id     text,
    kind        text NOT NULL,
    subject_id  text,
    event       text NOT NULL,
    detail      text,
    username    text,
    ip          text,
    user_agent  text,
    by_user     text,
    cdatetime   timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT sms_portal_events_kind_check CHECK (kind IN ('student', 'parent', 'staff')),
    CONSTRAINT sms_portal_events_event_check CHECK (event IN ('signed_in', 'failed', 'locked', 'login_off', 'temp_expired', 'password_set',
        'password_changed', 'temp_password_issued', 'link_sent', 'access_turned_off'))
);

CREATE INDEX IF NOT EXISTS sms_portal_events_profile_idx ON sms.sms_portal_events (profile_id, cdatetime DESC);
CREATE INDEX IF NOT EXISTS sms_portal_events_bus_idx ON sms.sms_portal_events (bus_id, cdatetime DESC);
CREATE INDEX IF NOT EXISTS sms_portal_events_user_idx ON sms.sms_portal_events (user_id, cdatetime DESC);
CREATE INDEX IF NOT EXISTS sms_portal_events_subject_idx ON sms.sms_portal_events (subject_id, cdatetime DESC);

COMMENT ON TABLE sms.sms_portal_events IS 'School portal sign-ins (and failed attempts) and changes to an account''s access. Never a password.';
COMMENT ON COLUMN sms.sms_portal_events.subject_id IS 'The student, guardian (sms ids) or staff member (cp_users id) it is about.';
COMMENT ON COLUMN sms.sms_portal_events.username IS 'What was typed to sign in.';
COMMENT ON COLUMN sms.sms_portal_events.by_user IS 'The member of staff who did it (a password or link given, access turned off).';

COMMIT;
