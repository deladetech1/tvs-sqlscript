-- TroveChat: an index for a conversation's timeline (2026-12-09).
--
-- The busiest queries -- a conversation's messages (GET /conversations/{id}/messages), its
-- unread count, mentions and last message in every row of the sidebar (GET /conversations) --
-- all ask for one conversation's messages by seq, and the timeline ones keep thread replies out
-- unless they were also sent to the channel:
--
--     WHERE conversation_id = $1 AND (parent_id IS NULL OR also_in_channel) AND seq ...
--
-- trovechat_messages_conversation_idx (20261207-01) is partial on parent_id IS NULL alone, which
-- that condition does not imply, so the planner could not use it: it walked the business's (or
-- the whole table's) messages by seq instead, and every conversation in the sidebar cost more as
-- the business wrote more. A plain (conversation_id, seq) index serves all of them, mentions
-- (which count thread replies too) included.
--
-- Idempotent; safe to re-run.

BEGIN;

CREATE INDEX IF NOT EXISTS trovechat_messages_conversation_seq_idx
    ON trovechat.trovechat_messages (conversation_id, seq);

COMMIT;
