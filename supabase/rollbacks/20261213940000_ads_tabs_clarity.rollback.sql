-- Rollback of 20261213940000_ads_tabs_clarity.sql: drops the two functions. Escalations that were closed with «قفل الحالات القديمة» keep their
-- status (they were never deleted); to re-open exactly those, run before dropping:
--   update public.media_buyer_escalations set status = 'open', resolution_notes = null, resolved_by = null, resolved_at = null
--    where status = 'dismissed' and resolution_notes = '<the note that was typed>';
begin;
drop function if exists public.ads_live_state(integer);
drop function if exists public.mediabuyer_close_old_escalations(integer, text);
commit;
