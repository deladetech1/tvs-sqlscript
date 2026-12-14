-- =====================================================================
-- An account may be told to change its password before it does anything else
-- ---------------------------------------------------------------------
-- A self-hosted (ENTERPRISE) install starts with one account, created by the
-- bootstrap command (tvs-coreplatform-bk src/bootstrap/owner.py), whose
-- password is the published default `admin`. That account must not be usable
-- for anything until the password is changed.
--
-- cp_login_settings.is_login_before already sends a first sign-in to the
-- "Set a new password" screen, but it answers a different question ("has this
-- person ever signed in?") and other screens reset it for their own reasons.
-- must_change_password is the explicit instruction: while it is true, sign-in
-- hands back only the one-use password-change ticket and no session, and
-- changing the password clears it.
--
-- login_username: a sign-in name that is not an email. Used for the default
-- `admin` account of a self-hosted install, so the installer can say "sign in
-- as admin / admin" without inventing an email for the client. Unique per
-- tenant (case-insensitive) where set; NULL for every ordinary account. Core
-- accepts it only on an enterprise deployment (IS_ENTERPRISE_DEPLOYMENT).
--
-- Columns are on every database because the sign-in query names them
-- everywhere; on the hosted platform they stay false / NULL.
--
-- Idempotent; re-runs on every deploy. Nothing is narrowed.
-- =====================================================================

ALTER TABLE core_platform.cp_users
    ADD COLUMN IF NOT EXISTS must_change_password boolean NOT NULL DEFAULT false;

ALTER TABLE core_platform.cp_users
    ADD COLUMN IF NOT EXISTS login_username text;

CREATE UNIQUE INDEX IF NOT EXISTS ix_cp_users_tenant_login_username
    ON core_platform.cp_users (tenant_id, lower(login_username))
    WHERE login_username IS NOT NULL AND delete_status = 'NOT_DELETED';

COMMENT ON COLUMN core_platform.cp_users.must_change_password IS
    'True: sign-in returns only the password-change ticket until the password is changed (self-hosted default admin).';
COMMENT ON COLUMN core_platform.cp_users.login_username IS
    'Optional non-email sign-in name (self-hosted default "admin"); unique per tenant, enterprise deployments only.';
