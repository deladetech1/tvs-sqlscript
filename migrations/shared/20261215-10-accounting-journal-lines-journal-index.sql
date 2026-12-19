-- 20261215-10-accounting-journal-lines-journal-index.sql
-- The one index a brand-new database was missing from the Accounting model.
--
-- On an empty database the accounting EF migration
-- 20261016100852_AddSetupCatalogTables hits an object an earlier step already
-- made, is rolled back, and the runner records it as applied ("Reconciling").
-- Everything else it would have created was later replaced by the per-business
-- indexes (tenant_id, org_id, bus_id, ...), which do exist; checked against
-- AccountingDbContextModelSnapshot.cs on a fresh local install (2026-12-15).
-- The exception is ix_acc_journal_lines_journal_id: the plain index on the
-- foreign key fk_acc_journal_lines_acc_journal_entries_journal_id, still in the
-- model. Without it, deleting or locking a journal entry scans every journal
-- line. Databases that ran the migrations in order already have it; this only
-- fills the gap. Idempotent; safe to re-run on every deploy.

DO $$
BEGIN
    IF to_regclass('accounting.acc_journal_lines') IS NOT NULL THEN
        CREATE INDEX IF NOT EXISTS ix_acc_journal_lines_journal_id
            ON accounting.acc_journal_lines (journal_id);
    END IF;
END $$;

-- Invariant: where the table exists, the index does too.
DO $$
BEGIN
    IF to_regclass('accounting.acc_journal_lines') IS NOT NULL
       AND to_regclass('accounting.ix_acc_journal_lines_journal_id') IS NULL THEN
        RAISE EXCEPTION 'accounting.ix_acc_journal_lines_journal_id is missing';
    END IF;
END $$;
