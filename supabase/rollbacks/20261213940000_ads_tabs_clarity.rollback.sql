-- Rollback of 20261213940000_ads_tabs_clarity.sql: drops the two functions. Escalations that were closed with «قفل الحالات القديمة» keep their
-- status (they were never deleted); to re-open exactly those, run before dropping:
--   update public.media_buyer_escalations set status = 'open', resolution_notes = null, resolved_by = null, resolved_at = null
--    where status = 'dismissed' and resolution_notes = '<the note that was typed>';
begin;
drop function if exists public.ads_live_state(integer);
drop function if exists public.mediabuyer_close_old_escalations(integer, text);
drop function if exists public.mediabuyer_close_escalations(uuid[], text);
drop function if exists public.mediabuyer_close_old_actions(integer, text);
commit;
-- closed recommendations: update public.media_buyer_actions set status = 'proposed', error_message = null where status = 'cancelled' and error_message like 'اتقفلت كقديمة: %';  (run before the drop if they must be re-opened)
