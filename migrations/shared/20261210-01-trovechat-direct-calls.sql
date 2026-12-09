-- TroveChat: direct calls, browser to browser (2026-12-10).
--
-- The phone in a direct message now calls the other person straight from one browser to the
-- other (WebRTC, signalled over TroveChat's own WebSocket), the way a phone call works: it
-- rings them, they answer or decline, and the call is just the two of them. No TroveMeet room
-- is made for it. Huddles in groups and channels, and the Meet button, still use TroveMeet.
--
-- The call keeps its row in trovechat_calls (ringing, missed and declined calls, the call's
-- message, the Calls list all work as before); `direct` says how it is carried.
--
-- Idempotent; safe to re-run.

BEGIN;

ALTER TABLE trovechat.trovechat_calls
    ADD COLUMN IF NOT EXISTS direct boolean NOT NULL DEFAULT false;

COMMENT ON COLUMN trovechat.trovechat_calls.direct IS
    'A call between the two people of a direct message, browser to browser (WebRTC): no TroveMeet room.';

COMMIT;
