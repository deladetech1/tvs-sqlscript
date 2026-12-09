-- TroveChat: tag anyone in a message, without telling them (2026-12-09).
--
-- "@Kofi, can you ask @Esi for the figures?" in a DM with Kofi: Esi is not in the conversation,
-- so she cannot read it and must not be told (no notification, no Activity entry, no unread
-- mention, no email digest). Until now such a name was dropped from the message altogether.
--
--   mentions    people IN the conversation who were named: they are notified (unchanged).
--   tagged_ids  people in the business NOT in the conversation who were named: shown as a tag
--               in the message, and nothing else. No notification path reads this column.
--
-- Idempotent; safe to re-run.

BEGIN;

ALTER TABLE trovechat.trovechat_messages
    ADD COLUMN IF NOT EXISTS tagged_ids text[] NOT NULL DEFAULT '{}';

COMMENT ON COLUMN trovechat.trovechat_messages.tagged_ids IS
    'People named in the message who are not in its conversation: shown, never notified.';

COMMIT;
